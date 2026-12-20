#!/usr/bin/env bash
# Break one condition of the shell files at a time and require the checks in
# tests/shell.sh that cover it to fail. A surviving mutant means those checks
# prove nothing. Every check has a mutant here except the `-ran` checks and
# terminal-shell-ran-with-zle, which guard this harness rather than the files
# under test, the interactive-abbreviation-not-* checks, which check abx's own
# guards (abx's tests break each one), and
# fixtures-interactive-shell-log-quiet, whose run has every optional file in
# place and so cannot see one being read when it is missing.
# Env: ZSH_BIN overrides the zsh to test. ABX_PLUGIN is passed on to
# tests/shell.sh.
set -euo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
zsh_bin=${ZSH_BIN:-$(command -v zsh)}
base_path=/usr/bin:/bin:/usr/sbin:/sbin

# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

run_mutant() { # <dir> <check>... <file> <old> <new>
  local dir=$1 checks=$2 file=$3 old=$4 new=$5 out
  cp -R "$repo_dir/home/." "$dir/"
  mutate_apply "$dir/$file" "$old" "$new" || return
  out=$("$repo_dir/tests/shell.sh" "$dir" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

# <file> is relative to a copy of profiles/work.example/, the work profile.
run_profile_mutant() { # <dir> <check>... <file> <old> <new>
  local dir=$1 checks=$2 file=$3 old=$4 new=$5 out
  mkdir -p "$dir/home" "$dir/profile"
  cp -R "$repo_dir/home/." "$dir/home/"
  cp -R "$repo_dir/profiles/work.example/." "$dir/profile/"
  mutate_apply "$dir/profile/$file" "$old" "$new" || return
  out=$("$repo_dir/tests/shell.sh" "$dir/home" "$dir/profile" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

expect_profile_caught() { # <check>... <description> <file> <old> <new>
  mutant "$2" run_profile_mutant "$1" "$3" "$4" "$5"
}

# Login and interactive shells read /etc files that differ between macOS and
# Ubuntu, and tests/shell.sh branches on uname for the locale checks, so the
# mutants those checks grade run on macOS too.
expect_caught() { # <check>... <description> <file> <old> <new>
  if [[ -z ${mutate_runs_on-} ]] &&
    [[ $3 == *.zshrc || $3 == *.zprofile || " $1" =~ \ (login|interactive|lang)- ]]; then
    local mutate_runs_on='linux macos'
  fi
  mutant "$2" run_mutant "$1" "$3" "$4" "$5"
}

# An /etc file read after ~/.zshenv can push what .zshenv set behind the system
# directories; macOS's /etc/zprofile does it with path_helper (measured). Where
# nothing does, removing .zprofile's fix changes no PATH and the mutant cannot be
# caught, so this asks the same question the check does before running it.
etc_reorders_login_path() {
  local home=$mutate_dir/reorder-probe reordered
  mkdir -p "$home/marker"
  printf 'path=($HOME/marker $path)\n' >"$home/.zshenv"
  reordered=$(env -i HOME="$home" TERM=dumb PATH="$base_path" "$zsh_bin" -lc \
    'print -r -- $(( ${path[(i)$HOME/marker]} > ${path[(i)/usr/bin]} ))')
  [[ $reordered == 1 ]]
}

mutate_inputs home profiles/work.example nix/darwin.nix tests/shell.sh tests/packages.sh tests/fetch-abx.sh flake.lock tests/mutate.sh tests/lib/
mutate_baseline 'the files as committed' "$repo_dir/tests/shell.sh"

expect_caught zdotdir 'ZDOTDIR is never set' \
  .zshenv 'export ZDOTDIR=$XDG_CONFIG_HOME/zsh' ''
expect_caught launchd-equals-zshenv-ORCA_TELEMETRY_DISABLED 'ORCA_TELEMETRY_DISABLED is set for launchd alone' \
  .config/zsh/.zshenv 'export ORCA_TELEMETRY_DISABLED=1' ''
expect_caught launchd-equals-zshenv-HOMEBREW_NO_ANALYTICS 'HOMEBREW_NO_ANALYTICS differs from the launchd value' \
  .config/zsh/.zshenv 'export HOMEBREW_NO_ANALYTICS=1' 'export HOMEBREW_NO_ANALYTICS=0'

expect_caught zdotdir 'ZDOTDIR is set but not exported' \
  .zshenv 'export ZDOTDIR=$XDG_CONFIG_HOME/zsh' 'ZDOTDIR=$XDG_CONFIG_HOME/zsh'

expect_caught caller-zdotdir-follows-config-home 'ZDOTDIR ignores XDG_CONFIG_HOME' \
  .zshenv 'export ZDOTDIR=$XDG_CONFIG_HOME/zsh' 'export ZDOTDIR=$HOME/.config/zsh'

expect_caught 'caller-quiet-stderr caller-atuin-home-follows-data-home' \
  '$ZDOTDIR/.zshenv is sourced from $HOME instead of $ZDOTDIR' \
  .zshenv 'source $ZDOTDIR/.zshenv' 'source $HOME/.config/zsh/.zshenv'

expect_caught xdg-config-home 'XDG_CONFIG_HOME defaults to the wrong directory' \
  .zshenv 'export XDG_CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.config}' \
  'export XDG_CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.configdir}'

expect_caught caller-xdg-config-home-kept 'XDG_CONFIG_HOME overrides the value the caller set' \
  .zshenv 'export XDG_CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.config}' \
  'export XDG_CONFIG_HOME=$HOME/.config'

expect_caught caller-xdg-data-home-kept 'XDG_DATA_HOME overrides the value the caller set' \
  .zshenv 'export XDG_DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share}' \
  'export XDG_DATA_HOME=$HOME/.local/share'

expect_caught caller-xdg-state-home-kept 'XDG_STATE_HOME overrides the value the caller set' \
  .zshenv 'export XDG_STATE_HOME=${XDG_STATE_HOME:-$HOME/.local/state}' \
  'export XDG_STATE_HOME=$HOME/.local/state'

expect_caught caller-xdg-cache-home-kept 'XDG_CACHE_HOME overrides the value the caller set' \
  .zshenv 'export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$HOME/.cache}' \
  'export XDG_CACHE_HOME=$HOME/.cache'

expect_caught xdg-data-home 'XDG_DATA_HOME defaults to the wrong directory' \
  .zshenv 'export XDG_DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share}' \
  'export XDG_DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/sharedir}'

expect_caught xdg-data-home 'XDG_DATA_HOME is set but not exported' \
  .zshenv 'export XDG_DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share}' \
  'XDG_DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share}'

expect_caught xdg-state-home 'XDG_STATE_HOME defaults to the wrong directory' \
  .zshenv 'export XDG_STATE_HOME=${XDG_STATE_HOME:-$HOME/.local/state}' \
  'export XDG_STATE_HOME=${XDG_STATE_HOME:-$HOME/.local/statedir}'

expect_caught xdg-cache-home 'XDG_CACHE_HOME defaults to the wrong directory' \
  .zshenv 'export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$HOME/.cache}' \
  'export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$HOME/.cachedir}'

expect_caught xdg-cache-home 'XDG_CACHE_HOME follows XDG_CONFIG_HOME' \
  .zshenv 'export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$HOME/.cache}' \
  'export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$XDG_CONFIG_HOME/cache}'

expect_caught atuin-home 'ATUIN_HOME is never set, so atuin falls back to ~/.atuin' \
  .config/zsh/.zshenv 'export ATUIN_HOME=$XDG_DATA_HOME/atuin' ''

expect_caught atuin-home 'ATUIN_HOME is set but not exported' \
  .config/zsh/.zshenv 'export ATUIN_HOME=$XDG_DATA_HOME/atuin' \
  'ATUIN_HOME=$XDG_DATA_HOME/atuin'

expect_caught caller-atuin-home-follows-data-home 'ATUIN_HOME ignores XDG_DATA_HOME' \
  .config/zsh/.zshenv 'export ATUIN_HOME=$XDG_DATA_HOME/atuin' \
  'export ATUIN_HOME=$HOME/.local/share/atuin'

expect_caught aqua-enforce-checksum 'AQUA_ENFORCE_CHECKSUM is never set, so a repository can turn checksums off' \
  .config/zsh/.zshenv $'export AQUA_ENFORCE_CHECKSUM=true\n' ''

expect_caught aqua-enforce-checksum 'AQUA_ENFORCE_CHECKSUM is set but not exported, so aqua never sees it' \
  .config/zsh/.zshenv 'export AQUA_ENFORCE_CHECKSUM=true' 'AQUA_ENFORCE_CHECKSUM=true'

expect_caught aqua-enforce-require-checksum 'AQUA_ENFORCE_REQUIRE_CHECKSUM is never set, so a tool with no recorded checksum installs' \
  .config/zsh/.zshenv $'export AQUA_ENFORCE_REQUIRE_CHECKSUM=true\n' ''

expect_caught aqua-enforce-require-checksum 'AQUA_ENFORCE_REQUIRE_CHECKSUM is set but not exported, so aqua never sees it' \
  .config/zsh/.zshenv 'export AQUA_ENFORCE_REQUIRE_CHECKSUM=true' 'AQUA_ENFORCE_REQUIRE_CHECKSUM=true'

expect_caught atuin-config-dir 'ATUIN_CONFIG_DIR is never set, so atuin reads $ATUIN_HOME/config.toml' \
  .config/zsh/.zshenv $'export ATUIN_CONFIG_DIR=$XDG_CONFIG_HOME/atuin\n' ''

expect_caught atuin-config-dir 'ATUIN_CONFIG_DIR is set but not exported' \
  .config/zsh/.zshenv 'export ATUIN_CONFIG_DIR=$XDG_CONFIG_HOME/atuin' \
  'ATUIN_CONFIG_DIR=$XDG_CONFIG_HOME/atuin'

expect_caught caller-atuin-config-dir-follows-config-home 'ATUIN_CONFIG_DIR ignores XDG_CONFIG_HOME' \
  .config/zsh/.zshenv 'export ATUIN_CONFIG_DIR=$XDG_CONFIG_HOME/atuin' \
  'export ATUIN_CONFIG_DIR=$HOME/.config/atuin'

expect_caught editor 'EDITOR is never set' \
  .config/zsh/.zshenv 'export EDITOR=nvim' ''

expect_caught visual 'VISUAL is never set' \
  .config/zsh/.zshenv $'export VISUAL=nvim\n' ''

expect_caught pager 'PAGER is never set' \
  .config/zsh/.zshenv $'export PAGER=less\n' ''

expect_caught manpager 'MANPAGER is never set' \
  .config/zsh/.zshenv $'export MANPAGER=\'less -R\'\n' ''

expect_caught lang-c-utf8-when-en-us-absent 'LANG is en_US.UTF-8 whether or not the system has it' \
  .config/zsh/.zshenv 'export LANG=C.UTF-8' 'export LANG=en_US.UTF-8'

expect_caught lang-c-utf8-when-en-us-absent 'the fallback LANG is set but not exported' \
  .config/zsh/.zshenv 'export LANG=C.UTF-8' 'LANG=C.UTF-8'

expect_caught lang-c-utf8-when-en-us-absent \
  'the LANG probe keeps the inherited locale, so a UTF-8 one passes for en_US.UTF-8' \
  .config/zsh/.zshenv 'local LC_ALL=C; ' 'local LC_ALL; '

# The host's own answer, as tests/shell.sh asks it: where libc cannot load
# en_US.UTF-8, the check expects C.UTF-8 and these mutants cannot be caught.
# The libc of both CI runners has it, so both runs must catch them.
[[ $(env -i LC_ALL=en_US.UTF-8 locale charmap 2>/dev/null) == UTF-8 ]] ||
  mutate_host_lacks="libc here cannot load en_US.UTF-8, so the en_US.UTF-8 branch cannot be mutation-tested"
expect_caught lang-en-us-where-libc-has-it 'the LANG probe expects a codeset libc never names' \
  .config/zsh/.zshenv '[[ $langinfo[CODESET] == UTF-8 ]]' '[[ $langinfo[CODESET] == utf8 ]]'
expect_caught lang-en-us-where-libc-has-it 'LANG is C.UTF-8 even where libc has en_US.UTF-8' \
  .config/zsh/.zshenv 'export LANG=en_US.UTF-8' 'export LANG=C.UTF-8'
mutate_host_lacks=

expect_caught kubeconfig-lists-config-then-yaml 'KUBECONFIG lists the yaml files before config' \
  .config/zsh/.zshenv '($HOME/.kube/config(N-.) $HOME/.kube/*.yaml(N-.))' \
  '($HOME/.kube/*.yaml(N-.) $HOME/.kube/config(N-.))'

expect_caught kubeconfig-lists-config-then-yaml 'KUBECONFIG lists every file in ~/.kube' \
  .config/zsh/.zshenv '$HOME/.kube/*.yaml(N-.)' '$HOME/.kube/*(N-.)'

expect_caught kubeconfig-lists-config-then-yaml \
  'KUBECONFIG lists a *.yaml that is a directory or a dangling symlink' \
  .config/zsh/.zshenv '$HOME/.kube/*.yaml(N-.)' '$HOME/.kube/*.yaml(N)'

expect_caught kubeconfig-lists-config-then-yaml 'KUBECONFIG leaves out a *.yaml symlink to a file' \
  .config/zsh/.zshenv '$HOME/.kube/*.yaml(N-.)' '$HOME/.kube/*.yaml(N.)'

expect_caught kubeconfig-skips-config-directory 'KUBECONFIG lists ~/.kube/config when it is a directory' \
  .config/zsh/.zshenv '$HOME/.kube/config(N-.)' '$HOME/.kube/config(N)'

expect_caught kubeconfig-drops-names-with-colon 'KUBECONFIG lists a name that holds a colon' \
  .config/zsh/.zshenv $'    kube_files=(${kube_files:#*:*})\n' ''

expect_caught kubeconfig-lists-config-then-yaml 'KUBECONFIG is set but not exported' \
  .config/zsh/.zshenv 'export KUBECONFIG=' 'KUBECONFIG='

expect_caught kubeconfig-unset-without-kube-dir 'KUBECONFIG is exported empty with no ~/.kube' \
  .config/zsh/.zshenv $'    if (( $#kube_files )); then\n      export KUBECONFIG=${(j.:.)kube_files}\n    fi' \
  '    export KUBECONFIG=${(j.:.)kube_files}'

expect_caught 'nonlogin-quiet-stderr login-quiet-stderr' \
  'the KUBECONFIG globs fail with no ~/.kube' \
  .config/zsh/.zshenv '$HOME/.kube/config(N-.)' '$HOME/.kube/config(-.)'

expect_caught kubeconfig-caller-value-kept 'KUBECONFIG replaces the value the caller set' \
  .config/zsh/.zshenv 'if [[ -z ${KUBECONFIG-} ]]; then' 'if true; then'

expect_caught kube-dir-env-unchanged-apart-from-kubeconfig \
  'the KUBECONFIG list is globbed after a cd, which changes PWD' \
  .config/zsh/.zshenv 'local kube_files=($HOME/.kube/config(N-.) $HOME/.kube/*.yaml(N-.))' \
  'cd $HOME/.kube; local kube_files=($PWD/config(N-.) $PWD/*.yaml(N-.))'

expect_caught kube-dir-output-unchanged 'the KUBECONFIG block prints the list' \
  .config/zsh/.zshenv '      export KUBECONFIG=${(j.:.)kube_files}' \
  $'      export KUBECONFIG=${(j.:.)kube_files}\n      print -r -- $KUBECONFIG'

# One directory at a time off the PATH list, which must fail the same checks in
# both a non-login and a login shell.
expect_caught 'path-nix-profile login-path-nix-profile login-path-nix-profile-before-usr-bin nonlogin-git-from-nix-profile login-git-from-nix-profile' \
  'the Nix user profile is left off PATH' \
  .config/zsh/.zshenv $'  $HOME/.nix-profile/bin\n' ''

expect_caught 'path-per-user login-path-per-user login-path-per-user-before-usr-bin' \
  'the per-user Nix profile is left off PATH' \
  .config/zsh/.zshenv $'  /etc/profiles/per-user/$USERNAME/bin\n' ''

expect_caught 'path-per-user login-path-per-user login-path-per-user-before-usr-bin' \
  'the per-user Nix profile uses $USER, which is empty without a login' \
  .config/zsh/.zshenv '/etc/profiles/per-user/$USERNAME/bin' \
  '/etc/profiles/per-user/$USER/bin'

expect_caught 'path-current-system login-path-current-system login-path-current-system-before-usr-bin' \
  'the system profile is left off PATH' \
  .config/zsh/.zshenv $'  /run/current-system/sw/bin\n' ''

expect_caught 'path-nix-default login-path-nix-default login-path-nix-default-before-usr-bin' \
  "Nix's default profile is left off PATH" \
  .config/zsh/.zshenv $'  /nix/var/nix/profiles/default/bin\n' ''

expect_caught 'path-local-bin login-path-local-bin login-path-local-bin-before-usr-bin' \
  '$HOME/.local/bin is left off PATH' \
  .config/zsh/.zshenv $'  $HOME/.local/bin\n' ''

expect_caught 'path-mise-shims login-path-mise-shims login-path-mise-shims-before-usr-bin' \
  "mise's shims are left off PATH" \
  .config/zsh/.zshenv $'  $XDG_DATA_HOME/mise/shims\n' ''

expect_caught caller-path-mise-shims "mise's shims ignore XDG_DATA_HOME" \
  .config/zsh/.zshenv '$XDG_DATA_HOME/mise/shims' '$HOME/.local/share/mise/shims'

expect_caught 'path-aqua-bin login-path-aqua-bin login-path-aqua-bin-before-usr-bin' \
  "aqua's bin directory is left off PATH" \
  .config/zsh/.zshenv $'  $XDG_DATA_HOME/aquaproj-aqua/bin\n' ''

expect_caught caller-path-aqua-bin "aqua's bin directory ignores XDG_DATA_HOME" \
  .config/zsh/.zshenv '$XDG_DATA_HOME/aquaproj-aqua/bin' \
  '$HOME/.local/share/aquaproj-aqua/bin'

expect_caught 'nonlogin-quiet-stdout login-quiet-stdout' \
  'a startup file prints to stdout' \
  .config/zsh/.zshenv 'export EDITOR=nvim' $'export EDITOR=nvim\necho loaded'

expect_caught 'nonlogin-quiet-stderr login-quiet-stderr caller-quiet-stderr' \
  'a startup file prints to stderr' \
  .config/zsh/.zshenv 'export EDITOR=nvim' $'export EDITOR=nvim\necho loaded >&2'

expect_caught 'static-env-sourced caller-static-env-from-home-config' \
  'the work profile is never sourced' \
  .config/zsh/.zshenv $'if [[ -r $HOME/.config/dots-work/env/static.env ]]; then\n  source $HOME/.config/dots-work/env/static.env\nfi\n' ''

expect_caught caller-static-env-from-home-config \
  'the work profile is read from XDG_CONFIG_HOME instead of ~/.config' \
  .config/zsh/.zshenv \
  $'if [[ -r $HOME/.config/dots-work/env/static.env ]]; then\n  source $HOME/.config/dots-work/env/static.env' \
  $'if [[ -r $XDG_CONFIG_HOME/dots-work/env/static.env ]]; then\n  source $XDG_CONFIG_HOME/dots-work/env/static.env'

expect_caught never-set-GITHUB_TOKEN 'every shell exports a GITHUB_TOKEN, so aqua ignores ghtkn' \
  .config/zsh/.zshenv 'export ATUIN_CONFIG_DIR=$XDG_CONFIG_HOME/atuin' \
  $'export ATUIN_CONFIG_DIR=$XDG_CONFIG_HOME/atuin\nexport GITHUB_TOKEN=placeholder'

static_env=env/static.env
expect_profile_caught work-aqua-ghtkn-enabled 'work-mac shells never let aqua use ghtkn' \
  "$static_env" $'export AQUA_GHTKN_ENABLED=true\n' ''

expect_profile_caught work-aqua-ghtkn-enabled 'AQUA_GHTKN_ENABLED is set but not exported, so aqua never sees it' \
  "$static_env" 'export AQUA_GHTKN_ENABLED=true' 'AQUA_GHTKN_ENABLED=true'

expect_profile_caught work-ghtkn-app-defined 'GHTKN_APP names an app the work ghtkn.yaml does not define' \
  "$static_env" 'export GHTKN_APP=example-org/read' 'export GHTKN_APP=example-org/reader'

expect_profile_caught never-set-AQUA_GITHUB_TOKEN 'the work profile exports AQUA_GITHUB_TOKEN, so aqua ignores ghtkn' \
  "$static_env" 'export AQUA_GHTKN_ENABLED=true' $'export AQUA_GHTKN_ENABLED=true\nexport AQUA_GITHUB_TOKEN=placeholder'

expect_profile_caught never-set-AQUA_KEYRING_ENABLED 'the work profile turns on aqua'"'"'s keyring, so aqua ignores ghtkn' \
  "$static_env" 'export AQUA_GHTKN_ENABLED=true' $'export AQUA_GHTKN_ENABLED=true\nexport AQUA_KEYRING_ENABLED=true'

expect_caught 'nonlogin-quiet-stderr login-quiet-stderr' \
  'the work profile is sourced even when it does not exist' \
  .config/zsh/.zshenv \
  $'if [[ -r $HOME/.config/dots-work/env/static.env ]]; then\n  source $HOME/.config/dots-work/env/static.env\nfi' \
  'source $HOME/.config/dots-work/env/static.env'

expect_caught home-tree-unchanged-by-noninteractive \
  'a non-interactive shell creates the completion cache directory' \
  .config/zsh/.zshenv 'export EDITOR=nvim' \
  $'export EDITOR=nvim\nmkdir -p $XDG_CACHE_HOME/zsh'

expect_caught interactive-savehist-zero 'zsh is allowed to save history' \
  .config/zsh/.zshrc 'SAVEHIST=0' 'SAVEHIST=1000'

expect_caught interactive-histfile-unset 'HISTFILE stays set' \
  .config/zsh/.zshrc 'unset HISTFILE' 'HISTFILE=$HOME/.zsh_history'

expect_caught 'no-history-file home-allowlist' 'an interactive shell writes a zsh history file' \
  .config/zsh/.zshrc 'unset HISTFILE' $'HISTFILE=$HOME/.zsh_history\nSAVEHIST=1000'

expect_caught interactive-histsize-keeps-a-session \
  'in-memory history holds one line, so up-arrow is useless' \
  .config/zsh/.zshrc 'HISTSIZE=100000' 'HISTSIZE=1'

# Ceiling: on a switched nix-darwin host, /etc/zshrc runs `bindkey -e` and sets
# HIST_IGNORE_DUPS, and /etc/zshenv puts ~/.nix-profile's site-functions on
# fpath, so there the keymap, HIST_IGNORE_DUPS and fpath mutants survive.
expect_caught interactive-keymap-emacs 'EDITOR=nvim leaves zsh in the vi keymap' \
  .config/zsh/.zshrc $'bindkey -e\n' ''

expect_caught interactive-option-interactivecomments 'INTERACTIVE_COMMENTS is left off' \
  .config/zsh/.zshrc 'INTERACTIVE_COMMENTS ' ''

expect_caught interactive-option-autocd 'AUTO_CD is left off' \
  .config/zsh/.zshrc ' AUTO_CD' ''

expect_caught interactive-option-autopushd 'AUTO_PUSHD is left off' \
  .config/zsh/.zshrc ' AUTO_PUSHD' ''

expect_caught interactive-option-pushdignoredups 'PUSHD_IGNORE_DUPS is left off' \
  .config/zsh/.zshrc ' PUSHD_IGNORE_DUPS' ''

expect_caught interactive-option-no-beep 'the shell still beeps' \
  .config/zsh/.zshrc ' NO_BEEP' ''

expect_caught interactive-option-histignoredups 'HIST_IGNORE_DUPS is left off' \
  .config/zsh/.zshrc ' HIST_IGNORE_DUPS' ''

expect_caught 'completion-dump-created caller-cache-holds-completion-dump' \
  'the completion cache directory is not created, so compinit writes no dump' \
  .config/zsh/.zshrc 'mkdir -p $dots_completion_dir' ''

expect_caught 'caller-cache-holds-completion-dump caller-cache-home-cache-untouched' \
  'the completion cache directory ignores XDG_CACHE_HOME' \
  .config/zsh/.zshrc 'mkdir -p $dots_completion_dir' 'mkdir -p $HOME/.cache/zsh/completions'

expect_caught home-tree-adds-only-cache 'the completion dump lands outside the cache directory' \
  .config/zsh/.zshrc 'compinit -i -d $XDG_CACHE_HOME/zsh/zcompdump' 'compinit -i'

expect_caught caller-cache-holds-completion-dump 'completion is never initialized' \
  .config/zsh/.zshrc 'compinit -i -d $XDG_CACHE_HOME/zsh/zcompdump' ''

expect_caught insecure-fpath-completion-initialized \
  'compinit asks about an insecure fpath directory, and with no terminal to answer it aborts' \
  .config/zsh/.zshrc 'compinit -i -d' 'compinit -d'

expect_caught 'completion-cache-in-xdg-cache home-allowlist' \
  'the completion cache lands in $HOME' \
  .config/zsh/.zshrc 'cache-path $XDG_CACHE_HOME/zsh/zcompcache' 'cache-path $HOME/.zcompcache'

expect_caught completion-cache-in-xdg-cache 'completion functions never use their cache' \
  .config/zsh/.zshrc "use-cache on" "use-cache off"

expect_caught interactive-profile-completion-registered \
  "the Nix profiles' completions are left off fpath" \
  .config/zsh/.zshrc $'fpath=(${^_dots_path:h}/share/zsh/site-functions(N/) $fpath)\n' ''

expect_caught generated-completion-on-fpath 'printed completion functions are left off fpath' \
  .config/zsh/.zshrc $'fpath=($fpath $dots_completion_dir)\n' ''

expect_caught generated-completion-sourced 'printed completion scripts are never sourced' \
  .config/zsh/.zshrc $'  source $dots_file\n' $'  :\n'

expect_caught generated-completion-empty-not-kept 'output without a compdef is kept' \
  .config/zsh/.zshrc ' &&
      [[ $(<$dots_file.new) == *compdef* ]]; then' '; then'

expect_caught generated-completion-kept 'every shell start prints the completions again' \
  .config/zsh/.zshrc 'if (( ! $#dots_fresh )) ||' 'if true ||'

expect_caught generated-completion-remade-when-old 'a week-old completion is kept' \
  .config/zsh/.zshrc '(N.m-7)' '(N.)'

expect_caught generated-completion-remade-when-command-newer 'a completion older than its command is kept' \
  .config/zsh/.zshrc ' || [[ ${commands[$dots_cmd]:A} -nt $dots_file ]]' ''

expect_caught interactive-skip-global-compinit "Ubuntu's global compinit is left on" \
  .config/zsh/.zshenv $'skip_global_compinit=1\n' ''

expect_caught 'interactive-promptsubst-off interactive-prompt-without-command-substitution' \
  'the prompt runs a command on every redraw' \
  .config/zsh/.zshrc "PROMPT='%~ %# '" \
  $'setopt prompt_subst\nPROMPT=\'$(git branch --show-current 2>/dev/null) %~ %# \''

expect_caught interactive-no-aliases-added 'an alias shadows a command' \
  .config/zsh/.zshrc "PROMPT='%~ %# '" $'PROMPT=\'%~ %# \'\nalias rm="rm -i"'

expect_caught interactive-abbreviation-dsw 'dsw is not an abbreviation' \
  .config/abx/config.toml $'[[abbr]]\nkey = "dsw"\nexpand = "dots-switch"\n\n' ''

expect_caught interactive-dots-switch-darwin "dots-switch drops the caller's arguments on a Mac" \
  .config/zsh/.zshrc 'switch --flake "$checkout#$host" "$@"' 'switch --flake "$checkout#$host"'

expect_caught 'interactive-dots-switch-darwin interactive-dots-switch-wsl' 'dots-switch builds a checkout the bootstrap never cloned' \
  .config/zsh/.zshrc 'local checkout=$HOME/repos/github.com/paveg/dotfiles' 'local checkout=$HOME/dotfiles'

expect_caught interactive-dots-switch-wsl "dots-switch takes wsl's user from the shell instead of the wsl host file" \
  .config/zsh/.zshrc '"$checkout#$user@wsl"' '"$checkout#$USERNAME@wsl"'

expect_caught interactive-dots-switch-wsl 'dots-switch reads the host from ~/.config whatever XDG_CONFIG_HOME says' \
  .config/zsh/.zshrc 'host_file=$XDG_CONFIG_HOME/dotfiles/host' 'host_file=$HOME/.config/dotfiles/host'

expect_caught interactive-dots-switch-no-host 'dots-switch succeeds with no host recorded' \
  .config/zsh/.zshrc $'records"\n    return 2 ;;' $'records"\n    return 0 ;;'

expect_caught 'interactive-no-terminal-plain-prompt interactive-no-terminal-no-instant-prompt' \
  'powerlevel10k draws the prompt with no terminal to see it' \
  .config/zsh/.zshrc $'if [[ -n $TTY ]]; then\n  dots_p10k_theme=' $'if true; then\n  dots_p10k_theme='

expect_caught 'interactive-prompt-p10k interactive-p10k-config-sourced interactive-p10k-instant-prompt-first' \
  'the theme is looked for where no profile puts it' \
  .config/zsh/.zshrc '/share/zsh-powerlevel10k/powerlevel10k.zsh-theme(N)' '/share/powerlevel10k/powerlevel10k.zsh-theme(N)'

expect_caught interactive-prompt-p10k 'the theme is never sourced' \
  .config/zsh/.zshrc $'  source $dots_p10k_theme[1]\n' ''

expect_caught interactive-p10k-config-sourced "the repository's .p10k.zsh is never sourced" \
  .config/zsh/.zshrc $'  source $ZDOTDIR/.p10k.zsh\n' ''

expect_caught interactive-p10k-instant-prompt-first 'the instant prompt is never read' \
  .config/zsh/.zshrc $'  source $XDG_CACHE_HOME/p10k-instant-prompt-${(%):-%n}.zsh\n' ''

expect_caught interactive-ctrl-g-dots-widget 'Ctrl+g is left unbound' \
  .config/zsh/.zshrc $'  bindkey \'^g\' dots-ghq-cd\n' ''

expect_caught interactive-ctrl-g-dots-widget 'the ghq widget is bound to another key' \
  .config/zsh/.zshrc "bindkey '^g' dots-ghq-cd" "bindkey '^t' dots-ghq-cd"

expect_caught 'interactive-ctrl-t-fzf-file-widget interactive-alt-c-fzf-cd-widget' \
  "fzf's key bindings are never loaded" \
  .config/zsh/.zshrc $'  if [[ -n $TTY ]]; then\n    eval "$(fzf --zsh)"\n  fi\n' ''

expect_caught no-terminal-stderr-empty \
  "fzf's key bindings load without a terminal, and its option restore fails on zle" \
  .config/zsh/.zshrc $'  if [[ -n $TTY ]]; then\n    eval "$(fzf --zsh)"\n  fi\n' \
  $'  eval "$(fzf --zsh)"\n'

expect_caught no-terminal-stderr-empty \
  "fzf's key bindings wait for the zle option, which reads on while .zshrc runs" \
  .config/zsh/.zshrc '  if [[ -n $TTY ]]; then' '  if [[ -o zle ]]; then'

expect_caught interactive-ctrl-r-atuin-widget "fzf's key bindings load after atuin's and take Ctrl+r" \
  .config/zsh/.zshrc '  eval "$(atuin init zsh --disable-up-arrow)"' \
  $'  eval "$(atuin init zsh --disable-up-arrow)"\n  eval "$(fzf --zsh)"'

expect_caught interactive-ctrl-r-atuin-widget 'atuin is never initialized' \
  .config/zsh/.zshrc $'if (( $+commands[atuin] )); then\n  eval "$(atuin init zsh --disable-up-arrow)"\nfi\n' ''

expect_caught interactive-ctrl-r-atuin-widget "atuin is told to leave Ctrl+r alone" \
  .config/zsh/.zshrc 'atuin init zsh --disable-up-arrow' \
  'atuin init zsh --disable-ctrl-r'

expect_caught 'interactive-abbreviation-expands interactive-space-expands-abbreviations interactive-enter-expands-abbreviations' \
  'abx is never loaded' \
  .config/zsh/.zshrc '  source $XDG_DATA_HOME/abx/abx.plugin.zsh' '  :'

expect_caught interactive-abbreviation-expands 'gst is left out of the abbreviations' \
  .config/abx/config.toml $'[[abbr]]\nkey = "gst"\nexpand = "git status"\n\n' ''

expect_caught interactive-abbreviation-ll 'll is left out of the abbreviations' \
  .config/abx/config.toml $'[[abbr]]\nkey = "ll"\nexpand = "eza -l --git"\n\n' ''

expect_caught interactive-abbreviation-la 'la lists without hidden files' \
  .config/abx/config.toml 'expand = "eza -la --git"' 'expand = "eza -l --git"'

expect_caught interactive-abbreviation-lt 'lt is left out of the abbreviations' \
  .config/abx/config.toml $'[[abbr]]\nkey = "lt"\nexpand = "eza --tree --level=2"\n\n' ''

expect_caught interactive-abbreviation-b 'b is left out of the abbreviations' \
  .config/abx/config.toml $'[[abbr]]\nkey = "b"\nexpand = "bat"\n\n' ''

expect_caught interactive-space-expands-abbreviations 'Space is bound after abx and inserts a space without expanding' \
  .config/zsh/.zshrc $'  source $XDG_DATA_HOME/abx/abx.plugin.zsh\n' \
  $'  source $XDG_DATA_HOME/abx/abx.plugin.zsh\n  bindkey \' \' self-insert\n'

expect_caught 'interactive-enter-expands-abbreviations interactive-enter-clears-suggestion' \
  'Enter is bound after abx to a widget that neither expands nor clears the suggestion' \
  .config/zsh/.zshrc $'  source $XDG_DATA_HOME/abx/abx.plugin.zsh\n' \
  $'  source $XDG_DATA_HOME/abx/abx.plugin.zsh\n  bindkey \'^m\' .accept-line\n'

expect_caught interactive-enter-clears-suggestion \
  "Enter runs a widget of its own, which zsh-autosuggestions does not clear the suggestion for" \
  .config/zsh/.zshrc $'  source $XDG_DATA_HOME/abx/abx.plugin.zsh\n' \
  $'  source $XDG_DATA_HOME/abx/abx.plugin.zsh\n  zle -N dots-accept accept-line\n  bindkey \'^m\' dots-accept\n'

expect_caught interactive-abbreviations-shadow-nothing 'an abbreviation shadows a command' \
  .config/abx/config.toml $'key = "v"\n' $'key = "vi"\n'

expect_caught interactive-abbreviations-shadow-nothing 'an abbreviation shadows a command from the Nix profile' \
  .config/abx/config.toml $'key = "v"\n' $'key = "rg"\n'

expect_caught interactive-abbreviations-shadow-nothing 'an abbreviation shadows a reserved word' \
  .config/abx/config.toml $'key = "v"\n' $'key = "foreach"\n'

expect_caught piped-stdout-as-bare 'the mouse reporting reset writes escape bytes into a pipe' \
  .config/zsh/.zshrc '[[ -t 1 ]]' 'true'

expect_caught interactive-zshrc-local-from-zdotdir \
  'the local zsh override is never sourced' \
  .config/zsh/.zshrc $'if [[ -r $ZDOTDIR/.zshrc.local ]]; then\n  source $ZDOTDIR/.zshrc.local\nfi\n' ''

expect_caught interactive-zshrc-local-from-zdotdir \
  'the local zsh override is read from $HOME instead of $ZDOTDIR' \
  .config/zsh/.zshrc \
  $'if [[ -r $ZDOTDIR/.zshrc.local ]]; then\n  source $ZDOTDIR/.zshrc.local' \
  $'if [[ -r $HOME/.zshrc.local ]]; then\n  source $HOME/.zshrc.local'

expect_caught 'interactive-shell-log-quiet caller-cache-interactive-shell-log-quiet insecure-fpath-interactive-shell-log-quiet' \
  'the local zsh override is sourced even when it does not exist' \
  .config/zsh/.zshrc \
  $'if [[ -r $ZDOTDIR/.zshrc.local ]]; then\n  source $ZDOTDIR/.zshrc.local\nfi' \
  'source $ZDOTDIR/.zshrc.local'

expect_caught 'interactive-rc-nix-profile-before-homebrew interactive-rc-per-user-before-homebrew interactive-rc-current-system-before-homebrew interactive-rc-nix-default-before-homebrew interactive-rc-local-bin-before-homebrew interactive-rc-mise-shims-before-homebrew interactive-rc-aqua-bin-before-homebrew' \
  '.zshrc leaves /opt/homebrew/bin, which /etc/zshrc put first, ahead of the Nix directories' \
  .config/zsh/.zshrc $'path=($_dots_path $path)\n' ''
# The profile that holds git on a Mac is the per-user one, not ~/.nix-profile.
expect_caught 'interactive-rc-per-user-before-homebrew interactive-rc-current-system-before-homebrew interactive-rc-nix-default-before-homebrew interactive-rc-local-bin-before-homebrew interactive-rc-mise-shims-before-homebrew interactive-rc-aqua-bin-before-homebrew' \
  '.zshrc re-fronts the first directory only' \
  .config/zsh/.zshrc $'path=($_dots_path $path)\n' $'path=($HOME/.nix-profile/bin $path)\n'

if ! etc_reorders_login_path; then
  # macOS reorders login PATH with path_helper, so a probe that says otherwise is
  # broken rather than reporting a machine where .zprofile's fix is untestable.
  [[ $(uname) != Darwin ]] ||
    mutate_fail "FAIL: the reorder probe found no /etc file that reorders login PATH on macOS"
  mutate_host_lacks="no /etc file reorders login PATH here, so .zprofile's fix cannot be mutation-tested on this machine"
fi
mutate_on macos expect_caught 'login-path-nix-profile-before-usr-bin login-path-per-user-before-usr-bin login-path-current-system-before-usr-bin login-path-nix-default-before-usr-bin login-path-local-bin-before-usr-bin login-path-mise-shims-before-usr-bin login-path-aqua-bin-before-usr-bin login-git-from-nix-profile' \
  '.zprofile does not re-front the Nix directories' \
  .config/zsh/.zprofile 'path=($_dots_path $path)' ''
mutate_on macos expect_caught 'login-path-per-user-before-usr-bin login-path-current-system-before-usr-bin login-path-nix-default-before-usr-bin login-path-local-bin-before-usr-bin login-path-mise-shims-before-usr-bin login-path-aqua-bin-before-usr-bin' \
  '.zprofile re-fronts the first directory only' \
  .config/zsh/.zprofile 'path=($_dots_path $path)' 'path=($HOME/.nix-profile/bin $path)'
mutate_host_lacks=

herdr_start=$'if [[ -o interactive && -z ${HERDR_ENV-}${HERDR_PANE_ID-}${TMUX-}${SSH_CONNECTION-}${SSH_TTY-}${CI-} ]] &&\n  [[ ${TERM_PROGRAM-} == ghostty || -n ${WT_SESSION-} ]] && command -v herdr &>/dev/null; then\n  exec herdr\nfi\n'
expect_caught 'herdr-autostart-ghostty herdr-autostart-windows-terminal' 'herdr is never started' \
  .config/zsh/.zshrc "$herdr_start" ''
expect_caught 'herdr-no-autostart-not-interactive' 'herdr starts in a shell that is not interactive' \
  .config/zsh/.zshrc '[[ -o interactive && -z' '[[ -z'
expect_caught 'herdr-no-autostart-HERDR_ENV' 'herdr starts inside herdr, by HERDR_ENV' \
  .config/zsh/.zshrc '${HERDR_ENV-}' ''
expect_caught 'herdr-no-autostart-HERDR_PANE_ID' 'herdr starts inside herdr, by HERDR_PANE_ID' \
  .config/zsh/.zshrc '${HERDR_PANE_ID-}' ''
expect_caught 'herdr-no-autostart-TMUX' 'herdr starts inside tmux' \
  .config/zsh/.zshrc '${HERDR_PANE_ID-}${TMUX-}' '${HERDR_PANE_ID-}'
expect_caught 'herdr-no-autostart-SSH_CONNECTION' 'herdr starts over SSH, by SSH_CONNECTION' \
  .config/zsh/.zshrc '${SSH_CONNECTION-}' ''
expect_caught 'herdr-no-autostart-SSH_TTY' 'herdr starts over SSH, by SSH_TTY' \
  .config/zsh/.zshrc '${SSH_TTY-}' ''
expect_caught 'herdr-no-autostart-CI' 'herdr starts in CI' \
  .config/zsh/.zshrc '${CI-}' ''
expect_caught 'herdr-autostart-ghostty' 'herdr is not started in Ghostty' \
  .config/zsh/.zshrc '${TERM_PROGRAM-} == ghostty || ' ''
expect_caught 'herdr-autostart-windows-terminal' 'herdr is not started in Windows Terminal' \
  .config/zsh/.zshrc ' || -n ${WT_SESSION-}' ''
expect_caught 'herdr-no-autostart-other-terminal' 'herdr starts in any terminal that names itself' \
  .config/zsh/.zshrc '${TERM_PROGRAM-} == ghostty' '-n ${TERM_PROGRAM-}'
expect_caught 'herdr-no-autostart-other-terminal herdr-no-autostart-no-terminal-name' 'herdr starts in every terminal' \
  .config/zsh/.zshrc $' &&\n  [[ ${TERM_PROGRAM-} == ghostty || -n ${WT_SESSION-} ]]' ''
herdr_probe_home=$mutate_dir/herdr-probe
mkdir -p "$herdr_probe_home"
cp -R "$repo_dir/home/." "$herdr_probe_home/"
if [[ -n $(cd "$mutate_dir" && env -i HOME="$herdr_probe_home" TERM=dumb PATH="$base_path" "$zsh_bin" -ic 'command -v herdr' </dev/null 2>/dev/null) ]]; then
  mutate_host_lacks='a herdr is reachable without a stub, so the missing-herdr check is skipped'
fi
expect_caught 'herdr-no-autostart-missing' 'herdr is started when it is not installed' \
  .config/zsh/.zshrc ' && command -v herdr &>/dev/null' ''
mutate_host_lacks=

expect_caught 'url-open-no-pane' 'herdr-url-open runs with no pane to read' \
  .local/bin/herdr-url-open '  exit 1' '  exit 0'
expect_caught 'url-open-prefers-active-pane' 'herdr-url-open reads the wrong pane' \
  .local/bin/herdr-url-open 'pane_id="${HERDR_ACTIVE_PANE_ID:-${HERDR_PANE_ID:-}}"' 'pane_id="${HERDR_PANE_ID:-${HERDR_ACTIVE_PANE_ID:-}}"'
expect_caught 'url-open-reads-pane-scrollback' 'herdr-url-open reads a short scrollback' \
  .local/bin/herdr-url-open '--lines 5000' '--lines 50'
expect_caught 'url-open-reads-pane-scrollback' 'herdr-url-open reads the scrollback with its wrapped lines' \
  .local/bin/herdr-url-open '--source recent-unwrapped' '--source recent'
expect_caught 'url-open-offers-each-url-once' 'herdr-url-open offers a URL once per appearance' \
  .local/bin/herdr-url-open 'sort -u' 'sort'
expect_caught 'url-open-offers-each-url-once' 'herdr-url-open offers URLs that end in a quote or a parenthesis' \
  .local/bin/herdr-url-open '[^[:space:]"<>()]+' '[^[:space:]]+'
expect_caught 'url-open-opens-the-chosen-url' 'herdr-url-open opens nothing' \
  .local/bin/herdr-url-open ' | xargs -r open' ''
expect_caught 'url-open-without-urls' 'herdr-url-open says nothing when the scrollback has no URL' \
  .local/bin/herdr-url-open 'print "No URLs in pane scrollback."' 'print ""'
expect_caught 'url-open-without-urls' 'herdr-url-open fails when the scrollback has no URL' \
  .local/bin/herdr-url-open $'  sleep 1\n  exit 0' $'  sleep 1\n  exit 1'

mutate_finish
