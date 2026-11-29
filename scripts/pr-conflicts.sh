#!/usr/bin/env bash
# Report which open pull requests conflict with their base branch, or with each
# other when squash-merged one after the other, and an order to merge them in
# that avoids the conflicts: run it before setting several to auto-merge.
# A squash merge of pull request X onto a base whose tree is now T is modelled
# as GitHub makes it, a new commit of the tree that
#   git merge-tree --write-tree --merge-base=$(git merge-base <base> X) T X
# prints. Each pull request is merged onto its base alone, then each pair with
# the same base in both orders: a pair conflicts in an order only when merging
# the first, then the second, does. The merge order comes from a greedy pass
# that simulates the whole sequence, taking first the one that makes the fewest
# of the rest conflict.
# It asks gh for the open pull requests of the GitHub repository that the
# remote's URL names, then fetches each one's head into
# refs/pr-conflicts/pull/<number> and its base into refs/remotes/<remote>/.
# Every ref under refs/pr-conflicts/ is deleted first, so those refs hold the
# open pull requests of the last run and no others. No branch, tag, index or
# working tree changes.
# Usage: scripts/pr-conflicts.sh [remote]   (default: origin; run in a full clone)
# Exit:  0 always: it reports, it does not gate.
set -uo pipefail

case ${1-} in
-h | --help)
  echo "usage: scripts/pr-conflicts.sh [remote]"
  exit 0
  ;;
esac
remote=${1:-origin}

say() { echo "pr-conflicts: $*"; }

if ! git rev-parse --git-dir >/dev/null 2>&1; then
  say "not in a git repository"
  exit 0
fi
git for-each-ref --format='delete %(refname)' refs/pr-conflicts/ | git update-ref --stdin
if [[ $(git rev-parse --is-shallow-repository) == true ]]; then
  say "this clone is shallow, so git cannot find merge bases and nothing was checked (git fetch --unshallow makes it full)"
  exit 0
fi
if ! url=$(git config --get "remote.$remote.url"); then
  say "no remote named $remote"
  exit 0
fi
# OWNER/REPO from https://host/OWNER/REPO, ssh://git@host/OWNER/REPO or
# git@host:OWNER/REPO, with or without .git.
path=${url%/}
path=${path%.git}
url_form='^[a-z+]+://[^/]+/([^/]+/[^/]+)$'
scp_form='^[^/:]+:([^/]+/[^/]+)$'
if [[ $path =~ $url_form || $path =~ $scp_form ]]; then
  repo=${BASH_REMATCH[1]}
else
  say "cannot tell which GitHub repository $remote is from its URL $url"
  exit 0
fi
if ! prs=$(gh pr list --repo "$repo" --state open --limit 100 \
  --json number,headRefName,baseRefName,isCrossRepository \
  --jq '.[] | "\(.number) \(.baseRefName) \(.isCrossRepository) \(.headRefName)"'); then
  say "gh pr list --repo $repo failed, so nothing was checked"
  exit 0
fi

# Branch names hold no spaces, so the head name, last, is read whole.
numbers=() bases=() labels=() crosses=() refs=() specs=()
while read -r number base cross head; do
  [[ -n $number ]] || continue
  numbers+=("$number")
  bases+=("$base")
  crosses+=("$cross")
  labels+=("#$number $head")
  refs+=("refs/pr-conflicts/pull/$number")
  specs+=("+refs/pull/$number/head:refs/pr-conflicts/pull/$number")
done < <(sort -n <<<"$prs")
count=${#numbers[@]}
if ((count == 0)); then
  say "$repo has no open pull requests"
  exit 0
fi
while read -r base; do
  specs+=("+refs/heads/$base:refs/remotes/$remote/$base")
done < <(printf '%s\n' "${bases[@]}" | sort -u)
if ! git fetch --quiet --no-tags --no-write-fetch-head "$remote" "${specs[@]}"; then
  say "git fetch $remote failed, so nothing was checked"
  exit 0
fi

# Squash-merges commit <ref> onto tree <tree> with <fork> as the merge base and
# prints the tree it gives, then each conflicting path on a line of its own
# (C-quoted only when it holds a control character, quote or backslash).
# Returns 0 for a clean merge, 1 for a conflict, and 2 when git cannot merge.
squash() { # <tree> <fork> <ref>
  git -c core.quotePath=false merge-tree --write-tree --name-only --no-messages \
    --merge-base="$2" "$1" "$3" 2>/dev/null
  case $? in
  0) return 0 ;;
  1) return 1 ;;
  *) return 2 ;;
  esac
}

same_base() { [[ ${bases[$1]} == "${bases[$2]}" ]]; }

# Each one alone onto its base: base_status, the conflicting files, and the
# tree it leaves (merged) on a clean merge. tip is the tree of its base so far.
for ((i = 0; i < count; i++)); do
  base_ref=refs/remotes/$remote/${bases[i]}
  tip[i]=$(git rev-parse --verify -q "$base_ref^{tree}")
  if point=$(git merge-base "$base_ref" "${refs[i]}"); then
    out=$(squash "${tip[i]}" "$point" "${refs[i]}")
    base_status[i]=$?
  else
    out='' base_status[i]=2 # no history in common
  fi
  fork_point[i]=$point
  merged[i]=${out%%$'\n'*}
  base_files[i]=$(sed 1d <<<"$out")
done

# Pairs with the same base that both merge onto it cleanly: pair[i*count+j] is
# the status of j merged after i, and pair_files[i*count+j] its files.
paired() { ((base_status[$1] == 0 && base_status[$2] == 0)) && same_base "$1" "$2"; }
for ((i = 0; i < count; i++)); do
  for ((j = 0; j < count; j++)); do
    ((i != j)) || continue
    paired "$i" "$j" || continue
    out=$(squash "${merged[i]}" "${fork_point[j]}" "${refs[j]}")
    pair[i * count + j]=$?
    pair_files[i * count + j]=$(sed 1d <<<"$out")
  done
done

echo "Checked $count open pull request(s) of $repo on $remote:"
for ((i = 0; i < count; i++)); do
  fork_note=
  [[ ${crosses[i]} == true ]] && fork_note=", from a fork"
  echo "  ${labels[i]}, into ${bases[i]}$fork_note"
done

echo
echo "Conflicts:"
found=0
conflict() { # <heading> <status> <files>
  found=1
  if (($2 == 2)); then
    echo "  $1: git cannot merge them"
  else
    echo "  $1:"
    echo "    ${3//$'\n'/$'\n'    }"
  fi
}
for ((i = 0; i < count; i++)); do
  ((base_status[i] == 0)) || conflict "${labels[i]} with its base ${bases[i]}" "${base_status[i]}" "${base_files[i]}"
done
for ((i = 0; i < count; i++)); do
  for ((j = 0; j < count; j++)); do
    ((i != j)) || continue
    paired "$i" "$j" || continue
    ij=${pair[i * count + j]} ji=${pair[j * count + i]}
    if ((ij && ji && i < j)); then
      conflict "${labels[i]} and ${labels[j]}, in either order" $((ij > ji ? ij : ji)) \
        "$(printf '%s\n%s\n' "${pair_files[i * count + j]}" "${pair_files[j * count + i]}" | sed '/^$/d' | LC_ALL=C sort -u)"
    elif ((ij && !ji)); then
      conflict "${labels[i]}, then ${labels[j]} (the other order merges cleanly)" "$ij" "${pair_files[i * count + j]}"
    fi
  done
done
((found)) || echo "  none"

# The greedy pass: of those that merge cleanly onto their base as it stands
# after the ones before, the first that makes the fewest of the rest conflict.
order=() notes=()
for ((i = 0; i < count; i++)); do placed[i]=0; done
while :; do
  best='' best_score='' best_tree=''
  for ((i = 0; i < count; i++)); do
    ((placed[i] == 0 && base_status[i] == 0)) || continue
    out=$(squash "${tip[i]}" "${fork_point[i]}" "${refs[i]}") || continue
    score=0
    for ((k = 0; k < count; k++)); do
      ((k != i && placed[k] == 0)) && paired "$i" "$k" && ((pair[i * count + k])) && score=$((score + 1))
    done
    if [[ -z $best ]] || ((score < best_score)); then
      best=$i best_score=$score best_tree=$out
    fi
  done
  [[ -n $best ]] || break
  # The earlier ones that conflict if this one merges before them.
  after=
  for ((n = 0; n < ${#order[@]}; n++)); do
    p=${order[n]}
    paired "$p" "$best" && ((pair[best * count + p])) && after="${after:+$after, }${labels[p]}"
  done
  placed[best]=1
  order+=("$best")
  notes+=("merges cleanly${after:+; keep it after $after, which conflicts if this one merges first}")
  for ((k = 0; k < count; k++)); do
    same_base "$k" "$best" && tip[k]=$best_tree
  done
done
# The rest conflict with what merged before them: name the ones they conflict
# with as a pair or, when only those together do, all of them.
for ((i = 0; i < count; i++)); do
  ((placed[i] == 0 && base_status[i] == 0)) || continue
  partners='' earlier=''
  for ((n = 0; n < ${#order[@]}; n++)); do
    p=${order[n]}
    same_base "$p" "$i" || continue
    earlier="${earlier:+$earlier, }${labels[p]}"
    ((pair[p * count + i])) && partners="${partners:+$partners, }${labels[p]}"
  done
  order+=("$i")
  notes+=("conflicts after ${partners:-$earlier}; rebase it then")
done
for ((i = 0; i < count; i++)); do
  ((base_status[i] == 0)) && continue
  order+=("$i")
  if ((base_status[i] == 1)); then
    notes+=("conflicts with its base ${bases[i]}; rebase it on ${bases[i]}")
  else
    notes+=("git cannot merge it into ${bases[i]}")
  fi
done

echo
echo "Merge order:"
for ((n = 0; n < count; n++)); do
  echo "  $((n + 1)). ${labels[order[n]]}: ${notes[n]}"
done

exit 0
