#!/usr/bin/env bash
# Break one condition of scripts/pr-conflicts.sh at a time; each must turn the
# check of tests/pr-conflicts.sh named with it red.
# SC2016: each mutation target is literal source text, not an expansion.
# shellcheck disable=SC2016
set -euo pipefail
repo_dir=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

run_mutant() { # <dir> <old> <new> <check>...
  local copy=$1/pr-conflicts.sh out
  cp "$repo_dir/scripts/pr-conflicts.sh" "$copy"
  mutate_apply "$copy" "$2" "$3" || return
  out=$("$repo_dir/tests/pr-conflicts.sh" "$copy" 2>&1) || true
  mutate_has_summary "$out" && mutate_checks_failed "$out" "${@:4}"
}

run_unmutated() { # <dir>
  cp "$repo_dir/scripts/pr-conflicts.sh" "$1/pr-conflicts.sh"
  "$repo_dir/tests/pr-conflicts.sh" "$1/pr-conflicts.sh" >/dev/null 2>&1
}

expect_caught() { # <description> <old> <new> <check>...
  mutant "$1" run_mutant "${@:2}"
}

mutate_inputs scripts/pr-conflicts.sh tests/pr-conflicts.sh tests/mutate-pr-conflicts.sh tests/lib/
mutate_baseline 'the script as committed' "$repo_dir/tests/pr-conflicts.sh"
# A copy the test cannot run would count every mutant as caught.
clean_mutant 'an unmutated copy passes its tests' run_unmutated
expect_caught 'only main is fetched' '"+refs/heads/*:refs/remotes/$remote/*"' '"+refs/heads/main:refs/remotes/$remote/main"' unmerged-branches
expect_caught 'the pull request heads are not fetched' '  "+refs/pull/*/head:refs/pr-conflicts/pull/*"; then' '  ; then' open-pull-requests
expect_caught 'the fetch writes local branches' 'refs/pr-conflicts/pull/*"; then' 'refs/heads/pull/*"; then' read-only
expect_caught 'closed pull requests are asked for' 'gh pr list --state open' 'gh pr list --state all' open-pull-requests
expect_caught 'every fetched pull request is checked, closed ones too' '  done <<<"$prs"' "  done < <(git for-each-ref --format='%(refname:lstrip=3) head' refs/pr-conflicts/pull/)" closed-pull-request
expect_caught 'an open pull request branch is checked twice' '[[ $pr_heads == *$'"'"'\n'"'"'"$name"$'"'"'\n'"'"'* ]] && continue' ':' pull-request-branch-once
expect_caught 'a failing gh stops the run' '  say "gh pr list failed, so' '  exit 0; say "gh pr list failed, so' gh-fails
expect_caught 'a branch merged into main with its tree is checked' '&& [[ $tree == "$base_tree" ]]; then' '&& false; then' part-of-a-main-commit-skipped behind-main-skipped
expect_caught 'a squash-merged branch edited on main since is checked' '    cut -d'"' '"' -f1 | grep -qxF "$patch"' '    false' squash-merged-then-edited-skipped
expect_caught 'no branch is ever on main' '  if on_base "$ref"; then' '  if false; then' squash-merged-skipped squash-merged-then-edited-skipped
expect_caught 'only the first conflicting file is printed' "sed '1d; /^\$/d' <<<\"\$out\"" "sed '1d; /^\$/d; 3,\$d' <<<\"\$out\"" pair-conflict
expect_caught 'no item is merged with main' '  files=$(conflicting_files "$base_ref" "${refs[i]}")' '  files=; true' main-conflict
expect_caught 'no pair of items is merged' '    files=$(conflicting_files "${refs[i]}" "${refs[j]}")' '    files=; true' pair-conflict
expect_caught 'a clean merge is reported' '    ((status == 0)) && continue' '    :' only-conflicting-pairs
expect_caught 'the merge order ignores conflicts with main' '"${main_conflict[i]} ${peers[i]} $i"' '"0 ${peers[i]} $i"' merge-order
expect_caught 'the merge order ignores conflicts between items' '"${main_conflict[i]} ${peers[i]} $i"' '"${main_conflict[i]} 0 $i"' merge-order
expect_caught 'a conflict with an item that conflicts with main holds up the other' '    ((main_conflict[i] || main_conflict[j])) && continue' '    :' merge-order
expect_caught 'a conflict fails the run' '
exit 0
' '
((found == 0))
' exit-zero
mutate_finish
