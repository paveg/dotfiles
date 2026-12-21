#!/usr/bin/env bash
# Check that zsh starts with the layout that docs/design.md "Shell" and "Shell
# history (atuin)" specify, with no Nix switch: a temporary HOME holds only the
# files from <home-dir> (default home/), and `env -i` starts zsh as `zsh -c`,
# `zsh -lc`, and an interactive shell fed commands on stdin. Exported variables
# are read with `printenv` from a child process, so a missing `export` fails.
# The work profile's static.env comes from <work-profile-dir> (default
# profiles/work.example/), placed where work-mac keeps the real one.
# Usage: tests/shell.sh [home-dir] [work-profile-dir]
# Env: ZSH_BIN overrides the zsh to test. ABX_PLUGIN names the abx.plugin.zsh,
# next to its abx, that each temporary HOME links where home-manager links it;
# without it, the one this HOME has after a switch. tests/fetch-abx.sh prints
# one for the release flake.lock pins.
set -euo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
home_src=${1:-$repo_dir/home}
profile_src=${2:-$repo_dir/profiles/work.example}
zsh_bin=${ZSH_BIN:-$(command -v zsh)}
base_path=/usr/bin:/bin:/usr/sbin:/sbin
# $ZDOTDIR/.zshenv builds the per-user Nix directory from $USERNAME, which zsh
# sets from the real user even under `env -i`.
real_user=$(id -un)
abx_plugin=${ABX_PLUGIN:-${XDG_DATA_HOME:-$HOME/.local/share}/abx/abx.plugin.zsh}
# Absolute: new_home links it into each temporary HOME, where a relative path
# would dangle.
[[ $abx_plugin == /* ]] || abx_plugin=$PWD/$abx_plugin
if [[ ! -r $abx_plugin ]]; then
  echo "no abx plugin at $abx_plugin: set ABX_PLUGIN to the path tests/fetch-abx.sh prints" >&2
  exit 1
fi
# The abx next to the plugin, after links, which is where the plugin looks.
abx_bin=$(python3 -c 'import os, sys; print(os.path.join(os.path.dirname(os.path.realpath(sys.argv[1])), "abx"))' "$abx_plugin")
if [[ ! -x $abx_bin ]]; then
  echo "no abx next to $abx_plugin" >&2
  exit 1
fi

work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

checks=0
failures=0

ok() { # <name>
  checks=$((checks + 1))
  echo "ok: $1"
}

fail() { # <name> <detail>
  checks=$((checks + 1))
  failures=$((failures + 1))
  echo "FAIL: $1: $2"
}

is() { # <name> <want> <got>
  if [[ $3 == "$2" ]]; then ok "$1"; else fail "$1" "want '$2', got '$3'"; fi
}

field() { # <name> <text>
  sed -n "s|^$1=||p" <<<"$2"
}

# A fresh HOME holding this repository's files plus a fake Nix user profile, so
# that a machine without Nix still has to resolve `git` from a Nix profile
# rather than from /usr/bin, and a completion from the profile's
# site-functions, under a name no system ships. abx's plugin is linked where
# home-manager's abx module links it, and its abx is the profile's, so that
# add_profile_stubs keeps it.
new_home() { # <name>
  local home=$work_dir/$1
  mkdir -p "$home/.nix-profile/bin" "$home/.nix-profile/share/zsh/site-functions" "$home/.local/share/abx"
  cp -R "$home_src/." "$home/"
  ln -s "$abx_plugin" "$home/.local/share/abx/abx.plugin.zsh"
  ln -s "$abx_bin" "$home/.nix-profile/bin/abx"
  printf '#!/bin/sh\necho fake-nix-profile-git\n' >"$home/.nix-profile/bin/git"
  chmod +x "$home/.nix-profile/bin/git"
  printf '#compdef dots-stub-command\n' >"$home/.nix-profile/share/zsh/site-functions/_dots_stub"
  echo "$home"
}

# A stub for each command the Nix profile installs, by the list
# tests/packages.sh checks against the built profile, so an abbreviation that
# shadows one is seen on a machine without Nix. Stubs that exist are kept.
add_profile_stubs() { # <home>
  local bin=$1/.nix-profile/bin commands=() cmd
  eval "$(sed -n '/^commands=(/,/^)/p' "$repo_dir/tests/packages.sh")"
  if ((${#commands[@]} == 0)); then
    echo "no commands=( ) list in tests/packages.sh" >&2
    exit 1
  fi
  for cmd in "${commands[@]}"; do
    if [[ ! -e $bin/$cmd ]]; then
      printf '#!/bin/sh\nexit 0\n' >"$bin/$cmd"
      chmod +x "$bin/$cmd"
    fi
  done
}

# The commands `.zshrc` binds keys for. The fzf and atuin stubs print the same
# shape of init script the real ones do: fzf binds Ctrl+t, Alt+c and Ctrl+r in
# every keymap and then restores every option through `options=(...)`, which
# fails on zle in a shell without one, and atuin binds Ctrl+r to atuin-search,
# as 18.24 names it, unless it is told not to. The powerlevel10k stub sets a
# PROMPT of its own, and an instant prompt cache, which .zshrc reads only when
# the theme is there, records whether it ran before the rest of .zshrc.
add_command_stubs() { # <home>
  local bin=$1/.nix-profile/bin
  printf '#!/bin/sh\nexit 0\n' >"$bin/ghq"
  cat >"$bin/fzf" <<'STUB'
#!/bin/sh
case " $* " in
*" --zsh "*) cat <<'ZSH' ;;
zmodload zsh/parameter
fzf_saved_options="options=(${(j: :)${(kv)options[@]}})"
{
fzf-file-widget() { : }
fzf-cd-widget() { : }
fzf-history-widget() { : }
zle -N fzf-file-widget
zle -N fzf-cd-widget
zle -N fzf-history-widget
for keymap in emacs vicmd viins; do
  bindkey -M $keymap '^T' fzf-file-widget
  bindkey -M $keymap '^[c' fzf-cd-widget
  bindkey -M $keymap '^R' fzf-history-widget
done
} always {
  eval $fzf_saved_options
  unset fzf_saved_options
}
ZSH
esac
STUB
  cat >"$bin/atuin" <<'STUB'
#!/bin/sh
echo '_atuin_search() { : }'
echo 'zle -N atuin-search _atuin_search'
case " $* " in
*" --disable-ctrl-r "*) ;;
*) echo "bindkey -M emacs '^r' atuin-search" ;;
esac
STUB
  mkdir -p "$1/.nix-profile/share/zsh-powerlevel10k" "$1/.cache"
  echo "PROMPT='p10k-stub '" >"$1/.nix-profile/share/zsh-powerlevel10k/powerlevel10k.zsh-theme"
  echo 'dots_instant_prompt_early=$(( ! $+functions[_abx_expand] ))' \
    >"$1/.cache/p10k-instant-prompt-$real_user.zsh"
  # The commands dots-switch runs print what they were given.
  printf '#!/bin/sh\necho "sudo $*"\n' >"$bin/sudo"
  cat >"$bin/nix" <<'STUB'
#!/bin/sh
case "$*" in
"eval --raw --file "*"/hosts/wsl.nix user") printf probe-user ;;
*) echo "nix $*" ;;
esac
STUB
  chmod +x "$bin/ghq" "$bin/fzf" "$bin/atuin" "$bin/sudo" "$bin/nix"
}

# `zsh -c printenv` on a libc that cannot load en_US.UTF-8 but can load
# C.UTF-8, whose codeset LC_CTYPE asks for. glibc reads locales only from
# $LOCPATH when it is set; macOS's libc has no such variable, so a sandbox
# keeps it out of the en_US.UTF-8 directory instead.
printenv_without_en_us() { # <home>
  local env=(env -i HOME="$1" TERM=dumb PATH="$base_path" LC_CTYPE=C.UTF-8)
  if [[ $(uname -s) == Darwin ]]; then
    sandbox-exec -p '(version 1)(allow default)
      (deny file-read* (subpath "/usr/share/locale/en_US.UTF-8"))' \
      "${env[@]}" "$zsh_bin" -c printenv
  else
    mkdir -p "$work_dir/locales"
    if [[ -d /usr/lib/locale/C.utf8 ]]; then
      ln -sfn /usr/lib/locale/C.utf8 "$work_dir/locales/C.utf8"
    fi
    "${env[@]}" LOCPATH="$work_dir/locales" "$zsh_bin" -c printenv
  fi
}

# A non-secret work profile and a local zsh override, with a decoy in $HOME that
# the files must not read.
add_fixtures() { # <home>
  mkdir -p "$1/.config/dots-work/env"
  echo 'export DOTS_STATIC_ENV=static-env' >"$1/.config/dots-work/env/static.env"
  echo 'DOTS_LOCAL_RC=zdotdir' >"$1/.config/zsh/.zshrc.local"
  # The host scripts/bootstrap.sh records, and a second config directory that
  # records wsl.
  mkdir -p "$1/.config/dotfiles" "$1/.config/dots-probe-wsl/dotfiles"
  echo personal-mac >"$1/.config/dotfiles/host"
  echo wsl >"$1/.config/dots-probe-wsl/dotfiles/host"
  echo 'DOTS_LOCAL_RC=home-decoy' >"$1/.zshrc.local"
}

run_zsh() { # <home> <zsh-arg>...
  local home=$1
  shift
  env -i HOME="$home" TERM=dumb PATH="$base_path" "$zsh_bin" "$@"
}

# Feed an interactive shell a block of probe commands whose output goes to a
# file, so the prompt zsh writes to stdout cannot mix into it.
write_probe() { # <script> <out-file>
  local out
  out=$(printf '%q' "$2")
  cat >"$1" <<EOF
{
  if [[ -o zle ]]; then print -r -- "ZLE=on"; else print -r -- "ZLE=off"; fi
  print -r -- "SAVEHIST=\$SAVEHIST"
  print -r -- "HISTFILE=\${HISTFILE-}"
  print -r -- "HISTSIZE=\$HISTSIZE"
  print -r -- "PROMPT=\$PROMPT"
  print -r -- "P10K_ELEMENTS=\${POWERLEVEL9K_LEFT_PROMPT_ELEMENTS-}"
  print -r -- "INSTANT_PROMPT_EARLY=\${dots_instant_prompt_early-none}"
  if [[ -o promptsubst ]]; then print -r -- "PROMPTSUBST=on"; else print -r -- "PROMPTSUBST=off"; fi
  print -r -- "KEYMAP_MAIN=\$(bindkey -lL main)"
  for option in interactivecomments autocd autopushd pushdignoredups beep histignoredups; do
    if [[ -o \$option ]]; then print -r -- "OPTION_\$option=on"; else print -r -- "OPTION_\$option=off"; fi
  done
  print -r -- "COMPLETION_STUB=\${_comps[dots-stub-command]-none}"
  print -r -- "COMPLETION_COUNT=\${#_comps}"
  for name in deno pnpm; do
    print -r -- "COMPLETION_\$name=\${_comps[\$name]-none}"
  done
  print -r -- "SKIP_GLOBAL_COMPINIT=\${skip_global_compinit-}"
  ctrl_g=\$(bindkey '^g'); ctrl_g=\${ctrl_g##* }
  ctrl_r=\$(bindkey '^r'); ctrl_r=\${ctrl_r##* }
  ctrl_t=\$(bindkey '^t'); ctrl_t=\${ctrl_t##* }
  alt_c=\$(bindkey '^[c'); alt_c=\${alt_c##* }
  print -r -- "CTRL_G=\$ctrl_g"
  print -r -- "CTRL_G_TYPE=\${widgets[\$ctrl_g]-none}"
  print -r -- "CTRL_R=\$ctrl_r"
  print -r -- "CTRL_T=\$ctrl_t"
  print -r -- "ALT_C=\$alt_c"
  # abx's expansion function, with the zle parameters set as a widget sees them.
  expanded() {
    CONTEXT=\$1 PREBUFFER=\$2 LBUFFER=\$3 RBUFFER=\$4
    _abx_expand
    print -r -- "\$LBUFFER"
  }
  print -r -- "ABBREVIATION_GST=\$(expanded start '' gst '')"
  for name in ll la lt b dsw; do
    print -r -- "ABBREVIATION_\$name=\$(expanded start '' \$name '')"
  done
  print -r -- "ABBREVIATION_TEXT_RIGHT=\$(expanded start '' g 'it status')"
  print -r -- "ABBREVIATION_CONTINUATION=\$(expanded cont 'echo "first'\$'\\n' gst '')"
  print -r -- "ABBREVIATION_VARED=\$(expanded vared '' g '')"
  space=\$(bindkey ' '); space=\${space##* }
  enter=\$(bindkey '^m'); enter=\${enter##* }
  print -r -- "SPACE=\$space"
  print -r -- "SPACE_TYPE=\${widgets[\$space]-none}"
  print -r -- "ENTER_TYPE=\${widgets[\$enter]-none}"
  print -r -- "ENTER=\$enter"
  for name in \${(k)_abx_cmd} \${(k)_abx_glo}; do
    if (( \$+commands[\$name] || \$+builtins[\$name] || \${reswords[(Ie)\$name]} )); then
      print -r -- "SHADOWED \$name"
    fi
  done
  print -r -- "LOCAL_RC=\${DOTS_LOCAL_RC-}"
  switch_out=\$(dots-switch --show-trace 2>&1)
  print -r -- "SWITCH=\$switch_out rc=\$?"
  switch_out=\$(XDG_CONFIG_HOME=\$HOME/.config/dots-probe-wsl dots-switch 2>&1)
  print -r -- "SWITCH_WSL=\$switch_out rc=\$?"
  alias | sed 's/^/ALIAS /'
  () {
    local curcontext=:complete:dots-probe: dots_probe_cache=1
    _store_cache _dots_probe_cache dots_probe_cache
  }
  print -r -- "DONE=yes"
} >$out 2>&1
exit
EOF
}

# The probe output, with everything the shell printed on the way left in <log>.
# The shell runs in $work_dir so that the prompt in <log> cannot carry words
# from the caller's working directory.
run_interactive() { # <home> <out-file> <log> [NAME=value]...
  local home=$1 out=$2 log=$3
  shift 3
  write_probe "$out.zsh" "$out"
  (cd "$work_dir" &&
    detached env -i HOME="$home" TERM=dumb PATH="$base_path" "$@" "$zsh_bin" -i \
      <"$out.zsh" >"$log" 2>&1) || true
}

# The same probe in an interactive shell on a terminal of its own, which zsh's
# zpty module gives on Linux and macOS alike, so that zle is on, as at a desk.
# A shell still running after the deadline, such as one waiting at a prompt for
# a key, is killed and leaves $terminal_timeout in <log>. `zpty -t` is not used
# to see the exit: it blocks until the shell prints something.
terminal_timeout="timed out waiting for the interactive shell"
run_on_terminal() { # <home> <out-file> <log>
  local home=$1 out=$2 log=$3
  write_probe "$out.zsh" "$out"
  (cd "$work_dir" && TIMEOUT_MESSAGE=$terminal_timeout "$zsh_bin" -fc '
    zmodload zsh/zpty zsh/zselect || exit 1
    zpty probe "${(j: :)${(q)@}}" || exit 1
    fd=$REPLY deadline=$((SECONDS + 30))
    while ((SECONDS < deadline)); do
      zpty -r -t probe line
      case $? in
      0) print -rn -- "$line" ;;
      2) zpty -d probe; exit 0 ;;
      *) zselect -t 10 -r $fd ;;
      esac
    done
    print
    print -r -- "$TIMEOUT_MESSAGE"
    zpty -d probe' run-on-terminal \
    env -i HOME="$home" TERM=xterm-256color PATH="$base_path" \
    "$zsh_bin" -i -c "source $(printf %q "$out.zsh")" >"$log" 2>&1) || true
}

# Without a controlling terminal, as under CI or an agent: zsh turns zle on
# whenever it can open /dev/tty, even with stdin redirected.
detached() { # <command>...
  python3 -c 'import os, sys; os.setsid(); os.execvp(sys.argv[1], sys.argv[1:])' "$@"
}

# Lines in a shell's output that report a failure. zsh writes these when a file
# it sources or a command it runs is missing.
error_lines() { # <file>
  grep -iE 'no such file|not found|permission denied|parse error|bad pattern|bad substitution|cannot open|can.t open|failed' "$1" || true
}

ran_and_quiet() { # <label> <out-file> <log>
  if [[ -f $2 ]] && grep -q '^DONE=yes$' "$2"; then
    ok "$1-ran"
  else
    fail "$1-ran" "no probe output; log: $(tr '\n' ' ' <"$3" | cut -c1-200)"
  fi
  # Ignore only the one line zsh prints on a runner without a tty, and only when
  # a shell with no zsh files prints it too. If home/ caused the same line, the
  # macOS leg, which has no such noise, still fails.
  is "$1-log-quiet" "" "$(error_lines "$3" | { if grep -qx "$tty_noise" "$bare_log"; then
    grep -vx "$tty_noise"; else cat; fi; } | tr '\n' ' ' || true)"
}

path_index() { # <dir> <path-value>; 0 when absent
  local i=1 entry
  local IFS=:
  for entry in $2; do
    [[ $entry == "$1" ]] && {
      echo "$i"
      return
    }
    i=$((i + 1))
  done
  echo 0
}

# The seven directories $ZDOTDIR/.zshenv puts in front of PATH, as
# "<check-name> <directory>". Their order among themselves is not specified.
path_entries() { # <home> <xdg-data-home>
  cat <<EOF
nix-profile $1/.nix-profile/bin
per-user /etc/profiles/per-user/$real_user/bin
current-system /run/current-system/sw/bin
nix-default /nix/var/nix/profiles/default/bin
local-bin $1/.local/bin
mise-shims $2/mise/shims
aqua-bin $2/aquaproj-aqua/bin
EOF
}

check_path_holds() { # <label> <path-value> <home> <xdg-data-home>
  local label=$1 value=$2 name dir
  while read -r name dir; do
    if (($(path_index "$dir" "$value") > 0)); then
      ok "$label-$name"
    else
      fail "$label-$name" "$dir is not on PATH=$value"
    fi
  done < <(path_entries "$3" "$4")
}

check_path_before() { # <label> <path-value> <home> <xdg-data-home> <dir> <suffix>
  local label=$1 value=$2 name dir pos other
  other=$(path_index "$5" "$value")
  while read -r name dir; do
    pos=$(path_index "$dir" "$value")
    if ((pos > 0 && other > 0 && pos < other)); then
      ok "$label-$name-before-$6"
    else
      fail "$label-$name-before-$6" \
        "$dir at $pos, $5 at $other in PATH=$value"
    fi
  done < <(path_entries "$3" "$4")
}

check_path_before_usr_bin() { # <label> <path-value> <home> <xdg-data-home>
  check_path_before "$1" "$2" "$3" "$4" /usr/bin usr-bin
}

tree_of() { # <dir>
  (cd "$1" && find . | LC_ALL=C sort)
}

home=$(new_home default)
before_tree=$(tree_of "$home")

# Exported variables, read by a child process so that a value kept as a shell
# parameter alone fails.
vars=$(run_zsh "$home" -c printenv 2>/dev/null) || true
is xdg-config-home "$home/.config" "$(field XDG_CONFIG_HOME "$vars")"
is xdg-data-home "$home/.local/share" "$(field XDG_DATA_HOME "$vars")"
is xdg-state-home "$home/.local/state" "$(field XDG_STATE_HOME "$vars")"
is xdg-cache-home "$home/.cache" "$(field XDG_CACHE_HOME "$vars")"
is zdotdir "$home/.config/zsh" "$(field ZDOTDIR "$vars")"
is atuin-home "$home/.local/share/atuin" "$(field ATUIN_HOME "$vars")"
# With ATUIN_HOME set, atuin reads $ATUIN_HOME/config.toml unless this is set.
is atuin-config-dir "$home/.config/atuin" "$(field ATUIN_CONFIG_DIR "$vars")"
# aqua verifies checksums and refuses a tool with none recorded, whatever the
# repository's aqua.yaml says.
is aqua-enforce-checksum true "$(field AQUA_ENFORCE_CHECKSUM "$vars")"
is aqua-enforce-require-checksum true "$(field AQUA_ENFORCE_REQUIRE_CHECKSUM "$vars")"
# Each variable nix/darwin.nix repeats in launchd.user.envVariables, for apps
# launchd starts without a shell, has the same value here (docs/design.md
# "Environment variables").
launchd_vars=$(awk '/launchd\.user\.envVariables = \{/ { inside = 1; next }
  inside && /^ *\};/ { exit }
  inside && match($0, /^ *[A-Za-z_][A-Za-z0-9_]* = "[^"]*";/) {
    line = $0; sub(/^ */, "", line); sub(/";.*$/, "", line); sub(/ = "/, "=", line); print line }' \
  "$repo_dir/nix/darwin.nix")
if [[ -z $launchd_vars ]]; then
  fail launchd-vars-read "no NAME = \"value\"; line was read from launchd.user.envVariables in nix/darwin.nix"
fi
while IFS= read -r entry; do
  [[ -n $entry ]] || continue
  is "launchd-equals-zshenv-${entry%%=*}" "${entry#*=}" "$(field "${entry%%=*}" "$vars")"
done <<<"$launchd_vars"
is editor nvim "$(field EDITOR "$vars")"
is visual nvim "$(field VISUAL "$vars")"
is pager less "$(field PAGER "$vars")"
is manpager 'less -R' "$(field MANPAGER "$vars")"

# en_US.UTF-8 where libc can load it, and C.UTF-8 where it cannot, as on a
# stock Ubuntu, where a missing LANG makes every child process warn. `locale`
# loads a locale the same way, so it says which this host should get.
if [[ $(env -i LC_ALL=en_US.UTF-8 locale charmap 2>/dev/null) == UTF-8 ]]; then
  want_lang=en_US.UTF-8
else
  want_lang=C.UTF-8
fi
is lang-en-us-where-libc-has-it "$want_lang" "$(field LANG "$vars")"
is lang-c-utf8-when-en-us-absent C.UTF-8 \
  "$(field LANG "$(printenv_without_en_us "$home" 2>/dev/null)")"

# With no ~/.kube, KUBECONFIG is not exported at all, not even empty.
is kubeconfig-unset-without-kube-dir 0 "$(grep -c '^KUBECONFIG=' <<<"$vars" || true)"

# KUBECONFIG lists ~/.kube/config and then each ~/.kube/*.yaml that is a file or
# a symlink to one, not a directory or a dangling symlink. The same HOME without
# and then with the directory shows that nothing else changes.
kube_home=$(new_home kube)
kube_vars_before=$(run_zsh "$kube_home" -c printenv 2>/dev/null) || true
kube_output_before=$(run_zsh "$kube_home" -c true 2>&1) || true
mkdir -p "$kube_home/.kube/x.yaml"
touch "$kube_home/.kube/config" "$kube_home/.kube/homelab.yaml" "$kube_home/.kube/notes.txt" \
  "$kube_home/cluster.conf"
ln -s "$kube_home/cluster.conf" "$kube_home/.kube/linked.yaml"
ln -s "$kube_home/.kube/missing" "$kube_home/.kube/dangling.yaml"
kube_vars=$(run_zsh "$kube_home" -c printenv 2>/dev/null) || true
is kubeconfig-lists-config-then-yaml \
  "$kube_home/.kube/config:$kube_home/.kube/homelab.yaml:$kube_home/.kube/linked.yaml" \
  "$(field KUBECONFIG "$kube_vars")"
kube_dir_config_home=$(new_home kube-config-dir)
mkdir -p "$kube_dir_config_home/.kube/config"
touch "$kube_dir_config_home/.kube/homelab.yaml"
is kubeconfig-skips-config-directory "$kube_dir_config_home/.kube/homelab.yaml" \
  "$(field KUBECONFIG "$(run_zsh "$kube_dir_config_home" -c printenv 2>/dev/null)")"
# A name with a colon would split the list, and its tail would name a file
# relative to the working directory.
kube_colon_home=$(new_home kube-colon)
mkdir -p "$kube_colon_home/.kube"
touch "$kube_colon_home/.kube/config" "$kube_colon_home/.kube/team:prod.yaml"
is kubeconfig-drops-names-with-colon "$kube_colon_home/.kube/config" \
  "$(field KUBECONFIG "$(run_zsh "$kube_colon_home" -c printenv 2>/dev/null)")"
is kube-dir-env-unchanged-apart-from-kubeconfig "" \
  "$(diff <(grep -v '^KUBECONFIG=' <<<"$kube_vars_before" | LC_ALL=C sort) \
    <(grep -v '^KUBECONFIG=' <<<"$kube_vars" | LC_ALL=C sort) | tr '\n' ' ')"
is kube-dir-output-unchanged "$kube_output_before" "$(run_zsh "$kube_home" -c true 2>&1)"
# A value the caller set, such as a cluster chosen for one session, is kept.
is kubeconfig-caller-value-kept "$work_dir/caller-kubeconfig" \
  "$(field KUBECONFIG "$(env -i HOME="$kube_home" TERM=dumb PATH="$base_path" \
    KUBECONFIG="$work_dir/caller-kubeconfig" "$zsh_bin" -c printenv 2>/dev/null)")"

nonlogin_path=$(run_zsh "$home" -c 'print -r -- $PATH' 2>/dev/null) || true
check_path_holds path "$nonlogin_path" "$home" "$home/.local/share"
is nonlogin-git-from-nix-profile "$home/.nix-profile/bin/git" \
  "$(run_zsh "$home" -c 'command -v git' 2>/dev/null)"

login_path=$(run_zsh "$home" -lc 'print -r -- $PATH' 2>/dev/null) || true
check_path_holds login-path "$login_path" "$home" "$home/.local/share"
# /etc/zprofile can push what .zshenv set behind the system directories (macOS's
# runs path_helper), so $ZDOTDIR/.zprofile puts the same directories back in
# front of /usr/bin.
check_path_before_usr_bin login-path "$login_path" "$home" "$home/.local/share"
is login-git-from-nix-profile "$home/.nix-profile/bin/git" \
  "$(run_zsh "$home" -lc 'command -v git' 2>/dev/null)"

# A startup file that prints breaks every consumer of `zsh -c`, and an error on
# stderr is how a missing optional file announces that it was read anyway.
is nonlogin-quiet-stdout "" "$(run_zsh "$home" -c true 2>/dev/null)"
is nonlogin-quiet-stderr "" "$(run_zsh "$home" -c true 2>&1 >/dev/null)"
is login-quiet-stdout "" "$(run_zsh "$home" -lc true 2>/dev/null)"
is login-quiet-stderr "" "$(run_zsh "$home" -lc true 2>&1 >/dev/null)"

# .zshrc is read by interactive shells only, so nothing above may have touched
# $HOME. The completion cache below is created by the interactive run.
is home-tree-unchanged-by-noninteractive "" \
  "$(LC_ALL=C comm -13 <(echo "$before_tree") <(tree_of "$home") | tr '\n' ' ')"

probe=$work_dir/interactive.vars
log=$work_dir/interactive.log
# A shell with no zsh files at all: the baseline for what the platform prints
# and defines on its own.
bare_home=$work_dir/bare
mkdir -p "$bare_home"
bare_probe=$work_dir/bare.vars
bare_log=$work_dir/bare.log
tty_noise="not interactive and can't open terminal"
run_interactive "$bare_home" "$bare_probe" "$bare_log"

run_interactive "$home" "$probe" "$log"
ran_and_quiet interactive-shell "$probe" "$log"
# An interactive shell reads /etc/zshrc just before .zshrc, and nix-darwin's
# puts /opt/homebrew/bin first (brew shellenv); .zshrc puts the profiles back.
# No /etc file here does that, so the probe does it before sourcing .zshrc.
# A home of its own: this shell writes a completion dump, which the checks on
# $home below must find only where .zshrc itself put it.
rc_home=$(new_home rc-order)
rc_path=$(run_zsh "$rc_home" -ic 'path=(/opt/homebrew/bin $path); source $ZDOTDIR/.zshrc >/dev/null 2>&1; print -r -- $PATH' 2>/dev/null | tail -n 1) || true
check_path_before interactive-rc "$rc_path" "$rc_home" "$rc_home/.local/share" /opt/homebrew/bin homebrew
probe_text=$(cat "$probe" 2>/dev/null) || true
is interactive-savehist-zero 0 "$(field SAVEHIST "$probe_text")"
is interactive-histfile-unset "" "$(field HISTFILE "$probe_text")"

histsize=$(field HISTSIZE "$probe_text")
if [[ $histsize == [0-9]* ]] && ((histsize > 1)); then
  ok interactive-histsize-keeps-a-session
else
  fail interactive-histsize-keeps-a-session \
    "up-arrow needs more than one line of in-memory history, HISTSIZE=$histsize"
fi

# With no powerlevel10k in a profile, a plain prompt: no command substitution, and
# promptsubst left off so that a directory or branch name cannot be run as a
# command.
is interactive-promptsubst-off off "$(field PROMPTSUBST "$probe_text")"
case $(field PROMPT "$probe_text") in
*'$('* | *'`'*) fail interactive-prompt-without-command-substitution \
  "PROMPT=$(field PROMPT "$probe_text")" ;;
*) ok interactive-prompt-without-command-substitution ;;
esac

# zsh picks the vi keymap when EDITOR or VISUAL contains "vi", which .zshenv's
# EDITOR=nvim does, and that takes Ctrl+a, Ctrl+e and Ctrl+k away.
is interactive-keymap-emacs 'bindkey -A emacs main' "$(field KEYMAP_MAIN "$probe_text")"
for option in interactivecomments autocd autopushd pushdignoredups histignoredups; do
  is "interactive-option-$option" on "$(field "OPTION_$option" "$probe_text")"
done
is interactive-option-no-beep off "$(field OPTION_beep "$probe_text")"

# The one compinit in .zshrc sees each Nix profile's site-functions, where gh
# and the other packages put their completions. Ubuntu's /etc/zsh/zshrc runs a
# compinit of its own, dumping into $ZDOTDIR, unless skip_global_compinit is set.
is interactive-profile-completion-registered _dots_stub \
  "$(field COMPLETION_STUB "$probe_text")"
is interactive-skip-global-compinit 1 "$(field SKIP_GLOBAL_COMPINIT "$probe_text")"

# Abbreviations, from abx and home/.config/abx/config.toml, expand when Space
# or Enter runs a user widget, and, like an alias would, only for names that
# are not already a command.
is interactive-abbreviation-expands 'git status' "$(field ABBREVIATION_GST "$probe_text")"
is interactive-abbreviation-ll 'eza -l --git' "$(field ABBREVIATION_ll "$probe_text")"
is interactive-abbreviation-la 'eza -la --git' "$(field ABBREVIATION_la "$probe_text")"
is interactive-abbreviation-lt 'eza --tree --level=2' "$(field ABBREVIATION_lt "$probe_text")"
is interactive-abbreviation-b bat "$(field ABBREVIATION_b "$probe_text")"
is interactive-abbreviation-dsw dots-switch "$(field ABBREVIATION_dsw "$probe_text")"
# With no host recorded, dots-switch says so and runs nothing.
is interactive-dots-switch-no-host \
  "dots-switch: $home/.config/dotfiles/host names no host (empty), which the bootstrap records rc=2" \
  "$(field SWITCH "$probe_text")"
# Only at the primary prompt with the word ending at the cursor: not a word
# with text to its right (Ctrl+a to fix a typo), not a line inside an open
# quote or a heredoc, not vared. The probe sets the zle parameters as a widget
# sees them (measured under a pty): CONTEXT is start at the primary prompt,
# cont at a continuation line, where PREBUFFER holds the lines before it, and
# vared in vared. abx 0.2.1 added these guards (paveg/abx#18), and abx's own
# tests break each one, so these checks have no mutant in tests/mutate.sh:
# they catch a pin to an abx without them.
is interactive-abbreviation-not-with-text-right g "$(field ABBREVIATION_TEXT_RIGHT "$probe_text")"
is interactive-abbreviation-not-on-continuation gst "$(field ABBREVIATION_CONTINUATION "$probe_text")"
is interactive-abbreviation-not-in-vared g "$(field ABBREVIATION_VARED "$probe_text")"
# Space runs abx's widget by name: zsh-autosuggestions, where a profile has
# it, wraps self-insert too, so a user widget alone proves nothing.
case $(field SPACE "$probe_text"):$(field SPACE_TYPE "$probe_text") in
abx-expand:user:*) ok interactive-space-expands-abbreviations ;;
*) fail interactive-space-expands-abbreviations \
  "Space runs $(field SPACE "$probe_text") ($(field SPACE_TYPE "$probe_text")), not abx-expand" ;;
esac
case $(field ENTER_TYPE "$probe_text") in
user:*) ok interactive-enter-expands-abbreviations ;;
*) fail interactive-enter-expands-abbreviations "Enter runs $(field ENTER_TYPE "$probe_text")" ;;
esac
# zsh-autosuggestions restores its suggestion after a widget it does not know
# accepts the line, which leaves the suggestion drawn on the accepted line.
# Its ZSH_AUTOSUGGEST_CLEAR_WIDGETS holds accept-line by default, and abx
# wraps accept-line by name, so Enter has to stay bound to accept-line.
is interactive-enter-clears-suggestion accept-line "$(field ENTER "$probe_text")"

# "Aliases: none by default": compare with a HOME that has no zsh files at all,
# so zsh's own aliases and anything /etc adds are not counted.
is interactive-no-aliases-added "" \
  "$(LC_ALL=C comm -13 \
    <(grep '^ALIAS ' "$bare_probe" 2>/dev/null | LC_ALL=C sort) \
    <(grep '^ALIAS ' "$probe" 2>/dev/null | LC_ALL=C sort) | tr '\n' ' ')"

# compinit writes its dump only into a directory that exists, which .zshrc
# creates; a completion function's cache creates its own.
if [[ -f $home/.cache/zsh/zcompdump ]]; then
  ok completion-dump-created
else
  fail completion-dump-created "$home/.cache/zsh/zcompdump does not exist"
fi

is no-history-file "" "$(cd "$home" && find . -name '*zsh_history*' | LC_ALL=C sort)"

# The probe stores one completion cache entry, the way a completion function
# does, so the use-cache and cache-path zstyles decide where it lands.
is completion-cache-in-xdg-cache ./.cache/zsh/zcompcache/_dots_probe_cache \
  "$(cd "$home" && find . -name _dots_probe_cache | LC_ALL=C sort)"

stray=
for entry in $(cd "$home" && ls -A); do
  case $entry in
  .zshenv | .config | .cache | .nix-profile | .claude | .local | agents) ;;
  *) stray="$stray $entry" ;;
  esac
done
is home-allowlist "" "$stray"

# $HOME above only lists its top level; a stray history or completion dump also
# lands in $ZDOTDIR, so compare the whole tree too. abx writes its cache
# under .cache/abx.
added=$(LC_ALL=C comm -13 <(echo "$before_tree") <(tree_of "$home") |
  grep -vE '^\./\.cache(/(zsh|abx)(/.*)?)?$' || true)
is home-tree-adds-only-cache "" "$added"

# The optional files: a work profile under the fixed ~/.config path, a local zsh
# override in $ZDOTDIR, every command the Nix profile installs, and the ones
# whose key bindings .zshrc sets up.
fix_home=$(new_home fixtures)
add_profile_stubs "$fix_home"
add_command_stubs "$fix_home"
add_fixtures "$fix_home"
fix_vars=$(run_zsh "$fix_home" -c printenv 2>/dev/null) || true
is static-env-sourced static-env "$(field DOTS_STATIC_ENV "$fix_vars")"

# On work-mac every shell lets aqua read its registry through ghtkn, with a
# default app the work ghtkn.yaml defines. No shell, work or personal, sets a
# variable that makes aqua ignore ghtkn (ADR 0004).
work_home=$(new_home work-profile)
mkdir -p "$work_home/.config/dots-work"
cp -R "$profile_src/." "$work_home/.config/dots-work/"
work_vars=$(run_zsh "$work_home" -c printenv 2>/dev/null) || true
is work-aqua-ghtkn-enabled true "$(field AQUA_GHTKN_ENABLED "$work_vars")"
work_app=$(field GHTKN_APP "$work_vars")
if [[ -n $work_app ]] && grep -qxF "  - name: $work_app" "$profile_src/ghtkn/ghtkn.yaml"; then
  ok work-ghtkn-app-defined
else
  fail work-ghtkn-app-defined "GHTKN_APP is '$work_app', which $profile_src/ghtkn/ghtkn.yaml does not define"
fi
personal_vars=$(run_zsh "$(new_home personal-env)" -c printenv 2>/dev/null) || true
for name in GITHUB_TOKEN AQUA_GITHUB_TOKEN AQUA_KEYRING_ENABLED; do
  is "never-set-$name" "personal 0, work 0" \
    "personal $(grep -c "^$name=" <<<"$personal_vars"), work $(grep -c "^$name=" <<<"$work_vars")"
done

fix_probe=$work_dir/fixtures.vars
fix_log=$work_dir/fixtures.log
run_interactive "$fix_home" "$fix_probe" "$fix_log"
ran_and_quiet fixtures-interactive-shell "$fix_probe" "$fix_log"
fix_text=$(cat "$fix_probe" 2>/dev/null) || true
is interactive-zshrc-local-from-zdotdir zdotdir "$(field LOCAL_RC "$fix_text")"
# Ctrl+g runs the repository's ghq widget (a user widget, whatever it is named).
is interactive-ctrl-g-dots-widget "user:$(field CTRL_G "$fix_text")" \
  "$(field CTRL_G_TYPE "$fix_text")"
# No abbreviation is a command on PATH, the Nix profile's included, a builtin,
# or a reserved word.
is interactive-abbreviations-shadow-nothing "" \
  "$(grep '^SHADOWED ' "$fix_probe" 2>/dev/null | tr '\n' ' ' || true)"
# dots-switch runs the switch for the recorded host on the checkout, from any
# directory, and passes its own arguments on.
checkout=$fix_home/repos/github.com/paveg/dotfiles
is interactive-dots-switch-darwin \
  "sudo darwin-rebuild switch --flake $checkout#personal-mac --show-trace rc=0" \
  "$(field SWITCH "$fix_text")"
is interactive-dots-switch-wsl \
  "nix run --inputs-from $checkout home-manager -- switch --flake $checkout#probe-user@wsl rc=0" \
  "$(field SWITCH_WSL "$fix_text")"

# With powerlevel10k installed but no terminal, the prompt stays the plain one
# and no instant prompt is read, so a shell an agent drives starts no gitstatusd.
is interactive-no-terminal-plain-prompt '%~ %# ' "$(field PROMPT "$fix_text")"
is interactive-no-terminal-no-instant-prompt none "$(field INSTANT_PROMPT_EARLY "$fix_text")"

# On a terminal, Ctrl+t and Alt+c run fzf's widgets, and Ctrl+r runs the widget
# atuin's init script binds, which has to come after fzf's.
term_probe=$work_dir/terminal.vars
term_log=$work_dir/terminal.log
run_on_terminal "$fix_home" "$term_probe" "$term_log"
term_text=$(cat "$term_probe" 2>/dev/null) || true
if grep -qxF "$terminal_timeout" "$term_log"; then
  fail terminal-shell-ran-with-zle \
    "$terminal_timeout; log: $(tail -c 200 "$term_log" | tr '\r\n' '  ')"
else
  is terminal-shell-ran-with-zle on "$(field ZLE "$term_text")"
fi
is interactive-ctrl-t-fzf-file-widget fzf-file-widget "$(field CTRL_T "$term_text")"
is interactive-alt-c-fzf-cd-widget fzf-cd-widget "$(field ALT_C "$term_text")"
is interactive-ctrl-r-atuin-widget atuin-search "$(field CTRL_R "$term_text")"
# On a terminal powerlevel10k draws the prompt with the repository's
# .p10k.zsh, and its instant prompt runs before the rest of .zshrc.
is interactive-prompt-p10k 'p10k-stub ' "$(field PROMPT "$term_text")"
# The expected list comes from the file itself, so restyling the prompt does
# not need an edit here; an empty list means the file set none.
p10k_elements=$("$zsh_bin" -fc 'source "$1" 2>/dev/null; print -r -- "${POWERLEVEL9K_LEFT_PROMPT_ELEMENTS-}"' zsh "$home/.config/zsh/.p10k.zsh")
is interactive-p10k-config-sourced "${p10k_elements:-the file sets no POWERLEVEL9K_LEFT_PROMPT_ELEMENTS}" "$(field P10K_ELEMENTS "$term_text")"
is interactive-p10k-instant-prompt-first 1 "$(field INSTANT_PROMPT_EARLY "$term_text")"

# With no terminal, an interactive shell prints nothing on stderr: fzf's init
# script restores options through one that cannot change there. The empty string,
# not a shell with no zsh files, is the reference, because Ubuntu's /etc/zsh/zshrc
# runs compinit in that shell and prints "initialization aborted".
no_terminal_stderr() { # <home>
  (cd "$work_dir" && detached env -i HOME="$1" TERM=xterm-256color PATH="$base_path" \
    "$zsh_bin" -i -c 'echo hi' </dev/null 2>&1 >/dev/null) || true
}
is no-terminal-stderr-empty '' "$(no_terminal_stderr "$fix_home")"

# A stdout that is not a terminal gets the commands' output and nothing else,
# such as the escape sequences that turn mouse reporting off at the first prompt.
piped_stdout() { # <home>
  (cd "$work_dir" && printf 'echo hi\n' | detached env -i HOME="$1" TERM=xterm-256color \
    PATH="$base_path" "$zsh_bin" -i 2>/dev/null | od -c) || true
}
is piped-stdout-as-bare "$(piped_stdout "$bare_home")" "$(piped_stdout "$home")"

# The stubs record what they were given; fzf picks the first line it reads.
url_home=$(new_home url-open)
url_stubs=$url_home/.nix-profile/bin
url_script=$url_home/.local/bin/herdr-url-open
cat >"$url_stubs/herdr" <<'STUB'
#!/bin/sh
echo "$*" >"$URL_STUB_DIR/herdr-args"
cat "$URL_STUB_DIR/scrollback"
STUB
cat >"$url_stubs/fzf" <<'STUB'
#!/bin/sh
tee "$URL_STUB_DIR/fzf-input" | head -n 1
STUB
cat >"$url_stubs/open" <<'STUB'
#!/bin/sh
echo "$*" >>"$URL_STUB_DIR/open-args"
STUB
printf '#!/bin/sh\nexit 0\n' >"$url_stubs/sleep"
chmod +x "$url_stubs/herdr" "$url_stubs/fzf" "$url_stubs/open" "$url_stubs/sleep"

url_open() { # [NAME=value]...
  rm -f "$url_stubs/herdr-args" "$url_stubs/fzf-input" "$url_stubs/open-args"
  env -i HOME="$url_home" PATH="$base_path" URL_STUB_DIR="$url_stubs" "$@" "$zsh_bin" "$url_script" 2>&1 || echo "exit=$?"
}
url_file() { # <name>
  { cat "$url_stubs/$1" 2>/dev/null || true; } | tr '\n' ' '
}

printf 'see https://example.org/b?x=1 and (https://example.com/a)\n"https://example.org/b?x=1" http://example.net\n' \
  >"$url_stubs/scrollback"
is url-open-no-pane "herdr-url-open: no pane id (run from a herdr keybinding) exit=1" "$(url_open | tr '\n' ' ' | sed 's/ $//')"
url_open HERDR_PANE_ID=7 >/dev/null
is url-open-reads-pane-scrollback 'pane read 7 --source recent-unwrapped --lines 5000 ' "$(url_file herdr-args)"
is url-open-prefers-active-pane 'pane read 9 --source recent-unwrapped --lines 5000 ' \
  "$(url_open HERDR_PANE_ID=7 HERDR_ACTIVE_PANE_ID=9 >/dev/null; url_file herdr-args)"
is url-open-offers-each-url-once 'http://example.net https://example.com/a https://example.org/b?x=1 ' "$(url_file fzf-input)"
is url-open-opens-the-chosen-url 'http://example.net ' "$(url_file open-args)"
printf 'nothing to open here\n' >"$url_stubs/scrollback"
is url-open-without-urls 'No URLs in pane scrollback.' "$(url_open HERDR_PANE_ID=7)"

# The shell's own last command records that it ran to the end, so a shell that
# died early cannot pass as one left alone.
herdr_home=$(new_home herdr-autostart)
printf '#!/bin/sh\necho started >"$HOME/herdr-started"\n' >"$herdr_home/.nix-profile/bin/herdr"
chmod +x "$herdr_home/.nix-profile/bin/herdr"
herdr_probe=$work_dir/herdr-autostart.zsh
printf 'echo done >"$HOME/herdr-done"\nexit\n' >"$herdr_probe"

herdr_outcome() { # <home> <interactive|sourced> [NAME=value]...
  local home=$1 mode=$2 started=not-started finished=cut-short
  shift 2
  rm -f "$home/herdr-started" "$home/herdr-done" "$home/herdr-err"
  if [[ $mode == interactive ]]; then
    (cd "$work_dir" && detached env -i HOME="$home" TERM=dumb PATH="$base_path" "$@" "$zsh_bin" -i \
      <"$herdr_probe" >/dev/null 2>"$home/herdr-err") || true
  else
    (cd "$work_dir" && detached env -i HOME="$home" TERM=dumb PATH="$base_path" "$@" "$zsh_bin" -c \
      'source $ZDOTDIR/.zshrc; echo done >"$HOME/herdr-done"' </dev/null >/dev/null 2>"$home/herdr-err") || true
  fi
  [[ ! -e $home/herdr-started ]] || started=started
  [[ ! -e $home/herdr-done ]] || finished=finished
  # A shell that tried to exec a herdr it does not have says so, and carries on.
  ! grep -qF "command not found: herdr" "$home/herdr-err" || finished=$finished/complained
  echo "$started/$finished"
}

is herdr-autostart-ghostty 'started/cut-short' "$(herdr_outcome "$herdr_home" interactive TERM_PROGRAM=ghostty)"
is herdr-autostart-windows-terminal 'started/cut-short' "$(herdr_outcome "$herdr_home" interactive WT_SESSION=1)"
is herdr-no-autostart-other-terminal 'not-started/finished' "$(herdr_outcome "$herdr_home" interactive TERM_PROGRAM=vscode)"
is herdr-no-autostart-no-terminal-name 'not-started/finished' "$(herdr_outcome "$herdr_home" interactive)"
is herdr-no-autostart-not-interactive 'not-started/finished' \
  "$(herdr_outcome "$herdr_home" sourced TERM_PROGRAM=ghostty)"
# Each variable alone on top of an allowlisted terminal, so a condition that
# drops one of a pair, such as SSH_TTY next to SSH_CONNECTION, is seen.
for herdr_var in HERDR_ENV=1 HERDR_PANE_ID=1 TMUX=/tmp/tmux-0/default,1,0 \
  'SSH_CONNECTION=198.51.100.1 5 198.51.100.2 22' SSH_TTY=/dev/pts/0 CI=true; do
  is "herdr-no-autostart-${herdr_var%%=*}" 'not-started/finished' \
    "$(herdr_outcome "$herdr_home" interactive TERM_PROGRAM=ghostty "$herdr_var")"
done
# A herdr that Homebrew's directory still provides would be started for real,
# so the check runs only where none is reachable.
herdr_missing_home=$(new_home herdr-missing)
if [[ -n $(cd "$work_dir" && env -i HOME="$herdr_missing_home" TERM=dumb PATH="$base_path" "$zsh_bin" -ic 'command -v herdr' </dev/null 2>/dev/null) ]]; then
  echo "skip: herdr-no-autostart-missing (a herdr is reachable without the stub)"
else
  is herdr-no-autostart-missing 'not-started/finished' \
    "$(herdr_outcome "$herdr_missing_home" interactive TERM_PROGRAM=ghostty)"
fi

# Each XDG variable the caller sets is kept, ZDOTDIR follows XDG_CONFIG_HOME,
# and everything derived from an XDG directory follows it too. $HOME holds only
# ~/.zshenv here, so a file read from $HOME instead of $ZDOTDIR is missing.
alt_home=$work_dir/caller-xdg
mkdir -p "$alt_home/.nix-profile/bin"
cp "$home_src/.zshenv" "$alt_home/.zshenv" 2>/dev/null || :
mkdir -p "$alt_home/.config/dots-work/env"
echo 'export DOTS_STATIC_ENV=static-env' >"$alt_home/.config/dots-work/env/static.env"
alt=$work_dir/caller-dirs
mkdir -p "$alt/config"
cp -R "$home_src/.config/." "$alt/config/"
alt_env=(HOME="$alt_home" TERM=dumb PATH="$base_path"
  XDG_CONFIG_HOME="$alt/config" XDG_DATA_HOME="$alt/data"
  XDG_STATE_HOME="$alt/state" XDG_CACHE_HOME="$alt/cache")
alt_vars=$(env -i "${alt_env[@]}" "$zsh_bin" -c printenv 2>/dev/null) || true
is caller-xdg-config-home-kept "$alt/config" "$(field XDG_CONFIG_HOME "$alt_vars")"
is caller-xdg-data-home-kept "$alt/data" "$(field XDG_DATA_HOME "$alt_vars")"
is caller-xdg-state-home-kept "$alt/state" "$(field XDG_STATE_HOME "$alt_vars")"
is caller-xdg-cache-home-kept "$alt/cache" "$(field XDG_CACHE_HOME "$alt_vars")"
is caller-zdotdir-follows-config-home "$alt/config/zsh" "$(field ZDOTDIR "$alt_vars")"
is caller-atuin-home-follows-data-home "$alt/data/atuin" "$(field ATUIN_HOME "$alt_vars")"
is caller-atuin-config-dir-follows-config-home "$alt/config/atuin" \
  "$(field ATUIN_CONFIG_DIR "$alt_vars")"
is caller-static-env-from-home-config static-env "$(field DOTS_STATIC_ENV "$alt_vars")"
is caller-quiet-stderr "" \
  "$(env -i "${alt_env[@]}" "$zsh_bin" -c true 2>&1 >/dev/null)"
alt_path=$(env -i "${alt_env[@]}" "$zsh_bin" -c 'print -r -- $PATH' 2>/dev/null) || true
for name in mise-shims aqua-bin; do
  case $name in
  mise-shims) dir=$alt/data/mise/shims ;;
  aqua-bin) dir=$alt/data/aquaproj-aqua/bin ;;
  esac
  if (($(path_index "$dir" "$alt_path") > 0)); then
    ok "caller-path-$name"
  else
    fail "caller-path-$name" "$dir is not on PATH=$alt_path"
  fi
done

# A world-writable directory on fpath, which compaudit calls insecure on every
# system (a group-writable one passes on Linux when the group is the user's
# own), must not stop completion: without a terminal to answer compinit's
# question, it would abort.
insecure_home=$(new_home insecure-fpath)
chmod o+w "$insecure_home/.nix-profile/share/zsh/site-functions"
insecure_probe=$work_dir/insecure-fpath.vars
insecure_log=$work_dir/insecure-fpath.log
run_interactive "$insecure_home" "$insecure_probe" "$insecure_log"
ran_and_quiet insecure-fpath-interactive-shell "$insecure_probe" "$insecure_log"
insecure_count=$(field COMPLETION_COUNT "$(cat "$insecure_probe" 2>/dev/null)")
if [[ $insecure_count == [0-9]* ]] && ((insecure_count > 0)); then
  ok insecure-fpath-completion-initialized
else
  fail insecure-fpath-completion-initialized \
    "_comps holds '$insecure_count' entries; log: $(tr '\n' ' ' <"$insecure_log" | cut -c1-200)"
fi

# The completion cache follows a caller-set XDG_CACHE_HOME, and nothing lands in
# ~/.cache instead.
cache_home=$(new_home caller-cache)
alt_cache=$work_dir/caller-cache-dir
cache_probe=$work_dir/caller-cache.vars
cache_log=$work_dir/caller-cache.log
run_interactive "$cache_home" "$cache_probe" "$cache_log" XDG_CACHE_HOME="$alt_cache"
ran_and_quiet caller-cache-interactive-shell "$cache_probe" "$cache_log"
if [[ -f $alt_cache/zsh/zcompdump ]]; then
  ok caller-cache-holds-completion-dump
else
  fail caller-cache-holds-completion-dump "no completion dump at $alt_cache/zsh/zcompdump"
fi
if [[ -e $cache_home/.cache ]]; then
  fail caller-cache-home-cache-untouched \
    "$cache_home/.cache exists: $(cd "$cache_home" && find .cache | tr '\n' ' ')"
else
  ok caller-cache-home-cache-untouched
fi

# Completions that commands print themselves (dots_completions in .zshrc). The
# stubs log each call: deno prints a function file, which goes on fpath; pnpm a
# script that calls compdef, which is sourced; op prints nothing, which is not
# kept. A second shell prints none again; an output a week old, or older than
# its command, is printed again.
gen_home=$(new_home generated-completions)
gen_bin=$gen_home/.nix-profile/bin
gen_dir=$gen_home/.cache/zsh/completions
gen_calls=$work_dir/generated-completion-calls
: >"$gen_calls"
# The output sits next to the stub, since a /bin/sh such as dash has no $'...'.
gen_stub() { # <command> <args> <output>
  printf '%s' "$3" >"$work_dir/$1.completion"
  printf '#!/bin/sh\necho %s >>%s\n[ "$*" = "%s" ] && cat %s\nexit 0\n' \
    "$1" "$gen_calls" "$2" "$work_dir/$1.completion" >"$gen_bin/$1"
  chmod +x "$gen_bin/$1"
}
gen_stub deno 'completions zsh' $'#compdef deno\n_deno() { : }\n_deno "$@"\n'
gen_stub pnpm 'completion zsh' $'_dots_pnpm() { : }\ncompdef _dots_pnpm pnpm\n'
gen_stub op 'completion zsh' ''
gen_count() { # <command>
  grep -cx "$1" "$gen_calls" || true
}
gen_run() { # <label>
  run_interactive "$gen_home" "$work_dir/$1.vars" "$work_dir/$1.log"
  ran_and_quiet "$1-interactive-shell" "$work_dir/$1.vars" "$work_dir/$1.log"
  gen_probe=$(cat "$work_dir/$1.vars" 2>/dev/null) || true
}
gen_run generated-completions
is generated-completion-on-fpath _deno "$(field COMPLETION_deno "$gen_probe")"
is generated-completion-sourced _dots_pnpm "$(field COMPLETION_pnpm "$gen_probe")"
is generated-completion-empty-not-kept "" "$(cd "$gen_dir" && find . -name '*op*' | tr '\n' ' ')"
gen_run generated-completions-again
is generated-completion-kept "1 1" "$(gen_count deno) $(gen_count pnpm)"
# Older than a week, but newer than its command.
touch -t 201901010000 "$gen_bin/deno"
touch -c -t 202001010000 "$gen_dir/_deno"
gen_run generated-completions-old
is generated-completion-remade-when-old 2 "$(gen_count deno)"
# Fresh, but older than its command.
touch -t 203001010000 "$gen_bin/pnpm"
gen_run generated-completions-command-newer
is generated-completion-remade-when-command-newer 2 "$(gen_count pnpm)"

echo "summary: $checks checks, $failures failed (zsh $zsh_bin, home $home_src)"
if ((failures > 0)); then exit 1; fi
