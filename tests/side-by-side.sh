#!/usr/bin/env bash
# Check tests/lib/side-by-side.sh with small commands. Every log must print
# under its command's status line, and the run must fail, when one command
# passes and one fails, when both fail, and when a hang hits --time-limit; and
# when the helper gets SIGTERM or SIGINT, the passing log included, the killed
# ones as CANCELLED, with exit 143 or 130 and no process of a command left, one
# that ignores TERM too. A cancelled run prints a long log's end alone, and an
# ordinary one prints it whole. Each line also prints live, after its command's
# number, so a SIGKILL to the whole process group still leaves it in the
# output. On GitHub Actions the live copy is a group closed before the logs,
# and the call without commands or with a bad --time-limit is refused.
# The helper starts with job control on, so it has a process group of its own,
# and through perl, which sets SIGINT back to its default: a background job of a
# script ignores SIGINT, as does every process below one (each mutant of
# tests/mutate-side-by-side.sh), and bash cannot trap a signal ignored on entry.
# Usage: bash tests/side-by-side.sh [helper]   (a mutant copy may be given)
# SC2016: each condition is a command that check evaluates later.
# shellcheck disable=SC2016
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
helper=${1:-$repo_dir/tests/lib/side-by-side.sh}
work_dir=$(cd "$(mktemp -d)" && pwd -P)
cleanup() {
  local file
  for file in "$work_dir"/*.pid; do
    [[ -s $file ]] && kill -KILL "$(cat "$file")" 2>/dev/null
  done
  rm -rf "$work_dir"
}
trap cleanup EXIT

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

# A command that prints started-<name> and then waits on a child sleep whose
# pid it writes to <name>.pid. With a third argument it ignores TERM, as the
# sleep then does too.
hang() { # <name> [stubborn]
  printf '%secho started-%s; sleep 20 & echo $! >%q; wait\n' "${2:+trap '' TERM; }" "$1" "$work_dir/$1.pid"
}

# Succeeds when the process of every <name>.pid is gone (a zombie counts as
# gone), waiting up to 3 s.
gone() { # <name>...
  local name n stat left
  for ((n = 0; n < 30; n++)); do
    left=
    for name; do
      stat=$(ps -o stat= -p "$(cat "$work_dir/$name.pid" 2>/dev/null)" 2>/dev/null) && [[ $stat != Z* ]] && left=$name
    done
    [[ -z $left ]] && return 0
    sleep 0.1
  done
  return 1
}

# Runs the helper with <arg>... into <name>.out and its exit status into status;
# with a signal, sends it once every <wait-for>.pid is written. A run past 25 s
# is killed whole and reads status=overrun.
run_helper() { # <name> <signal|-> <wait-for,...|-> [<env>=<value>...] -- <arg>...
  local name=$1 signal=$2 waits=$3 envs=() pid n wait_for ready
  shift 3
  while [[ $1 != -- ]]; do envs+=("$1") && shift; done
  shift
  set -m
  env GITHUB_ACTIONS= "${envs[@]}" perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV or die "exec: $!"' bash "$helper" "$@" >"$work_dir/$name.out" 2>&1 &
  pid=$!
  set +m
  if [[ $signal != - ]]; then
    for ((n = 0; n < 100; n++)); do
      ready=1
      for wait_for in ${waits//,/ }; do
        [[ -s $work_dir/$wait_for.pid ]] || ready=
      done
      [[ -n $ready ]] && break
      sleep 0.1
    done
    sleep 0.5
    if [[ $signal == KILL ]]; then
      kill -KILL -- "-$pid" 2>/dev/null
    else
      kill "-$signal" "$pid" 2>/dev/null
    fi
  fi
  for ((n = 0; n < 250; n++)); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -KILL -- "-$pid" 2>/dev/null
    { wait "$pid"; } 2>/dev/null
    status=overrun
  else
    { wait "$pid"; } 2>/dev/null
    status=$?
  fi
  out=$(cat "$work_dir/$name.out")
}

# Succeeds when <out> has exactly <count> lines matching <regex>.
lines() { # <count> <regex>
  [[ $(grep -cE -- "$2" <<<"$out") == "$1" ]]
}

check() { # <name> <condition>... (each a command; all must succeed)
  local name=$1 condition
  shift
  for condition; do
    if ! eval "$condition"; then
      fail "$name" "'$condition' failed; exit $status, output's end:"$'\n'"$(tail -n 30 <<<"$out")"
      return
    fi
  done
  ok "$name"
}

run_helper pass-fail - - -- "seq 1 1500 | sed 's/^/line-/'" 'echo out-b; exit 3'
check pass-and-fail '[[ $status == 1 ]]' "lines 1 '^passed in [0-9]+s: seq 1 1500'" \
  "lines 1 '^FAILED \\(exit 3\\) in [0-9]+s: echo out-b; exit 3\$'" "lines 1 '^out-b\$'" "lines 1 '^side by side, 2 commands'"
check whole-log "lines 1 '^line-1\$'" "lines 1 '^line-1500\$'"

run_helper both-fail - - -- 'echo out-a; exit 1' 'echo out-b; exit 2'
check both-fail '[[ $status == 1 ]]' "lines 1 '^FAILED \\(exit 1\\) in [0-9]+s: echo out-a'" "lines 1 '^out-a\$'" \
  "lines 1 '^FAILED \\(exit 2\\) in [0-9]+s: echo out-b'" "lines 1 '^out-b\$'"

# shellcheck disable=SC2034 # read by a condition of check
start=$SECONDS
run_helper time-limit - - -- --time-limit 2 'echo quick-a' "$(hang b)"
check time-limit '[[ $status == 1 ]]' '((SECONDS - start < 15))' "lines 1 '^passed in [0-9]+s: echo quick-a\$'" "lines 1 '^quick-a\$'" \
  "lines 1 '^TIMED OUT after [0-9]+s \\(--time-limit 2\\), killed: echo started-b'" "lines 1 '^started-b\$'" 'gone b'

for signal in TERM INT; do
  rm -f "$work_dir"/*.pid
  run_helper "$signal" "$signal" a,b,c -- 'echo done-z' "seq 1 1500 | sed 's/^/line-/'; $(hang a)" "$(hang b)" "$(hang c stubborn)"
  [[ $signal == TERM ]] && want=143 name=sigterm || want=130 name=sigint
  check "$name" "[[ \$status == $want ]]" "lines 1 '^passed in [0-9]+s: echo done-z\$'" "lines 1 '^done-z\$'" \
    "lines 3 '^CANCELLED by SIG$signal after [0-9]+s, still running, killed: '" "lines 1 '^started-b\$'" "lines 1 '^started-c\$'" \
    "lines 1 '^side by side, 4 commands in [0-9]+s, cancelled by SIG$signal:\$'" 'gone a b c'
done
check cancel-tail "lines 1 '^\\(the first 501 of 1501 lines are left out; the live copy above has them\\)\$'" \
  "lines 1 '^line-502\$'" "lines 0 '^line-501\$'" "lines 1 '^line-1500\$'"

rm -f "$work_dir"/*.pid
run_helper KILL KILL a,b -- "$(hang a)" "$(hang b)"
check sigkill-live "lines 1 '^\\[1\\] started-a\$'" "lines 1 '^\\[2\\] started-b\$'"

run_helper actions - - GITHUB_ACTIONS=true -- 'echo out-a' 'echo out-b; exit 1'
check actions-groups '[[ $status == 1 ]]' \
  "[[ \$(grep -oE '^::(group|endgroup|error)::' <<<\"\$out\" | tr '\\n' ' ') == '::group:: ::endgroup:: ::group:: ::endgroup:: ::error:: ' ]]" \
  "lines 1 '^\\[1\\] out-a\$'" "lines 1 '^::group::passed in [0-9]+s: echo out-a\$'"

run_helper no-commands - - --
check usage '[[ $status == 2 ]]' "lines 1 '^usage: '"
run_helper bad-limit - - -- --time-limit 0 'echo out-a'
check usage-limit '[[ $status == 2 ]]' "lines 1 '^usage: '"

echo "summary: $checks checks, $failures failed"
((failures == 0))
