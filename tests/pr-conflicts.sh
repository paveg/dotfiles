#!/usr/bin/env bash
# Check scripts/pr-conflicts.sh in a clone of a temporary bare origin, with gh
# stubbed so nothing touches the network: two open pull requests (one only a
# pull ref, as a fork's is), a closed one, and branches that conflict with each
# other, with main, or with nothing, plus ones whose changes are already on
# main (squash-merged, squash-merged and edited since, part of a larger commit,
# and behind). It must list exactly the open and unmerged ones, print each
# conflicting pair with its files, order the conflict-free ones first (a
# conflict with a branch that conflicts with main does not count), exit 0,
# still check the branches when gh fails, and change no branch or file of the
# clone.
# Usage: tests/pr-conflicts.sh [script]   (a mutant copy may be given)
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
script=${1:-$repo_dir/scripts/pr-conflicts.sh}
work_dir=$(cd "$(mktemp -d)" && pwd -P)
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

# None of the owner's configuration, which may sign commits through 1Password.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.com
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.com
fixture_git() { git -c init.defaultBranch=main -c commit.gpgsign=false "$@"; }

origin=$work_dir/origin.git
seed=$work_dir/seed
clone=$work_dir/clone
fixture_git init -q --bare "$origin"
fixture_git init -q "$seed"

# Writes each <file>=<content> pair in the seed and commits them.
commit() { # <message> <file>=<content>...
  local pair
  for pair in "${@:2}"; do
    printf '%s\n' "${pair#*=}" >"$seed/${pair%%=*}"
  done
  fixture_git -C "$seed" add -A
  fixture_git -C "$seed" commit -qm "$1"
}

commit base a.txt=a b.txt=$'b1\nb2' c.txt=$'c1\nc2\nc3' e.txt=e f.txt=f shared.txt=s other.txt=o
fixture_git -C "$seed" push -q "$origin" main
# The clone is made before anything below is pushed, so only a fetch sees it.
fixture_git clone -q "$origin" "$clone"

branch() { # <name>: a branch of the seed at the first commit
  fixture_git -C "$seed" checkout -qB "$1" main
}
branch conflict-a
commit 'a side' shared.txt=s-a other.txt=o-a
branch conflict-b
commit 'b side' shared.txt=s-b other.txt=o-b
branch clean
commit 'a new file' clean.txt=clean
branch a-vs-main
commit 'edit a, add clean.txt' a.txt=a-branch clean.txt=other
branch squashed
commit 'first half' b.txt=$'b1x\nb2'
commit 'second half' b.txt=$'b1x\nb2x'
branch stale
commit 'edit c' c.txt=$'c1\nc2x\nc3'
branch partial
commit 'edit e' e.txt=e-new
branch behind
branch fork
commit 'from a fork' fork.txt=fork
branch closed
commit 'closed pull request' shared.txt=s-closed
fixture_git -C "$seed" push -q "$origin" conflict-a conflict-b clean a-vs-main squashed stale partial behind
fixture_git -C "$seed" push -q "$origin" conflict-a:refs/pull/1/head fork:refs/pull/2/head closed:refs/pull/3/head

fixture_git -C "$seed" checkout -q main
commit 'main edits a' a.txt=a-main
commit 'squash of squashed' b.txt=$'b1x\nb2x'
commit 'partial and more' e.txt=e-new f.txt=f-new
commit 'squash of stale' c.txt=$'c1\nc2x\nc3'
commit 'main edits c since' c.txt=$'c1\nc2y\nc3'
fixture_git -C "$seed" push -q "$origin" main

# gh answers only `pr list --state open`, with pull requests 1 and 2; with
# GH_STUB_FAIL set it fails as gh does offline.
mkdir "$work_dir/bin"
cat >"$work_dir/bin/gh" <<'EOF'
#!/usr/bin/env bash
[[ -z ${GH_STUB_FAIL-} ]] || exit 1
[[ " $* " == *" pr list "* && " $* " == *" --state open "* ]] || exit 1
printf '1 conflict-a\n2 fork-branch\n'
EOF
chmod +x "$work_dir/bin/gh"

state() { # the clone's branches, HEAD, index and working tree
  fixture_git -C "$clone" for-each-ref --format='%(refname) %(objectname)' refs/heads refs/tags
  fixture_git -C "$clone" rev-parse HEAD
  fixture_git -C "$clone" status --porcelain --untracked-files=all
}
before=$(state)

run() { # <env>...: the script's output in the clone
  (cd "$clone" && env PATH="$work_dir/bin:$PATH" "$@" bash "$script" 2>&1)
}
out=$(run)
status=$?

if ((status == 0)); then ok exit-zero; else fail exit-zero "exit $status with conflicts present"; fi

section() { # <heading start>: the indented lines under the line that starts so
  awk -v heading="$1" 'index($0, heading) == 1 { on = 1; next } on && /^  / { print; next } on { exit }' <<<"$out"
}
items=$(section 'Checked ')
conflicts=$(section 'Conflicts:')
order=$(section 'Merge order:' | sed -E 's/^  [0-9]+\. //; s/: .*$//')

has_item() { grep -qxF "  $1" <<<"$items"; }
if has_item '#1 conflict-a' && has_item '#2 fork-branch'; then
  ok open-pull-requests
else
  fail open-pull-requests "want #1 conflict-a and #2 fork-branch among the items, got: $items"
fi
if has_item a-vs-main && has_item clean && has_item conflict-b; then
  ok unmerged-branches
else
  fail unmerged-branches "want a-vs-main, clean and conflict-b among the items, got: $items"
fi
if ! has_item conflict-a; then ok pull-request-branch-once; else fail pull-request-branch-once "conflict-a is listed beside #1"; fi
if ! grep -q '#3' <<<"$out"; then ok closed-pull-request; else fail closed-pull-request "#3 is mentioned: $(grep '#3' <<<"$out")"; fi

skipped() { # <name> <check>
  if ! has_item "$1" && grep -qxF "pr-conflicts: skipped $1: its changes are already on main" <<<"$out"; then
    ok "$2"
  else
    fail "$2" "want $1 skipped as already on main, got items: $items"
  fi
}
skipped squashed squash-merged-skipped
skipped stale squash-merged-then-edited-skipped
skipped partial part-of-a-main-commit-skipped
skipped behind behind-main-skipped

if grep -qxF '  #1 conflict-a <-> conflict-b: other.txt shared.txt' <<<"$conflicts"; then
  ok pair-conflict
else
  fail pair-conflict "want '#1 conflict-a <-> conflict-b: other.txt shared.txt', got: $conflicts"
fi
if grep -qxF '  a-vs-main <-> main: a.txt' <<<"$conflicts"; then
  ok main-conflict
else
  fail main-conflict "want 'a-vs-main <-> main: a.txt', got: $conflicts"
fi
if grep -qxF '  a-vs-main <-> clean: clean.txt' <<<"$conflicts"; then
  ok pair-with-main-conflict
else
  fail pair-with-main-conflict "want 'a-vs-main <-> clean: clean.txt', got: $conflicts"
fi
if [[ $(grep -c . <<<"$conflicts") == 3 ]]; then
  ok only-conflicting-pairs
else
  fail only-conflicting-pairs "want 3 conflict lines, got: $conflicts"
fi
want_order=$'#2 fork-branch\nclean\n#1 conflict-a\nconflict-b\na-vs-main'
if [[ $order == "$want_order" ]]; then
  ok merge-order
else
  fail merge-order "want $(tr '\n' ',' <<<"$want_order"), got $(tr '\n' ',' <<<"$order")"
fi

if [[ $(state) == "$before" ]]; then
  ok read-only
else
  fail read-only "the clone's branches, HEAD or files changed: $(diff <(echo "$before") <(state))"
fi

out=$(run GH_STUB_FAIL=1)
status=$?
items=$(section 'Checked ')
if ((status == 0)) && grep -qxF '  conflict-a' <<<"$items" && grep -q 'gh pr list failed' <<<"$out"; then
  ok gh-fails
else
  fail gh-fails "want exit 0, a note and conflict-a checked as a branch, got exit $status: $out"
fi

echo "summary: $checks checks, $failures failed"
((failures == 0))
