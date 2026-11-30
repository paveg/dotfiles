#!/usr/bin/env bash
# Check the job graph of .github/workflows/ci.yml and the two scripts it
# decides with: the plan step, run in throwaway repositories, and the gate of
# ci-passed, run on job results and plan outputs.
# The graph: every job but ci-passed is in ci-passed's needs, and ci-passed
# runs always(); every other job needs the plan alone and skips at job level on
# `needs.plan.outputs.<area> == 'true'`, with <area> its entry in the gate's
# AREAS and a plan output; every macOS job's area is darwin.
# The plan: a push, a nightly run and a manual run run every area, and so does
# a pull request that changes the decision script, tests/lib, a workflow or
# the flake, even when the decision says otherwise; otherwise each area is what
# tests/workflow-changed.sh says for it; nightly is true on the nightly run
# alone; every output prints once, as true or false; and a decision that fails
# or prints anything else fails the plan.
# The gate: it passes when every job passed, or was skipped while the plan's
# output for its area was 'false'; it fails when the plan failed or was
# cancelled, when a skipped job's area is 'true', empty, missing or anything
# but the literal 'false', when a job failed or was cancelled, and when a job
# has no area; it prints each job's result and the plan output it compared.
# Usage: tests/ci-plan.sh [ci.yml]   (default: .github/workflows/ci.yml)
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
ci=${1:-$repo_dir/.github/workflows/ci.yml}
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
fixture_git() { git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"; }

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

is() { # <name> <want> <got>
  if [[ $3 == "$2" ]]; then ok "$1"; else fail "$1" "want '$2', got '$3'"; fi
}

# The jobs of the workflow, in order.
jobs=$(awk '/^jobs:/ { on = 1; next } on && /^[^[:space:]]/ { on = 0 }
  on && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { sub(/^  /, ""); sub(/:.*/, ""); print }' "$ci")

# The value of the job-level <key> of <job>.
job_key() { # <job> <key>
  awk -v job="$1" -v key="$2" '
    /^jobs:/ { on = 1; next } on && /^[^[:space:]]/ { on = 0 }
    on && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { cur = $0; sub(/^  /, "", cur); sub(/:.*/, "", cur); next }
    on && cur == job && index($0, "    " key ":") == 1 {
      value = substr($0, length(key) + 6); sub(/^[[:space:]]+/, "", value); print value; exit
    }' "$ci"
}

# The literal block scalar (<key>: |) in <job>, de-indented.
block() { # <job> <key>
  awk -v job="$1" -v key="$2" '
    function indent(s) { match(s, /^ */); return RLENGTH }
    /^jobs:/ { on = 1; next } on && /^[^[:space:]]/ { on = 0 }
    on && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { cur = $0; sub(/^  /, "", cur); sub(/:.*/, "", cur); inside = 0; next }
    inside {
      if ($0 ~ /^[[:space:]]*$/) { print ""; next }
      if (indent($0) <= base) { inside = 0; done = 1; next }
      if (strip < 0) strip = indent($0)
      print substr($0, strip + 1); next
    }
    on && cur == job && !done && $0 ~ ("^ +" key ": [|]$") { inside = 1; base = indent($0); strip = -1 }
  ' "$ci"
}

# The plan job's outputs, one "<name> <value>" per line.
plan_outputs=$(awk '/^jobs:/ { on = 1; next } on && /^[^[:space:]]/ { on = 0 }
  on && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { cur = $0; sub(/^  /, "", cur); sub(/:.*/, "", cur); out = 0; next }
  on && cur == "plan" && /^    outputs:/ { out = 1; next }
  out && /^      [A-Za-z0-9_-]+:/ { line = $0; sub(/^ +/, "", line); sub(/:[[:space:]]*/, " ", line); print line; next }
  out && !/^      / { out = 0 }' "$ci")
output_names=$(cut -d' ' -f1 <<<"$plan_outputs" | sort | tr '\n' ' ')
output_names=${output_names% }

areas=$(block ci-passed AREAS)
area_of() { awk -v job="$1" '$1 == job { print $2 }' <<<"$areas"; }
gate_needs=$(job_key ci-passed needs | tr -d '[]' | tr ',' ' ' | xargs)

# The graph.
missing='' extra=''
for job in $jobs; do
  [[ $job == ci-passed || " $gate_needs " == *" $job "* ]] || missing="$missing $job"
done
for job in $gate_needs; do
  [[ $'\n'"$jobs"$'\n' == *$'\n'"$job"$'\n'* ]] || extra="$extra $job"
done
if [[ -n $jobs && -z $missing$extra ]]; then
  ok gate-needs-every-job
else
  fail gate-needs-every-job "jobs ci-passed does not need:${missing:- none}; needed jobs that do not exist:${extra:- none}"
fi
is gate-runs-always 'always()' "$(job_key ci-passed if)"

wrong_needs='' wrong_if='' wrong_macos=''
for job in $jobs; do
  [[ $job == plan || $job == ci-passed ]] && continue
  needs=$(job_key "$job" needs)
  [[ $needs == '[plan]' || $needs == plan ]] || wrong_needs="$wrong_needs $job(${needs:-none})"
  area=$(area_of "$job")
  cond=$(job_key "$job" if)
  if [[ -z $area || " $output_names " != *" $area "* || $cond != "needs.plan.outputs.$area == 'true'" ]]; then
    wrong_if="$wrong_if $job(area '${area}', if: '${cond}')"
  fi
  [[ $(job_key "$job" runs-on) == *macos* && $area != darwin ]] && wrong_macos="$wrong_macos $job($area)"
done
[[ -z $(job_key plan needs) ]] || wrong_needs="$wrong_needs plan($(job_key plan needs))"
if [[ -z $wrong_needs ]]; then ok needs-plan-only; else fail needs-plan-only "a job that needs more or less than the plan:$wrong_needs"; fi
if [[ -z $wrong_if ]]; then
  ok skip-names-area
else
  fail skip-names-area "a job whose if: is not needs.plan.outputs.<area> == 'true' for its AREAS entry, a plan output:$wrong_if"
fi
if [[ -z $wrong_macos ]]; then ok macos-jobs-on-darwin; else fail macos-jobs-on-darwin "a macOS job whose area is not darwin:$wrong_macos"; fi
wrong_outputs=$(awk '{ value = $0; sub(/^[^ ]+ /, "", value) } value != "${{ steps.areas.outputs." $1 " }}"' <<<"$plan_outputs")
if [[ -n $plan_outputs && -z $wrong_outputs ]]; then
  ok plan-outputs-from-step
else
  fail plan-outputs-from-step "a plan output that is not the areas step's output of its name: ${wrong_outputs:-no outputs}"
fi

# The gate, on a copy of what GitHub passes it: toJSON(needs).
block ci-passed run >"$work_dir/gate.sh"
base=$(jq -nc --arg jobs "$gate_needs" --arg outputs "$output_names" '
  ($outputs | split(" ") | map({key: ., value: "true"}) | from_entries) as $o
  | [$jobs | split(" ")[] | {key: ., value: {result: "success", outputs: {}}}] | from_entries
  | .plan.outputs = $o')
skip_all='with_entries(if .key == "plan" then . else .value.result = "skipped" end)'
gate() { # <jq filter>: prints the gate's output, then its exit status
  local needs out status
  needs=$(jq -c "$1" <<<"$base") || return
  out=$(env NEEDS="$needs" AREAS="$areas" bash -e "$work_dir/gate.sh" 2>&1)
  status=$?
  printf '%s\nexit %s\n' "$out" "$status"
}
gate_case() { # <name> <pass|fail> <jq filter>
  local out got
  out=$(gate "$3")
  if [[ $out == *$'\n'"exit 0" ]]; then got=pass; else got=fail; fi
  if [[ $got == "$2" ]]; then ok "$1"; else fail "$1" "want $2, got $got: $(tail -n 4 <<<"$out" | tr '\n' '|')"; fi
}
gate_case gate-all-passed pass .
gate_case gate-skipped-by-plan pass '.plan.outputs.spec = "false" | .spec.result = "skipped"'
gate_case gate-plan-failed fail ".plan.result = \"failure\" | .plan.outputs |= map_values(\"false\") | $skip_all"
gate_case gate-plan-cancelled fail ".plan.result = \"cancelled\" | .plan.outputs |= map_values(\"false\") | $skip_all"
gate_case gate-plan-no-outputs fail ".plan.result = \"failure\" | .plan.outputs = {} | $skip_all"
gate_case gate-plan-empty fail '.plan.outputs.spec = "" | .spec.result = "skipped"'
gate_case gate-plan-missing fail 'del(.plan.outputs.spec) | .spec.result = "skipped"'
gate_case gate-plan-not-literal fail '.plan.outputs.spec = "False" | .spec.result = "skipped"'
gate_case gate-skipped-while-true fail '.spec.result = "skipped"'
gate_case gate-job-failed fail '.agents.result = "failure"'
gate_case gate-job-cancelled fail '.wsl.result = "cancelled"'
gate_case gate-job-without-area fail '.extra = {result: "success", outputs: {}}'

out=$(gate '.plan.outputs.spec = "false" | .spec.result = "skipped"')
unprinted=''
grep -qx 'plan: success' <<<"$out" || unprinted="$unprinted plan"
for job in $gate_needs; do
  [[ $job == plan ]] && continue
  grep -q "^$job: success; plan $(area_of "$job"): \"true\"; " <<<"$out" || [[ $job == spec ]] || unprinted="$unprinted $job"
done
grep -q '^spec: skipped; plan spec: "false"; ' <<<"$out" || unprinted="$unprinted spec"
if [[ -z $unprinted ]]; then
  ok gate-prints-what-it-compared
else
  fail gate-prints-what-it-compared "no line with the result and the plan output it compared for:$unprinted"
fi

# The plan, in a repository whose decision script is a stub that prints
# $STUB_DECISION (default changed=false) and exits $STUB_STATUS, and in one
# with the real script and helper.
block plan run >"$work_dir/plan.sh"
make_fixture() { # <dir> real|stub
  fixture_git init -q -b main "$1"
  mkdir -p "$1/tests/lib" "$1/home"
  if [[ $2 == real ]]; then
    cp "$repo_dir/tests/workflow-changed.sh" "$1/tests/"
    cp "$repo_dir"/tests/lib/*.sh "$1/tests/lib/"
  else
    # shellcheck disable=SC2016 # the stub's own expansions
    printf '%s\n' '#!/usr/bin/env bash' 'echo "${STUB_DECISION-changed=false}"' 'exit "${STUB_STATUS:-0}"' >"$1/tests/workflow-changed.sh"
    echo kept >"$1/tests/lib/kept.sh"
    chmod +x "$1/tests/workflow-changed.sh"
  fi
  echo base >"$1/README.md"
  echo kept >"$1/home/kept"
  fixture_git -C "$1" add -A
  fixture_git -C "$1" commit -qm base
  fixture_git -C "$1" update-ref refs/remotes/origin/main main
}
make_fixture "$work_dir/stub" stub
make_fixture "$work_dir/real" real

# The outputs the plan writes on <event> with HEAD at main plus a change to
# each <path>, sorted and on one line, or "exit <status>" when it fails.
plan() { # <dir> <event> <path>... (env STUB_* passes through)
  local dir=$1 event=$2 path status
  shift 2
  fixture_git -C "$dir" checkout -qf -B case main
  for path; do
    mkdir -p "$(dirname "$dir/$path")"
    echo '# case' >>"$dir/$path"
  done
  fixture_git -C "$dir" add -A
  fixture_git -C "$dir" commit -qm case --allow-empty
  : >"$work_dir/output"
  (cd "$dir" && env EVENT_NAME="$event" BASE=main GITHUB_OUTPUT="$work_dir/output" bash -e "$work_dir/plan.sh") >/dev/null 2>&1
  status=$?
  if ((status != 0)); then
    echo "exit $status"
  else
    sort "$work_dir/output" | tr '\n' ' ' | sed 's/ $//'
  fi
}
# The outputs with each <name> true and every other false, repo always true.
want() { # <name>...
  local name line=''
  for name in $output_names; do
    if [[ $name == repo || " $* " == *" $name "* ]]; then line="$line $name=true"; else line="$line $name=false"; fi
  done
  echo "${line# }"
}
every=(shell hooks agents nix spec bootstrap darwin)

is plan-push-runs-every-area "$(want "${every[@]}")" "$(plan "$work_dir/stub" push)"
is plan-manual-runs-every-area "$(want "${every[@]}")" "$(plan "$work_dir/stub" workflow_dispatch)"
is plan-nightly-runs-every-area "$(want "${every[@]}" nightly)" "$(plan "$work_dir/stub" schedule)"
is plan-pr-follows-the-decision "$(want)" "$(plan "$work_dir/stub" pull_request README.md)"
is plan-pr-follows-a-true-decision "$(want "${every[@]}")" "$(STUB_DECISION=changed=true plan "$work_dir/stub" pull_request README.md)"
wrong=''
for path in tests/workflow-changed.sh tests/lib/kept.sh .github/workflows/case.yml flake.nix flake.lock; do
  got=$(plan "$work_dir/stub" pull_request "$path")
  [[ $got == "$(want "${every[@]}")" ]] || wrong="$wrong $path($got)"
done
if [[ -z $wrong ]]; then ok plan-guard-runs-every-area; else fail plan-guard-runs-every-area "a change that does not run every area:$wrong"; fi
is plan-fails-on-a-bad-decision 'exit non-zero' "$(STUB_DECISION=maybe plan "$work_dir/stub" pull_request README.md | sed -E 's/^exit [1-9][0-9]*$/exit non-zero/')"
is plan-fails-on-a-failed-decision 'exit non-zero' "$(STUB_STATUS=1 plan "$work_dir/stub" pull_request README.md | sed -E 's/^exit [1-9][0-9]*$/exit non-zero/')"

# The real decision, an area at a time: what reaches the macOS jobs (darwin).
is plan-areas-docs-only "$(want)" "$(plan "$work_dir/real" pull_request README.md docs/adr/case.md)"
is plan-areas-spec "$(want spec)" "$(plan "$work_dir/real" pull_request spec/case.tla)"
is plan-areas-design-doc "$(want nix)" "$(plan "$work_dir/real" pull_request docs/design.md)"
is plan-areas-bootstrap "$(want bootstrap darwin)" "$(plan "$work_dir/real" pull_request scripts/bootstrap.sh)"
is plan-areas-home "$(want shell agents nix darwin)" "$(plan "$work_dir/real" pull_request home/case)"
is plan-areas-hooks "$(want shell hooks agents nix darwin)" "$(plan "$work_dir/real" pull_request home/.claude/hooks/case)"

echo "summary: $checks checks, $failures failed"
((failures == 0))
