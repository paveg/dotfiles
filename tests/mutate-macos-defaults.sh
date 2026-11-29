#!/usr/bin/env bash
# Break one condition of nix/macos-defaults.nix at a time and require the checks
# in tests/macos-defaults.sh that cover it to fail. A surviving mutant means
# those checks prove nothing. These checks have no mutant of their own:
#   - host-user, activate-text, activate-parsed and wsl-activation guard this
#     harness rather than the file under test;
#   - build-system and built-activate-writes run only under DOTFILES_BUILD=1,
#     which no mutant sets, because each one would then build a system;
#   - the value-* and runner-* rows are mutated through one representative
#     apiece, since every value comes from the one table in the module and every
#     wrapper from the one place that writes it: value-key-repeat for an int,
#     value-trackpad-scaling for the float, value-finder-pathbar for a bool and
#     for a dropped setting, and runner-raycast-hotkey for the wrapper;
#   - the other runner-* rows are nix-darwin's own wrapper, which nothing in
#     this repository can drop, so they answer a nix-darwin upgrade instead.
# The extra-setting case of write-pairs is mutated through one representative, an
# added `finder.FXPreferredViewStyle`, since every typed setting comes from the
# one table in the module.
# Every mutant evaluates the flake and nothing else; the mutant of the wsl check
# needs the wsl host and the rest need a Mac.
# Usage: tests/mutate-macos-defaults.sh
# Env: DOTFILES_HOST is passed through to tests/macos-defaults.sh.
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
default_host=wsl
[[ $(uname -s) == Darwin ]] && default_host=personal-mac
host=${DOTFILES_HOST:-$default_host}

# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

copied=(flake.nix flake.lock hosts nix home)
run_mutant() { # <dir> <check>... <file> <old> <new>
  local dir=$1 checks=$2 file=$3 old=$4 new=$5 entry out
  for entry in "${copied[@]}"; do
    cp -R "$repo_dir/$entry" "$dir/$entry"
  done
  mutate_apply "$dir/$file" "$old" "$new" || return
  out=$("$repo_dir/tests/macos-defaults.sh" "$dir" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

expect_caught() { # <check>... <description> <file> <old> <new>
  mutant "$2" run_mutant "$1" "$3" "$4" "$5"
}

# The file under test is a macOS module, so every mutant runs on macOS too.
mutate_runs_on='linux macos'

mutate_inputs "${copied[@]}" tests/macos-defaults.sh tests/mutate-macos-defaults.sh tests/lib/
mutate_baseline 'the files as committed' "$repo_dir/tests/macos-defaults.sh"

if [[ $host == wsl ]]; then
  # The wsl checks guard against a macOS default reaching the one host with no
  # preference domains to write it into. The mutants below break settings that
  # host never reads, so none of them would fail a check here.
  expect_caught 'wsl-no-defaults-write' 'the wsl home configuration writes a macOS default' \
    nix/home.nix '  home.stateVersion = "26.11";' \
    $'  home.stateVersion = "26.11";\n  home.activation.probe = lib.hm.dag.entryAfter [ "writeBoundary" ] "run defaults write -g KeyRepeat 2";'
  mutate_finish
  exit 0
fi

# The literal asUser line, which carries both kinds of quote.
as_user=$'  asUser = command: \'\'launchctl asuser "$(id -u -- ${user})" sudo --user=${user} -- ${command}\'\';'

expect_caught 'value-key-repeat' 'the key repeat rate is another value' \
  nix/macos-defaults.nix 'KeyRepeat = 2;' 'KeyRepeat = 3;'

expect_caught 'value-trackpad-scaling' 'the trackpad tracking speed is another value' \
  nix/macos-defaults.nix '"com.apple.trackpad.scaling" = 3.0;' '"com.apple.trackpad.scaling" = 1.0;'

expect_caught 'value-finder-pathbar runner-finder-pathbar' 'the Finder path bar is never set' \
  nix/macos-defaults.nix $'    finder.ShowPathbar = true;\n' ''

expect_caught 'runner-raycast-hotkey' 'the Raycast hotkey is written to the system domain, not the owner'"'"'s' \
  nix/macos-defaults.nix \
  'CustomUserPreferences."com.raycast.macos".raycastGlobalHotkey = "Command-49";' \
  'CustomSystemPreferences."com.raycast.macos".raycastGlobalHotkey = "Command-49";'

expect_caught 'write-pairs' 'the switch also sets the Finder view style, which the settings table never listed' \
  nix/macos-defaults.nix '    finder.ShowPathbar = true;' \
  $'    finder.ShowPathbar = true;\n    finder.FXPreferredViewStyle = "Nlsv";'

expect_caught 'hotkey-64 hotkey-count' 'the ⌘Space hotkey stays enabled, so Spotlight keeps it' \
  nix/macos-defaults.nix 'freedHotkeys = [ 60 61 64 65 ];' 'freedHotkeys = [ 60 61 65 ];'

expect_caught 'hotkey-60 hotkey-61 hotkey-64 hotkey-65' 'the four hotkeys are written enabled' \
  nix/macos-defaults.nix '<false/>' '<true/>'

expect_caught 'hotkeys-after-user-defaults' \
  'the hotkeys are written before nix-darwin'"'"'s own defaults, so the flush misses them' \
  nix/macos-defaults.nix 'system.activationScripts.postActivation.text' \
  'system.activationScripts.extraActivation.text'

expect_caught 'flush-after-hotkeys flush-runner' 'the hotkey cache is never flushed, so the four need a logout' \
  nix/macos-defaults.nix $'    ${asUser "${activateSettings} -u"} || true\n' ''

expect_caught 'flush-ignores-failure' 'a failing flush fails the switch, though the settings themselves landed' \
  nix/macos-defaults.nix '${asUser "${activateSettings} -u"} || true' \
  '${asUser "${activateSettings} -u"}'

# The data-loss case: the same four entries, written as the whole value of
# AppleSymbolicHotKeys, which drops every other hotkey the owner set. Every
# per-id check still passes, so one check has to refuse that shape.
expect_caught 'hotkey-not-whole-dict' 'a CustomUserPreferences write replaces the whole hotkey dict' \
  nix/macos-defaults.nix \
  'CustomUserPreferences."com.raycast.macos".raycastGlobalHotkey = "Command-49";' \
  $'CustomUserPreferences."com.raycast.macos".raycastGlobalHotkey = "Command-49";\n    CustomUserPreferences."com.apple.symbolichotkeys".AppleSymbolicHotKeys = lib.genAttrs (map toString freedHotkeys) (_: { enabled = false; });'

expect_caught 'write-pairs hotkey-lines' 'the switch also writes another key of the hotkey domain' \
  nix/macos-defaults.nix \
  'CustomUserPreferences."com.raycast.macos".raycastGlobalHotkey = "Command-49";' \
  $'CustomUserPreferences."com.raycast.macos".raycastGlobalHotkey = "Command-49";\n    CustomUserPreferences."com.apple.symbolichotkeys".OtherKey = 1;'

# The line that writes the four freed hotkeys, which the three mutants below
# leave in place and add a fifth write of the same domain beside. Each shape is
# its own escape route: the per-id checks read a `-dict-add <id> '<entry>'` out
# of a line and see nothing else the activation does to the domain.
hotkeys=$'    ${lib.concatMapStringsSep "\\n" disableHotkey freedHotkeys}'

expect_caught 'hotkey-lines write-pairs' \
  'a fifth write sets id 60 with -dict, which replaces the whole hotkey dict' \
  nix/macos-defaults.nix "$hotkeys" \
  "$hotkeys"$'\n    ${asUser "defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict 60 \'<dict><key>enabled</key><false/></dict>\'"}'

expect_caught 'hotkey-lines write-pairs' 'a fifth write sets the whole hotkey dict to an empty one' \
  nix/macos-defaults.nix "$hotkeys" \
  "$hotkeys"$'\n    ${asUser "defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys \'<dict/>\'"}'

# No `defaults write`, so only a check that reads the whole line catches it.
expect_caught 'hotkey-lines' 'the hotkey dict is deleted after the four entries are written' \
  nix/macos-defaults.nix "$hotkeys" \
  "$hotkeys"$'\n    ${asUser "defaults delete com.apple.symbolichotkeys AppleSymbolicHotKeys"}'

expect_caught 'hotkey-lines' 'each hotkey line carries a second id, which disables a hotkey the owner set' \
  nix/macos-defaults.nix \
  $'-dict-add ${toString id} \'<dict><key>enabled</key><false/></dict>\'"' \
  $'-dict-add ${toString id} \'<dict><key>enabled</key><false/></dict>\' 79 \'<dict><key>enabled</key><false/></dict>\'"'

expect_caught 'hotkey-runner-60 hotkey-runner-61 hotkey-runner-64 hotkey-runner-65 flush-runner' \
  "the writes run as root, so they land in root's domain" \
  nix/macos-defaults.nix "$as_user" '  asUser = command: command;'

mutate_finish
