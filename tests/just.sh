#!/usr/bin/env bash
# Run the justfile's recipes in throwaway homes under `env -i`, with a stub for
# every command they call first on PATH, so no real switch, sudo or Nix runs.
# Each case gets a checkout of its own holding the justfile under test and a
# logging stub for each test script `just check` runs; the recorded host comes
# from a file the case writes, as scripts/bootstrap.sh step 3 writes it.
# Checks:
# - `just switch` runs the Mac switch through sudo for each Mac host, and the
#   home-manager switch for wsl with the user it read from hosts/wsl.nix;
# - it reads the host below XDG_CONFIG_HOME when that is set, and fails naming
#   the file when the file is missing, empty, or holds an unknown host, having
#   run nothing;
# - `just update` updates the flake inputs, `just check` runs the checks that
#   need no switch, and the justfile defines those three recipes and no more.
# Usage: tests/just.sh [justfile-dir]
#        (default: this checkout; needs just on PATH)
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
config_dir=$(cd "${1:-$repo_dir}" && pwd)
bare_path=/usr/bin:/bin:/usr/sbin:/sbin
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

if ! just_bin=$(command -v just); then
  echo "ERROR: just is not on PATH" >&2
  exit 2
fi

# A stub that appends "<name> <args>" to the case's log, then runs the body on
# stdin. The log path is written into it, so it needs nothing from the
# environment `env -i` clears.
stub() { # <name> <body
  {
    echo '#!/bin/sh'
    echo "echo \"$1 \$*\" >>'$log'"
    cat
  } >"$stubs/$1"
  chmod +x "$stubs/$1"
}

# A fresh case: a throwaway HOME, a checkout holding the justfile under test
# and a logging stub for each script `just check` runs, and a stub for every
# command a recipe calls. The nix stub answers the wsl user with a name of its
# own, so a hard-coded user would show.
new_case() { # <name>
  local script
  case_dir=$work_dir/$1
  home=$case_dir/home stubs=$case_dir/stubs log=$case_dir/log checkout=$case_dir/checkout
  run_env=''
  mkdir -p "$home" "$stubs" "$checkout/tests"
  : >"$log"
  cp "$config_dir/justfile" "$checkout/"
  for script in tests/gitleaks.sh tests/deny-paths.sh; do
    printf '#!/bin/sh\necho "%s $*" >>'\''%s'\''\n' "$script" "$log" >"$checkout/$script"
    chmod +x "$checkout/$script"
  done
  stub sudo <<<'exec "$@"'
  stub nix <<'SH'
case $1 in
eval) echo stubuser ;;
esac
SH
  stub darwin-rebuild </dev/null
  stub home-manager </dev/null
}

record_host() { # <host> [<config-home>]
  local dir=${2:-$home/.config}/dotfiles
  mkdir -p "$dir"
  printf '%s\n' "$1" >"$dir/host"
}

# Run `just <arg>...` in the case's checkout, with the stubs first on PATH and
# nothing else in the environment. Sets status and out.
run() { # <arg>...
  : >"$log"
  status=0
  # shellcheck disable=SC2086 # run_env holds one assignment per word
  out=$(cd "$checkout" && env -i HOME="$home" PATH="$stubs:$bare_path" $run_env \
    "$just_bin" "$@" 2>&1) || status=$?
}

logged() { tr '\n' ';' <"$log"; }

# Exit 2 with nothing run and every <word> in the message.
expect_refused() { # <name> <word>...
  local name=$1 got missing='' word
  shift
  for word; do
    [[ $out == *"$word"* ]] || missing="$missing '$word'"
  done
  got="exit $status, ran '$(logged)'"
  [[ -z $missing ]] || got="$got, the message lacks$missing"
  is "$name" "exit 2, ran ''" "$got"
}

for host in personal-mac work-mac; do
  new_case "$host"
  record_host "$host"
  run switch
  is "$host-switches-with-sudo" \
    "0 sudo darwin-rebuild switch --flake .#$host;darwin-rebuild switch --flake .#$host;" \
    "$status $(logged)"
done

new_case wsl
record_host wsl
run switch
is wsl-switches-with-home-manager \
  '0 nix eval --raw --file hosts/wsl.nix user;nix run --inputs-from . home-manager -- switch --flake .#stubuser@wsl;' \
  "$status $(logged)"

new_case no-host-file
run switch
expect_refused a-missing-host-file-is-refused "$home/.config/dotfiles/host" scripts/bootstrap.sh

new_case empty-host-file
mkdir -p "$home/.config/dotfiles"
: >"$home/.config/dotfiles/host"
run switch
expect_refused an-empty-host-file-is-refused "$home/.config/dotfiles/host" scripts/bootstrap.sh

new_case unknown-host
record_host laptop
run switch
expect_refused an-unknown-host-is-refused "$home/.config/dotfiles/host" laptop personal-mac work-mac wsl

# With XDG_CONFIG_HOME set, the host comes from below it alone.
new_case xdg-config-home
record_host personal-mac "$home/xdg"
record_host wsl
run_env="XDG_CONFIG_HOME=$home/xdg"
run switch
is xdg-config-home-holds-the-host \
  '0 sudo darwin-rebuild switch --flake .#personal-mac;darwin-rebuild switch --flake .#personal-mac;' \
  "$status $(logged)"
new_case xdg-config-home-empty
record_host personal-mac
run_env="XDG_CONFIG_HOME=$home/xdg"
run switch
expect_refused a-host-outside-xdg-config-home-is-ignored "$home/xdg/dotfiles/host"

new_case update
run update
is update-updates-the-flake-inputs '0 nix flake update;' "$status $(logged)"

new_case check
run check
is check-runs-the-checks-that-need-no-switch \
  '0 nix flake check;tests/gitleaks.sh ;tests/deny-paths.sh ;' "$status $(logged)"

new_case summary
run --summary
is the-recipes-are-switch-update-check '0 check switch update' "$status ${out}"

echo "summary: $checks checks, $failures failed"
((failures == 0))
