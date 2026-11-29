#!/usr/bin/env bash
# Check the macOS settings the switch owns, with no Nix switch: the `activate`
# of each Mac writes every value of nix/macos-defaults.nix into the owner's
# preference domains with the plist type that value needs and writes nothing
# else, frees the four symbolic hotkeys Raycast takes one entry at a time and
# touches that domain in no other way, so the owner's other hotkeys survive,
# and flushes the hotkey cache after the last write without letting the flush
# fail the switch; the wsl home configuration writes no macOS default at all.
# The whole `activate` text comes from evaluation, which is where nix-darwin
# interpolates its activation scripts into it (nix-darwin modules/system/
# activation-scripts.nix), so the checks need no builder; they have run on
# macOS, and whether a Linux runner evaluates a darwin configuration the same
# way is answered by CI.
# Usage: tests/macos-defaults.sh [repo-dir]
# Env: DOTFILES_HOST selects the host (default: personal-mac on macOS, wsl
#      elsewhere).
#      DOTFILES_BUILD=1 also builds the system and checks that the `activate`
#      in the store kept the writes the evaluated text holds.
set -uo pipefail

repo_dir=${1:-$(cd "$(dirname "$0")/.." && pwd)}
# Physical path: a `path:` flake reference rejects one that crosses a symlink,
# which macOS's /var is.
repo_dir=$(cd "$repo_dir" && pwd -P)
default_host=wsl
[[ $(uname -s) == Darwin ]] && default_host=personal-mac
host=${DOTFILES_HOST:-$default_host}
# A cached eval of the darwin activation fails on Nix 2.33 (tests/agents.sh).
nix_bin=(nix --extra-experimental-features 'nix-command flakes' --option eval-cache false)

# <name>|<domain> <key>|<plist type> <value>, where the type is the Python name
# plistlib decodes the written plist to: an int where the nix-darwin option is
# one, a float where it is one, a bool, or a str.
settings=(
  'key-repeat|-g KeyRepeat|int 2'
  'initial-key-repeat|-g InitialKeyRepeat|int 15'
  'keyboard-ui-mode|-g AppleKeyboardUIMode|int 2'
  'fn-state|-g com.apple.keyboard.fnState|bool False'
  'trackpad-scaling|-g com.apple.trackpad.scaling|float 3.0'
  'show-all-extensions|-g AppleShowAllExtensions|bool True'
  'fn-usage-type|com.apple.HIToolbox AppleFnUsageType|int 0'
  'dock-autohide|com.apple.dock autohide|bool True'
  'dock-tilesize|com.apple.dock tilesize|int 64'
  'finder-pathbar|com.apple.finder ShowPathbar|bool True'
  'raycast-hotkey|com.raycast.macos raycastGlobalHotkey|str Command-49'
)
# The symbolic hotkeys the scheme frees: input source (⌃Space, ⌃⌥Space) and
# Spotlight (⌘Space, ⌘⌥Space).
freed_hotkeys=(60 61 64 65)
# `-dict-add` replaces the whole entry of the id it names, so `enabled` is the
# only key it can leave behind.
hotkey_entry='<dict><key>enabled</key><false/></dict>'
flush=/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings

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

brief() { # <file>
  tr '\n' ' ' <"$1" | cut -c1-300
}

summary() {
  echo "summary: $checks checks, $failures failed (host $host, repo $repo_dir)"
}

user=$("${nix_bin[@]}" eval --raw --file "$repo_dir/hosts/$host.nix" user 2>"$work_dir/user.err")
if [[ -z $user ]]; then
  fail host-user "hosts/$host.nix has no user: $(brief "$work_dir/user.err")"
  summary
  exit 1
fi
ok host-user

if [[ $host == wsl ]]; then
  # The macOS module reaches no home configuration, so nothing there writes a
  # macOS default, whichever option a change reaches for.
  root_attr="homeConfigurations.\"$user@wsl\""
  activation=$("${nix_bin[@]}" eval --raw "path:$repo_dir#$root_attr" \
    --apply 'c: let a = c.config.home.activation; in builtins.concatStringsSep "\n" (map (n: a.${n}.data) (builtins.attrNames a))' \
    2>"$work_dir/activation.err")
  if [[ -z $activation ]]; then
    fail wsl-activation "$(brief "$work_dir/activation.err")"
  else
    ok wsl-activation
    is wsl-no-defaults-write "" "$(grep -o 'defaults write' <<<"$activation" | tr '\n' ' ')"
  fi
  summary
  if ((failures > 0)); then exit 1; fi
  exit 0
fi

# The whole activation script of the built system, as nix-darwin assembles it.
activate=$work_dir/activate
"${nix_bin[@]}" eval --raw "path:$repo_dir#darwinConfigurations.$host.config.system.activationScripts.script.text" \
  >"$activate" 2>"$work_dir/activate.err"
if [[ ! -s $activate ]]; then
  fail activate-text "$(brief "$work_dir/activate.err")"
  summary
  exit 1
fi
ok activate-text

# One tab-separated "<kind> <name> <value> <what runs it>" row per thing the
# checks below read out of the script.
python3 - "$activate" "$flush" >"$work_dir/parsed" 2>"$work_dir/parsed.err" <<'PY'
import plistlib, re, sys

text = open(sys.argv[1]).read()
flush = sys.argv[2]
rows = []


def unquote(word):
    return word[1:-1] if len(word) > 1 and word[0] == "'" else word


def row(kind, name, value, runner=""):
    rows.append("\t".join((kind, str(name), str(value), runner)))


# Every `defaults write`, counted, whatever shape its value takes. Unanchored,
# so a second write on one line is a row of its own too.
for n, m in enumerate(re.finditer(r"defaults write (\S+) (\S+)", text)):
    row("write", n, " ".join(unquote(word) for word in m.groups()))

# A write of the whole AppleSymbolicHotKeys value, which drops every entry it
# does not name, gets a row of its own rather than one per entry.
# The prefix stops at its own line start; only the plist payload spans lines.
for m in re.finditer(r"(?m)^([^\n]*?)defaults write (\S+) (\S+) '((?s:<\?xml.*?</plist>))'", text):
    runner, domain, key, payload = m.groups()
    domain, key = unquote(domain), unquote(key)
    value = plistlib.loads(payload.encode())
    if (domain, key) == ("com.apple.symbolichotkeys", "AppleSymbolicHotKeys"):
        row("whole-dict", "ids", " ".join(sorted(value)), runner)
    else:
        row("default", f"{domain} {key}", f"{type(value).__name__} {value}", runner)

for m in re.finditer(
    r"(?m)^(.*?)defaults write com\.apple\.symbolichotkeys AppleSymbolicHotKeys -dict-add (\S+) '([^']*)'",
    text,
):
    runner, key, entry = m.groups()
    row("hotkey", unquote(key), entry, runner)
    row("offset", "last-hotkey", m.start())

for m in re.finditer(r"(?m)^(.*?)%s -u([^\n]*)$" % re.escape(flush), text):
    row("flush", "-u", m.start(), m.group(1))
    # What the line puts after the flush, which decides whether its exit status
    # can fail the switch.
    row("flush-tail", "-u", m.group(2).strip())

found = [m.start() for m in re.finditer(r'echo >&2 "user defaults\.\.\."', text)]
row("offset", "user-defaults", found[0] if found else -1)

print("\n".join(rows))
PY
if [[ ! -s $work_dir/parsed ]]; then
  fail activate-parsed "$(brief "$work_dir/parsed.err")"
  summary
  exit 1
fi
ok activate-parsed

field() { # <kind> <name> <column>
  awk -F'\t' -v k="$1" -v n="$2" -v c="$3" '$1 == k && $2 == n { print $c }' "$work_dir/parsed"
}

# nix-darwin's own wrapper for a user default: `activate` runs as root, so an
# unwrapped write lands in root's domain.
runner="launchctl asuser \"\$(id -u -- $user)\" sudo --user=$user -- "

for setting in "${settings[@]}"; do
  IFS='|' read -r name key want <<<"$setting"
  is "value-$name" "$want" "$(field default "$key" 3)"
  is "runner-$name" "$runner" "$(field default "$key" 4)"
done

# Every write the activation makes, against the table above and nothing else:
# the checks in the loop read the writes they name and would pass a setting the
# table never listed. Counted, not a set, so a second write of a listed key is
# a row too many.
want_writes=$(
  for setting in "${settings[@]}"; do
    IFS='|' read -r _ key _ <<<"$setting"
    echo "$key"
  done
  for _ in "${freed_hotkeys[@]}"; do
    echo "com.apple.symbolichotkeys AppleSymbolicHotKeys"
  done
)
is write-pairs "$(sort <<<"$want_writes" | tr '\n' '|')" \
  "$(awk -F'\t' '$1 == "write" { print $3 }' "$work_dir/parsed" | sort | tr '\n' '|')"

# One entry per hotkey, so the ids this repository does not name keep whatever
# the owner set. A whole-dict write would carry the same four entries and lose
# the rest, so it is refused even though no per-id check can tell.
for id in "${freed_hotkeys[@]}"; do
  is "hotkey-$id" "$hotkey_entry" "$(field hotkey "$id" 3)"
  is "hotkey-runner-$id" "$runner" "$(field hotkey "$id" 4)"
done
is hotkey-count "${#freed_hotkeys[@]}" "$(awk -F'\t' '$1 == "hotkey"' "$work_dir/parsed" | wc -l | tr -d ' ')"
is hotkey-not-whole-dict "" "$(field whole-dict ids 3 | tr '\n' ' ')"

# Every line the activation gives that domain, whole and in order. The checks
# above read the `-dict-add <id> '<entry>'` they name out of a longer line and
# ignore the rest of it, so anything else that line or another one does to the
# domain reaches the entries the owner set unseen: a second id on the line, a
# `-dict` or bare value that replaces the whole dict, or a `defaults delete`.
want_hotkey_lines=$(
  for id in "${freed_hotkeys[@]}"; do
    echo "${runner}defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add $id '$hotkey_entry'"
  done
)
is hotkey-lines "$(tr '\n' '|' <<<"$want_hotkey_lines")" \
  "$(grep -F 'com.apple.symbolichotkeys' "$activate" | tr '\n' '|')"

# nix-darwin writes the typed defaults in its `userDefaults` script, the freed
# hotkeys follow from `postActivation`, and the flush comes last, so it sees
# every write.
last_hotkey=$(field offset last-hotkey 3 | sort -n | tail -1)
user_defaults=$(field offset user-defaults 3)
flush_at=$(field flush -u 3)
if ((${user_defaults:-0} > 0 && ${last_hotkey:-0} > ${user_defaults:-0})); then
  ok hotkeys-after-user-defaults
else
  fail hotkeys-after-user-defaults "the user defaults echo is at ${user_defaults:-none}, the last freed hotkey at ${last_hotkey:-none}"
fi
if ((${last_hotkey:-0} > 0 && ${flush_at:-0} > ${last_hotkey:-0})); then
  ok flush-after-hotkeys
else
  fail flush-after-hotkeys "the last freed hotkey is at ${last_hotkey:-none}, the flush at ${flush_at:-none}"
fi
is flush-runner "$runner" "$(field flush -u 4)"
# The flush is not load-bearing for the settings themselves, and it reaches a
# private framework, so its exit status must not fail the switch.
is flush-ignores-failure '|| true' "$(field flush-tail -u 3)"

# The evaluated text above is what nix-darwin interpolates into the script it
# builds, so this adds only that the build kept it.
if [[ ${DOTFILES_BUILD-} == 1 ]]; then
  system=$("${nix_bin[@]}" build --no-link --print-out-paths "path:$repo_dir#darwinConfigurations.$host.system" 2>"$work_dir/build.err")
  if [[ -z $system ]]; then
    fail build-system "$(brief "$work_dir/build.err")"
  else
    ok build-system
    missing=
    while IFS= read -r line; do
      grep -qF -- "$line" "$system/activate" || missing="$missing|$line"
    done < <(grep -F 'defaults write' "$activate")
    is built-activate-writes "" "$missing"
  fi
else
  echo "skip: build-system (DOTFILES_BUILD is not 1)"
fi

summary
if ((failures > 0)); then exit 1; fi
