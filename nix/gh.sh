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

# The owner gh acts on: --repo, then GH_REPO, then the origin remote. Each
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
  esac
done
[[ -n $repo ]] || repo=${GH_REPO-}
[[ -n $repo ]] || repo=$(git remote get-url origin 2>/dev/null) || repo=
owner=${repo%/*}
owner=${owner##*[/:]}

# gh-app's first line is the app; each later line, `<owner> <app>`, names the
# app for one owner instead, matched ignoring case, as GitHub does.
# Without a name, ghtkn would pick an app itself: on work-mac the read app.
app_file=${XDG_CONFIG_HOME:-$HOME/.config}/ghtkn/gh-app
app=
if [[ -r $app_file ]]; then
  {
    read -r app || :
    while read -r for_owner for_app _ || [[ -n $for_owner ]]; do
      if [[ -n $owner && ${for_owner,,} == "${owner,,}" && -n $for_app ]]; then
        app=$for_app
        break
      fi
    done
  } <"$app_file"
fi
if [[ -z $app ]]; then
  echo "gh: $app_file names no ghtkn app" >&2
  exit 1
fi

# Not exec: ghtkn replaces itself with gh, and 111 needs a hint afterwards.
status=0
ghtkn exec -e "GH_TOKEN:$app" -- "$gh" "$@" || status=$?
if ((status == 111)); then
  echo "gh: ghtkn has no token for $app: run 'ghtkn agent unlock --enable-refresh', or 'ghtkn auth $app' if it was never authenticated" >&2
fi
exit "$status"
