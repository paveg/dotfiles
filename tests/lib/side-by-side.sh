#!/usr/bin/env bash
# Run every command at once, each with its output in a log of its own, then
# print each log whole, in the order given, under a line with the command, its
# exit status and its wall time, and exit 1 when any command failed. For a CI
# step whose checks share nothing but the Nix store; on GitHub Actions a passing
# log is a collapsed group and a failing one an error annotation and open text.
# Each command is one string for bash -c, so it can set variables first.
# While they run, each line a command prints is also printed as it comes, after
# the command's number ([1], [2], ...): a step killed outright, by a SIGKILL no
# trap sees, still shows what each command printed. On GitHub Actions that live
# copy is a collapsed group of its own.
# --time-limit <seconds>: a command still running after that long is killed
# with its whole process tree and reads TIMED OUT, and every log prints as
# usual, so a hang ends well before the job's timeout.
# On SIGINT or SIGTERM the commands still running are killed the same way:
# TERM to each process of their trees, then KILL to what is left after 2 s.
# TERM, not the signal received, because every background job of a
# non-interactive shell ignores SIGINT. Every log then prints, the last
# $tail_lines lines of a longer one, the killed ones as CANCELLED, and the
# helper exits 130 or 143. A runner signals the step's shell alone, so a CI
# step runs the helper with exec.
# Usage: bash tests/lib/side-by-side.sh [--time-limit <seconds>] 'DOTFILES_HOST=work-mac tests/packages.sh' tests/ghtkn.sh ...
set -uo pipefail

usage() {
  echo "usage: $0 [--time-limit <seconds>] <command>..." >&2
  exit 2
}
limit=0
number='^[1-9][0-9]*$'
while (($# > 0)); do
  case $1 in
  --time-limit)
    (($# >= 2)) && [[ $2 =~ $number ]] || usage
    limit=$2
    shift 2
    ;;
  --)
    shift
    break
    ;;
  -*) usage ;;
  *) break ;;
  esac
done
(($# > 0)) || usage
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# A cancelled step has seconds before the runner's SIGKILL, so a longer log
# prints its end alone; the live copy has the rest.
tail_lines=1000
open='' close='' error=''
if [[ ${GITHUB_ACTIONS-} == true ]]; then
  open='::group::' close='::endgroup::' error='::error::'
fi
commands=("$@")
count=$#
pids=() state=()
for ((i = 0; i < count; i++)); do state[i]=unstarted; done
cancelled='' live_open=1 started=$SECONDS

# Every pid of the trees under <pid>..., into tree_pids, each stopped before its
# children are read so that none forks meanwhile.
collect() { # <pid>
  local child
  kill -STOP "$1" 2>/dev/null || return 0
  tree_pids+=("$1")
  for child in $(pgrep -P "$1"); do
    collect "$child"
  done
}

alive() { # <pid>...: succeeds while one is a process and not a zombie
  local pid stat
  for pid; do
    stat=$(ps -o stat= -p "$pid" 2>/dev/null) && [[ $stat != Z* ]] && return 0
  done
  return 1
}

kill_trees() { # <pid>...
  local pid n
  tree_pids=()
  for pid; do collect "$pid"; done
  ((${#tree_pids[@]} > 0)) || return 0
  kill -TERM "${tree_pids[@]}" 2>/dev/null
  kill -CONT "${tree_pids[@]}" 2>/dev/null
  for ((n = 0; n < 20; n++)); do
    alive "${tree_pids[@]}" || break
    sleep 0.1
  done
  kill -KILL "${tree_pids[@]}" 2>/dev/null
  wait "$@" 2>/dev/null
}

print_log() { # <file>
  local lines
  [[ -f $1 ]] || return 0
  if [[ -n $cancelled ]]; then
    lines=$(wc -l <"$1")
    if ((lines > tail_lines)); then
      echo "(the first $((lines - tail_lines)) of $((lines)) lines are left out; the live copy above has them)"
      tail -n "$tail_lines" "$1"
      return 0
    fi
  fi
  cat "$1"
}

report() {
  local i status seconds line failed=0 summary=''
  if ((live_open)); then
    live_open=0
    [[ -z $close ]] || echo "$close"
  fi
  for ((i = 0; i < count; i++)); do
    status='' seconds=$((SECONDS - started))
    [[ -s $work_dir/$i.status ]] && read -r status seconds <"$work_dir/$i.status"
    if [[ $status == 0 ]]; then
      line="passed in ${seconds}s: ${commands[i]}"
      echo "$open$line"
      print_log "$work_dir/$i.log"
      [[ -z $close ]] || echo "$close"
    else
      failed=1
      if [[ -n $status ]]; then
        line="FAILED (exit $status) in ${seconds}s: ${commands[i]}"
      elif [[ ${state[i]} == timeout ]]; then
        line="TIMED OUT after ${seconds}s (--time-limit $limit), killed: ${commands[i]}"
      elif [[ ${state[i]} == cancelled ]]; then
        line="CANCELLED by $cancelled after ${seconds}s, still running, killed: ${commands[i]}"
      elif [[ ${state[i]} == unstarted ]]; then
        line="NOT STARTED, cancelled by $cancelled: ${commands[i]}"
      else
        line="KILLED, no exit status, after ${seconds}s: ${commands[i]}"
      fi
      echo "$error$line"
      print_log "$work_dir/$i.log"
    fi
    summary="$summary  $line"$'\n'
  done
  echo "side by side, $count commands in $((SECONDS - started))s${cancelled:+, cancelled by $cancelled}:"
  printf '%s' "$summary"
  return "$failed"
}

on_signal() { # <name> <status>
  local i live=()
  trap '' INT TERM
  cancelled=$1
  for ((i = 0; i < count; i++)); do
    if [[ ${state[i]} == run ]]; then
      state[i]=cancelled
      live+=("${pids[i]}")
    fi
  done
  ((${#live[@]} == 0)) || kill_trees "${live[@]}"
  report
  exit "$2"
}
trap 'on_signal SIGINT 130' INT
trap 'on_signal SIGTERM 143' TERM

echo "${open}live output of the $count commands, each line after its command's number; each log follows whole below"
for ((i = 0; i < count; i++)); do
  echo "[$((i + 1))] is: ${commands[i]}"
done
for ((i = 0; i < count; i++)); do
  (
    start=$SECONDS
    bash -c "${commands[i]}" 2>&1 </dev/null | tee "$work_dir/$i.log" |
      awk -v prefix="[$((i + 1))] " '{ print prefix $0; fflush() }'
    echo "${PIPESTATUS[0]} $((SECONDS - start))" >"$work_dir/$i.status"
  ) &
  pids[i]=$!
  state[i]=run
done

running=$count
while ((running > 0)); do
  for ((i = 0; i < count; i++)); do
    [[ ${state[i]} == run ]] || continue
    if [[ -s $work_dir/$i.status ]] || ! kill -0 "${pids[i]}" 2>/dev/null; then
      state[i]=finished
    elif ((limit > 0 && SECONDS - started >= limit)); then
      kill_trees "${pids[i]}"
      state[i]=timeout
    else
      continue
    fi
    running=$((running - 1))
  done
  ((running == 0)) || sleep 0.2
done
wait
report
