#!/usr/bin/env bash
# Break one behaviour of tests/lib/side-by-side.sh at a time; each must turn the
# check of tests/side-by-side.sh named with it red, and every check of that test
# is named by one.
# SC2016: each mutation target is literal source text, not an expansion.
# shellcheck disable=SC2016
set -euo pipefail
repo_dir=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

run_mutant() { # <dir> <old> <new> <check>...
  local copy=$1/side-by-side.sh out
  cp "$repo_dir/tests/lib/side-by-side.sh" "$copy"
  mutate_apply "$copy" "$2" "$3" || return
  out=$(bash "$repo_dir/tests/side-by-side.sh" "$copy" 2>&1) || true
  mutate_has_summary "$out" && mutate_checks_failed "$out" "${@:4}"
}

run_unmutated() { # <dir>
  cp "$repo_dir/tests/lib/side-by-side.sh" "$1/side-by-side.sh"
  bash "$repo_dir/tests/side-by-side.sh" "$1/side-by-side.sh" >/dev/null 2>&1
}

expect_caught() { # <description> <old> <new> <check>...
  mutant "$1" run_mutant "${@:2}"
}

mutate_inputs tests/lib/ tests/side-by-side.sh tests/mutate-side-by-side.sh
mutate_baseline 'the helper as committed' bash "$repo_dir/tests/side-by-side.sh"
# A copy the test cannot run would count every mutant as caught.
clean_mutant 'an unmutated copy passes its tests' run_unmutated

# Statuses and logs.
expect_caught 'a failed command passes the run' '  return "$failed"' '  return 0' pass-and-fail both-fail time-limit
expect_caught "the exit status read is tee's" '"${PIPESTATUS[0]} $((SECONDS - start))"' '"${PIPESTATUS[1]} $((SECONDS - start))"' \
  pass-and-fail both-fail
expect_caught 'the report stops at the first failure' '    summary="$summary  $line"$'"'\\n'"'
  done' '    summary="$summary  $line"$'"'\\n'"'
    ((failed == 0)) || break
  done' both-fail
expect_caught 'a failed log is not printed' '      echo "$error$line"
      print_log "$work_dir/$i.log"' '      echo "$error$line"' pass-and-fail both-fail time-limit
expect_caught 'every log is cut to its end' '  if [[ -n $cancelled ]]; then' '  if true; then' whole-log
expect_caught 'a cancelled run prints a long log whole' '    if ((lines > tail_lines)); then' '    if false; then' cancel-tail

# The time limit.
expect_caught 'the time limit is ignored' '    elif ((limit > 0 && SECONDS - started >= limit)); then' '    elif false; then' time-limit
expect_caught 'a killed command keeps its children' '  for child in $(pgrep -P "$1"); do' '  for child in; do' time-limit sigterm sigint
expect_caught 'a command that ignores TERM is not killed' '  kill -KILL "${tree_pids[@]}" 2>/dev/null' '  :' sigterm sigint

# Signals.
expect_caught 'SIGTERM is not trapped' "trap 'on_signal SIGTERM 143' TERM" ':' sigterm
expect_caught 'SIGINT is not trapped' "trap 'on_signal SIGINT 130' INT" ':' sigint
expect_caught 'a cancel leaves the commands running' '  ((${#live[@]} == 0)) || kill_trees "${live[@]}"' '  :' sigterm sigint
expect_caught 'a cancel prints no log' '  report
  exit "$2"' '  exit "$2"' sigterm sigint cancel-tail
expect_caught 'a cancel exits 0' '  exit "$2"' '  exit 0' sigterm sigint

# The live copy and the groups.
expect_caught 'nothing prints while the commands run' ' | tee "$work_dir/$i.log" |
      awk -v prefix="[$((i + 1))] " '"'"'{ print prefix $0; fflush() }'"'" ' >"$work_dir/$i.log"' sigkill-live
expect_caught 'the live group stays open before the logs' '    [[ -z $close ]] || echo "$close"
  fi' '  fi' actions-groups

# Arguments.
expect_caught 'a call without commands is run' '(($# > 0)) || usage' ':' usage
expect_caught 'any time limit is taken' '[[ $2 =~ $number ]] || usage' 'true || usage' usage-limit
mutate_finish
