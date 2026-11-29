#!/usr/bin/env bash
# Report which open pull requests and unmerged branches conflict with each
# other or with main, and a merge order that puts the conflict-free ones first:
# run it before setting several pull requests to auto-merge. It fetches the
# remote's branches into refs/remotes/<remote>/ and every pull request's head
# into refs/pr-conflicts/pull/, asks gh which pull requests are open, and
# merges in memory with `git merge-tree`, so no branch, index or working tree
# changes. A branch whose changes are already on main, as a squash-merged
# one's are, is skipped: merging it into main gives main's tree, or its whole
# diff has the patch ID of a commit on main.
# Usage: scripts/pr-conflicts.sh [remote]   (default: origin; run in a clone)
# Exit:  0 always: it reports, it does not gate.
set -uo pipefail

case ${1-} in
-h | --help)
  echo "usage: scripts/pr-conflicts.sh [remote]"
  exit 0
  ;;
esac
remote=${1:-origin}
base=main
base_ref=refs/remotes/$remote/$base

say() { echo "pr-conflicts: $*"; }

if ! git rev-parse --git-dir >/dev/null 2>&1; then
  say "not in a git repository"
  exit 0
fi
if ! git fetch --quiet --prune "$remote" "+refs/heads/*:refs/remotes/$remote/*" \
  "+refs/pull/*/head:refs/pr-conflicts/pull/*"; then
  say "git fetch $remote failed; using the refs fetched before"
fi
if ! base_tree=$(git rev-parse --verify -q "$base_ref^{tree}"); then
  say "no $base_ref to compare with"
  exit 0
fi

labels=()
refs=()

# Open pull requests, by number and head branch name.
pr_heads=$'\n'
if prs=$(gh pr list --state open --limit 200 --json number,headRefName \
  --jq '.[] | "\(.number) \(.headRefName)"' 2>/dev/null); then
  while read -r number head; do
    [[ -n $number ]] || continue
    ref=refs/pr-conflicts/pull/$number
    if git rev-parse --verify -q "$ref^{commit}" >/dev/null; then
      labels+=("#$number $head")
      refs+=("$ref")
      pr_heads+=$head$'\n'
    else
      say "skipped #$number: its head was not fetched"
    fi
  done <<<"$prs"
else
  say "gh pr list failed, so open pull requests are left out and only branches are checked"
fi

# Succeeds when the changes of <ref> are already on main.
on_base() { # <ref>
  local tree fork patch
  if tree=$(git merge-tree --write-tree "$base_ref" "$1" 2>/dev/null) && [[ $tree == "$base_tree" ]]; then
    return 0
  fi
  fork=$(git merge-base "$base_ref" "$1") || return 1
  patch=$(git diff --no-ext-diff "$fork" "$1" | git patch-id --stable | cut -d' ' -f1)
  [[ -n $patch ]] || return 1
  git log --no-ext-diff --format='commit %H' -p "$fork..$base_ref" | git patch-id --stable |
    cut -d' ' -f1 | grep -qxF "$patch"
}

# Branches with no open pull request whose changes are not on main yet.
while read -r ref; do
  name=${ref#refs/remotes/"$remote"/}
  [[ $name == HEAD || $name == "$base" ]] && continue
  [[ $pr_heads == *$'\n'"$name"$'\n'* ]] && continue
  if on_base "$ref"; then
    say "skipped $name: its changes are already on $base"
    continue
  fi
  labels+=("$name")
  refs+=("$ref")
done < <(git for-each-ref --format='%(refname)' "refs/remotes/$remote/")

# Prints the files a merge of <a> and <b> conflicts in, on one line. Returns 0
# for a clean merge, 1 for a conflict, and 2 when git cannot merge them.
conflicting_files() { # <a> <b>
  local out status
  out=$(git merge-tree --write-tree --name-only --no-messages "$1" "$2" 2>/dev/null)
  status=$?
  ((status == 0)) && return 0
  ((status == 1)) || return 2
  sed '1d; /^$/d' <<<"$out" | sort -u | tr '\n' ' ' | sed 's/ $//'
  return 1
}

count=${#refs[@]}
echo "Checked $count item(s) against $remote/$base and each other:"
for ((i = 0; i < count; i++)); do
  echo "  ${labels[i]}"
done

main_conflict=()
peers=()
partners=()
for ((i = 0; i < count; i++)); do
  main_conflict[i]=0
  peers[i]=0
  partners[i]=
done

echo
echo "Conflicts:"
found=0
report() { # <i> <j|base> <status> <files>
  local other
  if [[ $2 == base ]]; then other=$base; else other=${labels[$2]}; fi
  if (($3 == 1)); then
    echo "  ${labels[$1]} <-> $other: $4"
  else
    echo "  ${labels[$1]} <-> $other: git could not merge them"
  fi
  found=1
}
for ((i = 0; i < count; i++)); do
  files=$(conflicting_files "$base_ref" "${refs[i]}")
  status=$?
  if ((status != 0)); then
    report "$i" base "$status" "$files"
    main_conflict[i]=1
  fi
done
for ((i = 0; i < count; i++)); do
  for ((j = i + 1; j < count; j++)); do
    files=$(conflicting_files "${refs[i]}" "${refs[j]}")
    status=$?
    ((status == 0)) && continue
    report "$i" "$j" "$status" "$files"
    # One that conflicts with main is rebased first anyway, so it holds up
    # no other.
    ((main_conflict[i] || main_conflict[j])) && continue
    peers[i]=$((peers[i] + 1))
    peers[j]=$((peers[j] + 1))
    partners[i]="${partners[i]:+${partners[i]}, }${labels[j]}"
    partners[j]="${partners[j]:+${partners[j]}, }${labels[i]}"
  done
done
((found)) || echo "  none"

# Conflict-free items first, then by how many others each conflicts with, and
# the ones that conflict with main last; ties keep the order above. A conflict
# with an item that conflicts with main does not count.
echo
echo "Merge order:"
position=0
while read -r _ _ i; do
  [[ -n $i ]] || continue
  position=$((position + 1))
  if ((main_conflict[i])); then
    note="conflicts with $base: rebase it first"
  elif ((peers[i] > 0)); then
    note="conflicts with ${partners[i]}: rebase it after the earlier one merges"
  else
    note="merges cleanly"
  fi
  echo "  $position. ${labels[i]}: $note"
done < <(for ((i = 0; i < count; i++)); do
  echo "${main_conflict[i]} ${peers[i]} $i"
done | sort -n -k1,1 -k2,2 -k3,3)

exit 0
