#!/usr/bin/env bash
# Check scripts/pr-conflicts.sh in a clone of a temporary bare origin that
# stands in for github.com/acme/dotfiles, with gh stubbed so nothing touches
# the network. The open pull requests conflict with their base, with each other
# in either order, only in one order (a branch cut from a parent that main has
# squash-merged since, and a later edit of the same line), or with nothing; one
# is stacked on another, one targets a branch other than main, one comes from a
# fork, and one shares no history with main. It must print the open ones with
# their bases, each conflict with its files one per line, and the whole merge
# order with each note; leave under refs/pr-conflicts/ only the open ones'
# heads; change no branch, tag or file; and print a plain message and no
# advice for a shallow clone, a failing gh and a failing fetch. A second remote
# given as the argument must be the one asked about and fetched from.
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
branch() { # <name> [<from>]: check out a new branch of the seed
  fixture_git -C "$seed" checkout -qB "$1" "${2:-main}"
}

commit base a.txt=a shared.txt=s 'other file.txt'=o third.txt=t f.txt=a s.txt=x r.txt=x
fixture_git -C "$seed" push -q "$origin" main
# The clone is made before anything below is pushed, so only a fetch sees it.
fixture_git clone -q "$origin" "$clone"

branch hub
commit 'hub' shared.txt=s-hub 'other file.txt'=o-hub third.txt=t-hub
branch fork
commit 'from a fork' fork.txt=fork
branch third
commit 'third' third.txt=t-3
branch rival
commit 'rival' shared.txt=s-rival 'other file.txt'=o-rival
branch a-vs-main
commit 'edit a' a.txt=a-branch
branch pr-a
commit 'A' s.txt=y
branch pr-b pr-a
commit 'B on A' s.txt=z
branch parent
commit 'parent' f.txt=b
branch zz-stacked parent
commit 'on the parent' i.txt=i
branch rel
commit 'release line' r.txt=rel
branch fix-on-rel rel
commit 'fix for rel' r.txt=rel-fixed
branch closed
commit 'closed pull request' shared.txt=s-closed
fixture_git -C "$seed" checkout -q --orphan orphan
fixture_git -C "$seed" rm -rqf .
commit 'unrelated' u.txt=u
fixture_git -C "$seed" checkout -q main
commit 'parent (#20)' f.txt=b
branch aa-tweak
commit 'edit f again' f.txt=c
fixture_git -C "$seed" checkout -q main
commit 'main moves' a.txt=a-main r.txt=main2
pull=1
for head in hub fork third rival a-vs-main pr-a pr-b aa-tweak zz-stacked fix-on-rel orphan closed; do
  fixture_git -C "$seed" push -q "$origin" "$head:refs/pull/$pull/head"
  pull=$((pull + 1))
done
# A fetch that follows tags would bring this one into the clone.
fixture_git -C "$seed" tag v-hub hub
fixture_git -C "$seed" push -q "$origin" main rel v-hub

# The clone knows origin by its GitHub URL, which git rewrites to the bare one.
fixture_git -C "$clone" remote set-url origin https://github.com/acme/dotfiles.git
fixture_git -C "$clone" config url."$origin".insteadOf https://github.com/acme/dotfiles.git
# Left by an earlier run.
fixture_git -C "$clone" update-ref refs/pr-conflicts/pull/99 HEAD
fixture_git -C "$clone" update-ref refs/pr-conflicts/stray HEAD

# gh answers only `pr list --state open` with --repo, newest first as gh does:
# all but #12 for acme/dotfiles, plus GH_STUB_EXTRA when set, and one for
# other/upstream. With GH_STUB_FAIL set it fails as gh does offline.
mkdir "$work_dir/bin"
cat >"$work_dir/bin/gh" <<'EOF'
#!/usr/bin/env bash
[[ -z ${GH_STUB_FAIL-} ]] || exit 1
[[ " $* " == *" pr list "* && " $* " == *" --state open "* ]] || exit 1
case " $* " in
*" --repo acme/dotfiles "*)
  [[ -z ${GH_STUB_EXTRA-} ]] || echo "$GH_STUB_EXTRA"
  printf '%s\n' '11 main false orphan' '10 rel false fix-on-rel' '9 main false zz-stacked' \
    '8 main false aa-tweak' '7 main false pr-b' '6 main false pr-a' '5 main false a-vs-main' \
    '4 main false rival' '3 main false third' '2 main true fork-branch' '1 main false hub'
  ;;
*" --repo other/upstream "*) echo '1 main false up-feature' ;;
*) exit 1 ;;
esac
EOF
chmod +x "$work_dir/bin/gh"

state() { # the clone's branches, tags, HEAD, index and working tree
  fixture_git -C "$clone" for-each-ref --format='%(refname) %(objectname)' refs/heads refs/tags
  fixture_git -C "$clone" rev-parse HEAD
  fixture_git -C "$clone" status --porcelain --untracked-files=all
}
before=$(state)

run() { # <dir> [<env>...] [-- <arg>...]: the script's output in <dir>
  local dir=$1 envs=()
  shift
  while (($#)) && [[ $1 != -- ]]; do
    envs+=("$1")
    shift
  done
  (($#)) && shift
  (cd "$dir" && env PATH="$work_dir/bin:$PATH" ${envs[@]+"${envs[@]}"} bash "$script" "$@" 2>&1)
}
out=$(run "$clone")
status=$?

if ((status == 0)); then ok exit-zero; else fail exit-zero "exit $status with conflicts present"; fi

section() { # <heading>: the indented lines under the line that is <heading>
  awk -v heading="$1" '$0 == heading { on = 1; next } on && /^  / { print; next } on { exit }' <<<"$out"
}
has_block() { # <text> <lines>: <lines> appear together in <text>
  [[ $'\n'$1$'\n' == *$'\n'$2$'\n'* ]]
}
expect() { # <check> <what> <want> <got>
  if [[ $4 == "$3" ]]; then ok "$1"; else fail "$1" "want $2:"$'\n'"$3"$'\n'"got:"$'\n'"$4"; fi
}
expect_block() { # <check> <text> <lines>
  if has_block "$2" "$3"; then ok "$1"; else fail "$1" "want the lines:"$'\n'"$3"$'\n'"in:"$'\n'"$2"; fi
}

items=$(section 'Checked 11 open pull request(s) of acme/dotfiles on origin:')
conflicts=$(section 'Conflicts:')
order=$(section 'Merge order:')

expect open-pull-requests 'the open pull requests with their bases' '  #1 hub, into main
  #2 fork-branch, into main, from a fork
  #3 third, into main
  #4 rival, into main
  #5 a-vs-main, into main
  #6 pr-a, into main
  #7 pr-b, into main
  #8 aa-tweak, into main
  #9 zz-stacked, into main
  #10 fix-on-rel, into rel
  #11 orphan, into main' "$items"

expect_block base-conflict "$conflicts" '  #5 a-vs-main with its base main:
    a.txt'
expect_block files-one-per-line "$conflicts" '  #1 hub and #4 rival, in either order:
    other file.txt
    shared.txt'
expect_block stacked-pair "$conflicts" '  #6 pr-a and #7 pr-b, in either order:
    s.txt'
expect_block order-dependent-pair "$conflicts" '  #8 aa-tweak, then #9 zz-stacked (the other order merges cleanly):
    f.txt'
expect_block unrelated-history "$conflicts" '  #11 orphan with its base main: git cannot merge them'
expect conflicts 'exactly these conflicts' '  #5 a-vs-main with its base main:
    a.txt
  #11 orphan with its base main: git cannot merge them
  #1 hub and #3 third, in either order:
    third.txt
  #1 hub and #4 rival, in either order:
    other file.txt
    shared.txt
  #6 pr-a and #7 pr-b, in either order:
    s.txt
  #8 aa-tweak, then #9 zz-stacked (the other order merges cleanly):
    f.txt' "$conflicts"

expect_block order-dependent-order "$order" '  2. #9 zz-stacked: merges cleanly
  3. #8 aa-tweak: merges cleanly; keep it after #9 zz-stacked, which conflicts if this one merges first'
if [[ $conflicts != *'#10 '* ]] && has_block "$order" '  4. #10 fix-on-rel: merges cleanly'; then
  ok other-base
else
  fail other-base "want #10 in no conflict and merging cleanly into rel, got: $conflicts"$'\n'"$order"
fi
expect merge-order 'this merge order' '  1. #2 fork-branch: merges cleanly
  2. #9 zz-stacked: merges cleanly
  3. #8 aa-tweak: merges cleanly; keep it after #9 zz-stacked, which conflicts if this one merges first
  4. #10 fix-on-rel: merges cleanly
  5. #3 third: merges cleanly
  6. #4 rival: merges cleanly
  7. #6 pr-a: merges cleanly
  8. #1 hub: conflicts after #3 third, #4 rival; rebase it then
  9. #7 pr-b: conflicts after #6 pr-a; rebase it then
  10. #5 a-vs-main: conflicts with its base main; rebase it on main
  11. #11 orphan: git cannot merge it into main' "$order"

want_refs=
for pull in 1 10 11 2 3 4 5 6 7 8 9; do
  want_refs+="refs/pr-conflicts/pull/$pull $(fixture_git -C "$origin" rev-parse "refs/pull/$pull/head")"$'\n'
done
expect pull-refs 'the open pull requests heads and no other ref' "${want_refs%$'\n'}" \
  "$(fixture_git -C "$clone" for-each-ref --format='%(refname) %(objectname)' refs/pr-conflicts/)"

if [[ $(state) == "$before" ]]; then
  ok read-only
else
  fail read-only "the clone's branches, tags, HEAD or files changed: $(diff <(echo "$before") <(state))"
fi

# No merge order, and the plain message the script prints.
expect_no_advice() { # <check> <message> <out> <status>
  if (($4 == 0)) && [[ $3 != *'Merge order:'* && $'\n'$3$'\n' == *$'\n'"pr-conflicts: $2"$'\n'* ]]; then
    ok "$1"
  else
    fail "$1" "want exit 0, 'pr-conflicts: $2' and no merge order, got exit $4: $3"
  fi
}
out=$(run "$clone" GH_STUB_EXTRA='13 main false gone')
expect_no_advice fetch-fails 'git fetch origin failed, so nothing was checked' "$out" $?
out=$(run "$clone" GH_STUB_FAIL=1)
expect_no_advice gh-fails 'gh pr list --repo acme/dotfiles failed, so nothing was checked' "$out" $?

fixture_git clone -q --depth 1 "file://$origin" "$work_dir/shallow"
out=$(run "$work_dir/shallow")
status=$?
expect shallow-clone 'the shallow-clone message alone, exit 0' \
  'pr-conflicts: this clone is shallow, so git cannot find merge bases and nothing was checked (git fetch --unshallow makes it full) 0' "$out $status"

# A second remote, in the scp-like form, with a pull request #1 of its own.
upstream=$work_dir/upstream.git
fixture_git init -q --bare "$upstream"
fixture_git -C "$seed" checkout -q main
fixture_git -C "$seed" push -q "$upstream" main
branch up-feature
commit 'upstream feature' up.txt=up
fixture_git -C "$seed" push -q "$upstream" up-feature:refs/pull/1/head
fixture_git -C "$clone" remote add upstream git@github.com:other/upstream.git
fixture_git -C "$clone" config url."$upstream".insteadOf git@github.com:other/upstream.git
out=$(run "$clone" -- upstream)
status=$?
if ((status == 0)) && [[ $out == 'Checked 1 open pull request(s) of other/upstream on upstream:
  #1 up-feature, into main

Conflicts:
  none

Merge order:
  1. #1 up-feature: merges cleanly' ]] &&
  [[ $(fixture_git -C "$clone" rev-parse refs/pr-conflicts/pull/1) == "$(fixture_git -C "$seed" rev-parse up-feature)" ]]; then
  ok second-remote
else
  fail second-remote "want upstream's #1 alone, fetched from upstream, got exit $status: $out"
fi

echo "summary: $checks checks, $failures failed"
((failures == 0))
