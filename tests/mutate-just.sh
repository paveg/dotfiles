#!/usr/bin/env bash
# Break one line of the justfile at a time; tests/just.sh must fail the checks
# named for it. A surviving mutant means those checks prove nothing. Every
# check has a mutant here.
# Usage: tests/mutate-just.sh   (needs just on PATH)
# SC2016: each mutation target is literal justfile text, not an expansion.
# shellcheck disable=SC2016
set -euo pipefail
repo_dir=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

# A copy of the justfile, broken by each <old> <new> pair in turn.
run_mutant() { # <dir> <check>... <old> <new> [<old> <new>]...
  local dir=$1 checks=$2 out
  shift 2
  cp "$repo_dir/justfile" "$dir/"
  while (($# >= 2)); do
    mutate_apply "$dir/justfile" "$1" "$2" || return
    shift 2
  done
  out=$("$repo_dir/tests/just.sh" "$dir" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

# A copy, changed when a change is given; succeeds when every check passes.
run_passing() { # <dir> [<old> <new>]
  cp "$repo_dir/justfile" "$1/"
  if (($# == 3)); then mutate_apply "$1/justfile" "$2" "$3" || return; fi
  "$repo_dir/tests/just.sh" "$1" >/dev/null 2>&1
}

expect_caught() { # <check>... <description> <old> <new> [<old> <new>]...
  mutant "$2" run_mutant "$1" "${@:3}"
}

mutate_inputs justfile hosts/wsl.nix scripts/bootstrap.sh tests/gitleaks.sh tests/deny-paths.sh \
  tests/just.sh tests/mutate-just.sh tests/lib/
mutate_baseline 'the justfile as committed' "$repo_dir/tests/just.sh"
# A copy layout the test cannot run in would count every mutant as caught.
clean_mutant 'an unmutated copy passes its tests' run_passing

macs='personal-mac-switches-with-sudo work-mac-switches-with-sudo'
refusals='a-missing-host-file-is-refused an-empty-host-file-is-refused an-unknown-host-is-refused-laptop'

# The recipe that must stay first, so that `just` with no recipe never switches.
check_recipe='# The checks that need neither a switch nor a Nix build (design: CI runs the rest).
# First recipe, because `just` with no recipe runs that one: a bare `just` must
# not switch this host.
check:
    nix flake check
    tests/gitleaks.sh
    tests/deny-paths.sh
'

expect_caught "$macs" 'the Mac switch runs without sudo' \
  'sudo darwin-rebuild switch' 'darwin-rebuild switch'
expect_caught work-mac-switches-with-sudo 'the Mac switch names one host' \
  'sudo darwin-rebuild switch --flake ".#$host"' 'sudo darwin-rebuild switch --flake ".#personal-mac"'
expect_caught wsl-switches-with-home-manager 'wsl takes the Mac switch' \
  '        user=$(nix eval --raw --file hosts/wsl.nix user)
        nix run home-manager -- switch --flake ".#$user@wsl"' \
  '        sudo darwin-rebuild switch --flake ".#$host"'
expect_caught wsl-switches-with-home-manager 'the wsl user is written in' \
  'nix run home-manager -- switch --flake ".#$user@wsl"' 'nix run home-manager -- switch --flake ".#ryota@wsl"'
expect_caught 'xdg-config-home-holds-the-host a-host-outside-xdg-config-home-is-ignored' \
  'the host file ignores XDG_CONFIG_HOME' \
  'host_file=${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/host' 'host_file=$HOME/.config/dotfiles/host'
expect_caught 'a-missing-host-file-is-refused an-empty-host-file-is-refused' \
  'no recorded host falls back to a host' \
  'host=$(cat "$host_file" 2>/dev/null) || host=' \
  'host=$(cat "$host_file" 2>/dev/null) || host=
    host=${host:-personal-mac}'
expect_caught an-unknown-host-is-refused 'an unknown host takes the Mac switch' \
  '    *)
        echo "just: $host_file records '"'"'$host'"'"'; it must hold personal-mac, work-mac or wsl" >&2
        exit 2
        ;;' '    *) sudo darwin-rebuild switch --flake ".#$host" ;;'
expect_caught "$refusals" 'a refusal exits 0' \
  '        echo "just: $host_file records no host; run scripts/bootstrap.sh <host> first" >&2
        exit 2' '        echo "just: $host_file records no host; run scripts/bootstrap.sh <host> first" >&2
        exit 0' \
  '        echo "just: $host_file records '"'"'$host'"'"'; it must hold personal-mac, work-mac or wsl" >&2
        exit 2' '        echo "just: $host_file records '"'"'$host'"'"'; it must hold personal-mac, work-mac or wsl" >&2
        exit 0'
expect_caught 'a-missing-host-file-is-refused an-empty-host-file-is-refused' \
  'the refusal names neither the file nor the bootstrap' \
  'echo "just: $host_file records no host; run scripts/bootstrap.sh <host> first" >&2' \
  'echo "just: no host" >&2'
expect_caught update-updates-the-flake-inputs 'update only reads the inputs' \
  'nix flake update' 'nix flake metadata'
expect_caught check-runs-the-checks-that-need-no-switch 'check skips the deny-path check' \
  '    tests/deny-paths.sh
' ''
expect_caught the-recipes-are-switch-update-check 'the justfile gains a fourth recipe' \
  'update:' 'fmt:
    nix fmt

update:'
clean_mutant 'a recipe comment is reworded' run_passing \
  '# Move every flake input to its newest commit; the next switch builds it.' '# Update the inputs.'
mutate_finish
