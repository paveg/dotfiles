#!/usr/bin/env bash
# Check that the text each mutant replaces is still in the file it names, on
# every pull request: the mutation runners themselves run only after a merge,
# so a change that moved the text used to show there first. It runs every
# tests/lib/mutate.sh runner, for each host where the mutants depend on it, on
# a copy of the repository whose test scripts pass at once, so nothing is
# built or graded. Not covered: the mutants of the built diagram renderer,
# and a target only a macOS runner declares.
# Usage: tests/mutation-targets.sh [repo-dir]   (needs jq, python3 and zsh)
set -uo pipefail

repo_dir=$(cd "${1:-$(dirname "$0")/..}" && pwd)
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
checks=0
failures=0

# -L: a mutant's copy links the directories it does not change.
cp -RL "$repo_dir" "$work_dir/repo"
for script in "$work_dir"/repo/tests/*.sh; do
  case ${script##*/} in
  mutate*.sh | workflow-changed.sh) ;; # a runner, or a file mutants break
  *) printf '#!/bin/sh\necho "summary: stub"\n' >"$script" ;;
  esac
done

for runner in "$work_dir"/repo/tests/mutate*.sh; do
  grep -q 'lib/mutate\.sh' "$runner" || continue
  name=${runner##*/}
  hosts=wsl
  ! grep -q DOTFILES_HOST "$runner" || hosts='wsl personal-mac work-mac'
  args=()
  [[ $name != mutate-print3d.sh ]] || args=("$work_dir")
  for host in $hosts; do
    checks=$((checks + 1))
    out=$(DOTFILES_HOST=$host bash "$runner" ${args[@]+"${args[@]}"} 2>&1 </dev/null)
    stale=$(grep -B 1 '^mutation target found' <<<"$out")
    if [[ -n $stale ]]; then
      failures=$((failures + 1))
      echo "FAIL: targets-$name-$host: a mutant's text is not in its file exactly once:"
      echo "$stale"
    elif ! tail -n 1 <<<"$out" | grep -qE '^([0-9]+ mutation check|every mutant)'; then
      failures=$((failures + 1))
      echo "FAIL: targets-$name-$host: the runner stopped early: $(tail -n 1 <<<"$out")"
    else
      echo "ok: targets-$name-$host"
    fi
  done
done

echo "summary: $checks checks, $failures failed"
((failures == 0))
