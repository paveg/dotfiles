#!/usr/bin/env bash
# Install this repository's git hooks in throwaway repositories and commit
# through them, so what the pre-commit hook refuses is measured rather than read
# off lefthook.yml. Each case is a fresh repository holding a copy of
# lefthook.yml and .gitattributes; `GIT_CONFIG_GLOBAL=/dev/null` and
# `GIT_CONFIG_NOSYSTEM=1` keep the machine's own git configuration, commit
# signing included, out of them. The fake token is built at run time, so no
# tracked file holds one.
# Checks:
# - a clean commit passes;
# - a commit that stages a fake secret is refused, with gitleaks' own verdict
#   and without the secret in the output;
# - a secret that only an earlier commit holds refuses no later commit, because
#   the hook reads staged changes alone;
# - a staged conflict marker is refused;
# - a Markdown setext heading underlined with seven `=` passes, and real
#   32-character conflict markers in Markdown are still refused;
# - the same repository with no hooks installed commits the secret, so a
#   refusal above comes from the hook and not from git itself.
# Usage: tests/lefthook.sh [config-dir]
#        (default: this checkout; needs lefthook, gitleaks and git on PATH)
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
config_dir=$(cd "${1:-$repo_dir}" && pwd)
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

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

# A fake GitHub token, built at run time so that no tracked file holds one.
fake_token="ghp_$(head -c 64 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | cut -c1-36)"

g() { git -c user.name=test -c user.email=test@example.invalid "$@"; }

# A fresh repository with one commit on main and the configuration in place.
scratch() { # prints the repository
  local dir
  dir=$(mktemp -d "$work_dir/case.XXXX")
  g -C "$dir" init -q -b main
  cp "$config_dir/lefthook.yml" "$config_dir/.gitattributes" "$dir/"
  echo base >"$dir/README"
  g -C "$dir" add -A
  g -C "$dir" commit -qm base
  echo "$dir"
}

install_hooks() { # <repo>
  (cd "$1" && lefthook install >/dev/null 2>&1)
}

# A line of <n> copies of <char>, the conflict marker git looks for.
marker() { # <char> <n>
  printf "%${2}s\n" '' | tr ' ' "$1"
}

# What a commit of everything in <repo> does, with each <evidence> string the
# output holds, so a refusal for another reason than the check under test
# shows. A printed secret shows the same way.
verdict() { # <repo> <evidence>...
  local dir=$1 out status=0 found='' evidence
  shift
  out=$(cd "$dir" && g add -A && g commit -m case 2>&1) || status=$?
  if grep -qF -- "$fake_token" <<<"$out"; then found="$found the-secret-printed"; fi
  for evidence; do
    if grep -qF -- "$evidence" <<<"$out"; then found="$found $evidence"; fi
  done
  if ((status == 0)); then echo "passed:$found"; else echo "refused:$found"; fi
}

for tool in lefthook gitleaks; do
  if ! command -v "$tool" >/dev/null; then
    echo "ERROR: $tool is not on PATH" >&2
    exit 2
  fi
done

dir=$(scratch)
install_hooks "$dir"
hook=$dir/.git/hooks/pre-commit
if [[ -f $hook ]] && grep -q lefthook "$hook"; then
  ok pre-commit-hook-installed
else
  fail pre-commit-hook-installed "$hook is not a lefthook hook"
fi
echo clean >"$dir/new.txt"
is clean-commit-passes 'passed:' "$(verdict "$dir")"

dir=$(scratch)
install_hooks "$dir"
echo "token=$fake_token" >"$dir/conf.txt"
is staged-secret-refused 'refused: leaks found' "$(verdict "$dir" 'leaks found')"

# The hook reads staged changes alone, so a secret already in the history must
# not refuse every commit after it; CI scans the history (tests/gitleaks.sh).
dir=$(scratch)
echo "token=$fake_token" >"$dir/conf.txt"
g -C "$dir" add -A
g -C "$dir" commit -qm leak
install_hooks "$dir"
echo clean >"$dir/new.txt"
is a-secret-in-an-earlier-commit-refuses-no-later-commit 'passed:' "$(verdict "$dir")"

dir=$(scratch)
install_hooks "$dir"
{
  echo text
  marker '<' 7
  marker '=' 7
  marker '>' 7
} >"$dir/conf.txt"
is staged-conflict-marker-refused 'refused: leftover conflict marker' \
  "$(verdict "$dir" 'leftover conflict marker')"

# *.md conflict-marker-size=32 of .gitattributes (ADR 0008).
dir=$(scratch)
install_hooks "$dir"
printf 'Heading\n%s\n\ntext\n' "$(marker '=' 7)" >"$dir/doc.md"
is a-setext-heading-passes 'passed:' "$(verdict "$dir" 'leftover conflict marker')"

dir=$(scratch)
install_hooks "$dir"
{
  echo text
  marker '<' 32
  marker '=' 32
  marker '>' 32
} >"$dir/doc.md"
is markdown-conflict-markers-refused 'refused: leftover conflict marker' \
  "$(verdict "$dir" 'leftover conflict marker')"

# Without the hook the same commit goes through, so every refusal above is the
# hook's. This guards the harness and has no mutant.
dir=$(scratch)
echo "token=$fake_token" >"$dir/conf.txt"
is without-the-hook-a-secret-commits 'passed:' "$(verdict "$dir" 'leaks found')"

echo "summary: $checks checks, $failures failed"
((failures == 0))
