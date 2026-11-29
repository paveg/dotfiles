#!/usr/bin/env bash
# Break one condition of scripts/pr-conflicts.sh at a time; each must turn the
# check of tests/pr-conflicts.sh named with it red, and every check of that
# test is named by one.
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

# Refs and fetching.
expect_caught 'the refs of an earlier run are kept' \
  "git for-each-ref --format='delete %(refname)' refs/pr-conflicts/ | git update-ref --stdin" ':' pull-refs
expect_caught 'every pull request head is fetched, closed ones too' \
  'specs+=("+refs/pull/$number/head:refs/pr-conflicts/pull/$number")' 'specs+=("+refs/pull/*/head:refs/pr-conflicts/pull/*")' pull-refs
expect_caught 'the fetch writes local branches' ':refs/pr-conflicts/pull/$number")' ':refs/heads/pull/$number")' read-only
expect_caught 'the fetch brings tags' '--no-tags ' '' read-only
expect_caught 'the bases are not fetched' '  specs+=("+refs/heads/$base:refs/remotes/$remote/$base")' '  :' base-conflict other-base
expect_caught 'a failing fetch goes on with the refs there are' 'git fetch $remote failed, so nothing was checked"
  exit 0' 'git fetch $remote failed, so nothing was checked"' fetch-fails
expect_caught 'a shallow clone is checked' '[[ $(git rev-parse --is-shallow-repository) == true ]]' 'false' shallow-clone

# Which pull requests, of which repository.
expect_caught 'the remote argument is ignored' 'remote=${1:-origin}' 'remote=origin' second-remote
expect_caught 'an scp-like URL names no repository' ' || $path =~ $scp_form ]]' ' ]]' second-remote
expect_caught 'gh is not told the repository' 'gh pr list --repo "$repo"' 'gh pr list' open-pull-requests
expect_caught 'closed pull requests are asked for' '--state open' '--state all' open-pull-requests
expect_caught 'a failing gh reads as no pull requests' \
  '\(.isCrossRepository) \(.headRefName)"'"'"'); then' '\(.isCrossRepository) \(.headRefName)"'"'"' || true); then' gh-fails
expect_caught 'the pull requests keep the order gh gives' 'done < <(sort -n <<<"$prs")' 'done <<<"$prs"' open-pull-requests
expect_caught 'a fork is not named' '[[ ${crosses[i]} == true ]] && fork_note=", from a fork"' ':' open-pull-requests

# Each one onto its base.
expect_caught 'every pull request is compared with main' 'base_ref=refs/remotes/$remote/${bases[i]}' 'base_ref=refs/remotes/$remote/main' other-base
expect_caught 'no pull request is merged onto its base' '    out=$(squash "${tip[i]}" "$point" "${refs[i]}")' '    out=${tip[i]}' base-conflict
expect_caught 'no history in common reads as clean' "out='' base_status[i]=2" "out='' base_status[i]=0" unrelated-history

# Pairs.
expect_caught 'a pair is merged with its own merge base, as before' \
  '    out=$(squash "${merged[i]}" "${fork_point[j]}" "${refs[j]}")' \
  '    out=$(git merge-tree --write-tree --name-only --no-messages "${refs[i]}" "${refs[j]}")' stacked-pair order-dependent-pair
expect_caught 'the second of a pair is merged onto the base, not after the first' \
  'squash "${merged[i]}" "${fork_point[j]}"' 'squash "${tip[i]}" "${fork_point[j]}"' stacked-pair order-dependent-pair
expect_caught 'a pair with a base conflict is merged' \
  'paired() { ((base_status[$1] == 0 && base_status[$2] == 0)) && same_base "$1" "$2"; }' 'paired() { same_base "$1" "$2"; }' conflicts
expect_caught 'a pair with different bases is merged' \
  'paired() { ((base_status[$1] == 0 && base_status[$2] == 0)) && same_base "$1" "$2"; }' \
  'paired() { ((base_status[$1] == 0 && base_status[$2] == 0)); }' other-base
expect_caught 'the files go on one line' "\$'\\n'/\$'\\n'    }" "\$'\\n'/ }" files-one-per-line
expect_caught 'a pair that conflicts one way is not reported' '    elif ((ij && !ji)); then' '    elif false; then' order-dependent-pair
expect_caught 'a clean pair is reported' '    elif ((ij && !ji)); then' '    elif ((!ji)); then' conflicts

# The merge order.
expect_caught 'the order ignores how many of the rest each makes conflict' '&& score=$((score + 1))' '&& score=0' order-dependent-order merge-order
expect_caught 'the order does not simulate the sequence' \
  '    out=$(squash "${tip[i]}" "${fork_point[i]}" "${refs[i]}") || continue' '    out=${merged[i]}' merge-order
expect_caught 'the base does not move after a merge' '    same_base "$k" "$best" && tip[k]=$best_tree' '    :' merge-order
expect_caught 'a merge moves every base' '    same_base "$k" "$best" && tip[k]=$best_tree' '    tip[k]=$best_tree' other-base
expect_caught 'the note to keep one after another is dropped' \
  'notes+=("merges cleanly${after:+; keep it after $after, which conflicts if this one merges first}")' 'notes+=("merges cleanly")' order-dependent-order
expect_caught 'a base conflict reads as merging cleanly' \
  'notes+=("conflicts with its base ${bases[i]}; rebase it on ${bases[i]}")' 'notes+=("merges cleanly")' merge-order
expect_caught 'the partners of a conflict are not named' \
  'notes+=("conflicts after ${partners:-$earlier}; rebase it then")' 'notes+=("conflicts; rebase it then")' merge-order
expect_caught 'every earlier one is named as a partner' '${partners:-$earlier}' '$earlier' merge-order
expect_caught 'a conflict fails the run' '
exit 0
' '
((found == 0))
' exit-zero
mutate_finish
