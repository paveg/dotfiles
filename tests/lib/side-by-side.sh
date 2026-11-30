#!/usr/bin/env bash
# Run every command at once, each with its output in a log of its own, then
# print each log whole, in the order given, under a line with the command, its
# exit status and its wall time, and exit 1 when any command failed. For a CI
# step whose checks share nothing but the Nix store; on GitHub Actions a passing
# log is a collapsed group and a failing one an error annotation and open text.
# Each command is one string for bash -c, so it can set variables first.
# Usage: bash tests/lib/side-by-side.sh 'DOTFILES_HOST=work-mac tests/packages.sh' tests/ghtkn.sh ...
set -uo pipefail

if (($# == 0)); then
  echo "usage: $0 <command>..." >&2
  exit 2
fi
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

pids=()
index=0
for command; do
  (
    start=$SECONDS
    bash -c "$command" >"$work_dir/$index.log" 2>&1 </dev/null
    echo "$? $((SECONDS - start))" >"$work_dir/$index.status"
  ) &
  pids+=("$!")
  index=$((index + 1))
done

open='' close='' error=''
if [[ ${GITHUB_ACTIONS-} == true ]]; then
  open='::group::' close='::endgroup::' error='::error::'
fi
failed=0 summary='' index=0
for command; do
  wait "${pids[index]}"
  status=killed seconds='?'
  [[ -s $work_dir/$index.status ]] && read -r status seconds <"$work_dir/$index.status"
  if [[ $status == 0 ]]; then
    line="passed in ${seconds}s: $command"
    echo "$open$line"
    cat "$work_dir/$index.log"
    [[ -z $close ]] || echo "$close"
  else
    failed=1
    line="FAILED (exit $status) in ${seconds}s: $command"
    echo "$error$line"
    cat "$work_dir/$index.log"
  fi
  summary="$summary  $line"$'\n'
  index=$((index + 1))
done
echo "side by side, $# commands in ${SECONDS}s:"
printf '%s' "$summary"
exit "$failed"
