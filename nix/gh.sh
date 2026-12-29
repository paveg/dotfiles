# The gh on PATH (docs/adr/0004-github-auth-ghtkn.md). nix/ghtkn.nix prepends
# gh, the real binary's store path, so ghtkn never runs this wrapper again;
# ghtkn itself comes from PATH.

# A caller that already holds a short-lived token, such as CI. Blanks are
# no token, and are unset so gh does not prefer a blank GH_TOKEN.
blank=${GH_TOKEN-}
[[ -n ${blank//[[:space:]]/} ]] || unset GH_TOKEN
blank=${GITHUB_TOKEN-}
[[ -n ${blank//[[:space:]]/} ]] || unset GITHUB_TOKEN
caller_token=${GH_TOKEN-}${GITHUB_TOKEN-}
if [[ -n $caller_token ]]; then
  exec "$gh" "$@"
fi

# gh needs no token for these, and zsh's _gh runs `gh __complete` on each Tab.
# The cost: completions that call the API, such as `pr create --reviewer`, get none.
# `-` stands for no argument; an explicit empty first argument still asks ghtkn.
case ${1--} in
- | -h | --help | help | --version | version | completion | __complete | __completeNoDesc | config | alias)
  exec "$gh" "$@"
  ;;
esac

# The owner gh acts on: --repo (or -R, -RVALUE, -R=VALUE), then GH_REPO, then the origin remote. Each
# form ends in OWNER/REPO (a URL, HOST/OWNER/REPO, or git@host:OWNER/REPO).
# gh's own `--` ends its flags, so a --repo after it is an argument.
repo=
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
  case ${args[i]} in
  --) break ;;
  -R | --repo)
    repo=${args[i + 1]-}
    break
    ;;
  --repo=*)
    repo=${args[i]#--repo=}
    break
    ;;
  -R?*)
    repo=${args[i]#-R}
    repo=${repo#=}
    break
    ;;
  esac
done
[[ -n $repo ]] || repo=${GH_REPO-}
[[ -n $repo ]] || repo=$(git remote get-url origin 2>/dev/null) || repo=
owner=${repo%/*}
owner=${owner##*[/:]}

# gh-app's first line is the app; each later line, `<owner> <app>`, names the
# app for one owner instead, matched ignoring case, as GitHub does. A `*`
# line names it for any other owner, so the first line is left for commands
# with no owner. Without a name, ghtkn would pick an app itself: on work-mac
# the read app.
app_file=${XDG_CONFIG_HOME:-$HOME/.config}/ghtkn/gh-app
app=
if [[ -r $app_file ]]; then
  {
    read -r app || :
    first=$app
    chosen=
    any_owner=
    while read -r for_owner for_app _ || [[ -n $for_owner ]]; do
      [[ -n $owner && -n $for_app ]] || continue
      if [[ $for_owner == '*' ]]; then
        [[ -n $any_owner ]] || any_owner=$for_app
      elif [[ ${for_owner,,} == "${owner,,}" ]]; then
        chosen=$for_app
        break
      fi
    done
    chosen=${chosen:-$any_owner}
    [[ -z $chosen ]] || app=$chosen
  } <"$app_file"
fi
if [[ -z $app ]]; then
  echo "gh: $app_file names no ghtkn app" >&2
  exit 1
fi

# Whether a `gh api` request only reads. A REST request reads with no method
# but GET and no field or input, since gh posts once given one. A GraphQL
# request reads when no argument names a mutation and no query comes from a
# file or stdin (`-F query=@file`, `--input`), where the wrapper cannot see it.
# Short flags may share one argument, as pflag allows (`-iXPOST`, `-iF k=v`),
# and the endpoint is the first argument that is neither a flag nor its value.
api_reads() {
  local arg flag cluster method=GET value='' endpoint='' fields='' mutation='' from_file=''
  for arg; do
    [[ $arg != *mutation* ]] || mutation=1
    [[ $arg != *=@* ]] || from_file=1
    if [[ -n $value ]]; then
      [[ $value != method ]] || method=$arg
      value=''
      continue
    fi
    case $arg in
    --method) value=method ;;
    --method=*) method=${arg#--method=} ;;
    --field | --raw-field) fields=1 value=other ;;
    --field=* | --raw-field=*) fields=1 ;;
    --input) fields=1 from_file=1 value=other ;;
    --input=*) fields=1 from_file=1 ;;
    --header | --jq | --template | --preview | --cache | --hostname) value=other ;;
    --*) ;;
    -?*)
      cluster=${arg#-}
      while [[ -n $cluster ]]; do
        flag=${cluster:0:1}
        cluster=${cluster:1}
        case $flag in
        X | f | F | H | p | q | t)
          [[ $flag != [fF] ]] || fields=1
          if [[ -n $cluster && $flag == X ]]; then
            method=${cluster#=}
          elif [[ -z $cluster ]]; then
            value=other
            [[ $flag != X ]] || value=method
          fi
          break
          ;;
        esac
      done
      ;;
    *) [[ -n $endpoint ]] || endpoint=$arg ;;
    esac
  done
  if [[ $endpoint == graphql ]]; then
    [[ -z $mutation && -z $from_file ]]
  else
    [[ ${method^^} == GET && -z $fields ]]
  fi
}

# Whether gh runs with the first line's app rather than a reference: a read,
# which an app token makes in any public repository; help, which reads
# nothing; `auth`, which acts on this machine, so the reference never reaches
# what `gh auth token` prints; and `extension` but for `exec`, which runs an
# extension that may write. Anything else may write.
uses_app() {
  local cmd=${1-} arg prev sub='' skip=''
  shift || return 1
  if [[ $cmd == api ]]; then
    api_reads "$@"
    return
  fi
  # Help: -h or --help before gh's own --, unless it is the value of the flag
  # before it, as in `--body -h`. A flag written with = carries its value.
  prev=$cmd
  for arg; do
    [[ $arg != -- ]] || break
    if [[ ($arg == -h || $arg == --help) && ($prev != -* || $prev == -*=*) ]]; then
      return 0
    fi
    prev=$arg
  done
  case $cmd in
  auth | search | status | browse) return 0 ;;
  esac
  # The subcommand: the first word that is no flag and not the value of -R.
  # Any other flag before it may take the next word as its value, as in
  # `issue --title view create`, so the subcommand cannot be told.
  for arg; do
    if [[ -n $skip ]]; then
      skip=''
    elif [[ $arg == -R || $arg == --repo ]]; then
      skip=1
    elif [[ $arg == -- ]]; then
      break
    elif [[ $arg != -* ]]; then
      sub=$arg
      break
    elif [[ $arg != -R?* && $arg != --repo=* && $cmd != extension && $cmd != ext ]]; then
      return 1
    fi
  done
  case $cmd in
  extension | ext)
    [[ $sub != exec ]]
    return
    ;;
  esac
  if [[ -z $sub ]]; then
    # A command group with no subcommand prints its help. Any other command,
    # an alias or an extension, may write.
    case $cmd in
    agent-task | alias | attestation | cache | codespace | config | gist | gpg-key | issue | label | org | pr | project | release | repo | ruleset | run | secret | ssh-key | variable | workflow) return 0 ;;
    esac
    return 1
  fi
  # Copies labels into this repository.
  [[ "$cmd $sub" != "label clone" ]] || return 1
  case $sub in
  view | list | status | diff | checks | watch | download | get | clone | checkout | field-list | item-list) return 0 ;;
  esac
  return 1
}

# An op:// reference in place of an app: a token for owners no GitHub App of
# ours is installed on, kept in 1Password, used only when gh may write, so
# reads raise no 1Password prompt. op run resolves the reference in GH_TOKEN
# for this gh alone; --no-masking leaves gh its terminal.
if [[ $app == op://* ]] && uses_app "$@"; then
  app=$first
fi
if [[ $app == op://* ]]; then
  if ! command -v op >/dev/null; then
    echo "gh: $app_file names a 1Password reference for ${owner:-this repository}, but op is not on PATH" >&2
    exit 1
  fi
  GH_TOKEN=$app exec op run --no-masking -- "$gh" "$@"
fi

# Not exec: ghtkn replaces itself with gh, and 111 needs a hint afterwards.
status=0
ghtkn exec -e "GH_TOKEN:$app" -- "$gh" "$@" || status=$?
if ((status == 111)); then
  echo "gh: If agent.sock reports 'operation not permitted', check sandbox access to that socket for this command first." >&2
  echo "gh: If the agent is locked, run 'ghtkn agent unlock --enable-refresh', or 'ghtkn auth $app' if it was never authenticated" >&2
fi
exit "$status"
