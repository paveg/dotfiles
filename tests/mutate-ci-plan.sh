#!/usr/bin/env bash
# Break one rule of .github/workflows/ci.yml's job graph, plan step or gate at a
# time; tests/ci-plan.sh must turn the checks named with it red.
# SC2016: each mutation target is literal source text, not an expansion.
# shellcheck disable=SC2016
set -euo pipefail
repo_dir=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

# A copy of ci.yml with each <old> <new> pair applied in turn.
run_mutant() { # <dir> <check>... <old> <new> [<old> <new>]...
  local dir=$1 checks=$2 out
  shift 2
  cp "$repo_dir/.github/workflows/ci.yml" "$dir/ci.yml"
  while (($# >= 2)); do
    mutate_apply "$dir/ci.yml" "$1" "$2" || return
    shift 2
  done
  out=$(bash "$repo_dir/tests/ci-plan.sh" "$dir/ci.yml" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

run_unmutated() { # <dir>
  cp "$repo_dir/.github/workflows/ci.yml" "$1/ci.yml"
  bash "$repo_dir/tests/ci-plan.sh" "$1/ci.yml" >/dev/null 2>&1
}

# The fixtures of tests/ci-plan.sh name paths under these directories.
mutate_inputs tests .github/workflows home docs spec scripts flake.nix flake.lock
mutate_baseline 'ci.yml as committed' bash "$repo_dir/tests/ci-plan.sh"
# A copy the test cannot run would count every mutant as caught.
clean_mutant 'an unmutated copy passes its checks' run_unmutated

# The graph.
mutant 'a job is left out of the gate' run_mutant gate-needs-every-job \
  'spec, bootstrap, nightly-range]' 'spec, bootstrap]'
# A failing job the gate does not need, its key spelled as actionlint accepts
# but a line-by-line reader would miss.
for key in '  sneaky: # added' '  "sneaky":' '  sneaky: &a'; do
  mutant "a failing job written '${key#  }' is left out of the gate" run_mutant gate-needs-every-job \
    '  ci-passed:
    if: always()' "$key
    needs: [plan]
    if: needs.plan.outputs.repo == 'true'
    runs-on: ubuntu-latest
    steps:
      - run: exit 1

  ci-passed:
    if: always()"
done
mutant 'the gate runs only when every job passed' run_mutant gate-runs-always '    if: always()' '    if: success()'
mutant 'a job needs another job besides the plan' run_mutant needs-plan-only \
  '  macos-nix:
    needs: [plan]' '  macos-nix:
    needs: [plan, macos-stock]'
mutant 'a job runs unless its area is false' run_mutant skip-names-area \
  "if: needs.plan.outputs.spec == 'true'" "if: needs.plan.outputs.spec != 'false'"
mutant 'a job runs on every plan' run_mutant skip-names-area \
  "    if: needs.plan.outputs.bootstrap == 'true'
" ''
mutant 'a job skips on the output of an area other than its own' run_mutant skip-names-area \
  "  wsl:
    needs: [plan]
    if: needs.plan.outputs.nix == 'true'" "  wsl:
    needs: [plan]
    if: needs.plan.outputs.shell == 'true'"
mutant 'a macOS job follows the nix area' run_mutant macos-jobs-on-darwin \
  '            macos-nix darwin' '            macos-nix nix' \
  "  macos-nix:
    needs: [plan]
    if: needs.plan.outputs.darwin == 'true'" "  macos-nix:
    needs: [plan]
    if: needs.plan.outputs.nix == 'true'"
mutant 'a plan output reads another area of the step' run_mutant plan-outputs-from-step \
  'darwin: ${{ steps.areas.outputs.darwin }}' 'darwin: ${{ steps.areas.outputs.nix }}'

# The gate.
mutant 'the gate ignores a failed plan' run_mutant 'gate-plan-failed gate-plan-cancelled' \
  '[ "$plan" = success ] || status=1' ':'
mutant 'the gate accepts a skipped job unless its area is true' run_mutant \
  'gate-plan-empty gate-plan-missing gate-plan-not-literal' \
  "[ \"\$value\" = '\"false\"' ]" "[ \"\$value\" != '\"true\"' ]"
mutant 'the gate accepts every skipped job' run_mutant 'gate-skipped-while-true gate-plan-empty gate-plan-missing' \
  "elif [ \"\$result\" = skipped ] && [ \"\$value\" = '\"false\"' ]; then" 'elif [ "$result" = skipped ]; then'
mutant 'the gate accepts a cancelled job' run_mutant gate-job-cancelled \
  'if [ "$result" = success ]; then' 'if [ "$result" = success ] || [ "$result" = cancelled ]; then'
mutant 'the gate accepts a failed job' run_mutant gate-job-failed \
  'if [ "$result" = success ]; then' 'if [ "$result" = success ] || [ "$result" = failure ]; then'
mutant 'the gate passes a job with no area' run_mutant gate-job-without-area \
  'AREAS names no area for it"
              status=1' 'AREAS names no area for it"'
mutant 'the gate always exits 0' run_mutant 'gate-plan-failed gate-job-failed gate-skipped-while-true' \
  'exit "$status"' 'exit 0'
mutant 'the gate prints only its verdicts' run_mutant gate-prints-what-it-compared \
  'echo "$job: $result; plan $area: $value; $verdict"' 'echo "$job: $verdict"'

# The plan.
mutant 'a push, a nightly run and a manual run run only the changed areas' run_mutant \
  'plan-push-runs-every-area plan-manual-runs-every-area plan-nightly-runs-every-area' \
  'if [ "$EVENT_NAME" != pull_request ]; then' 'if false; then'
for path in tests/workflow-changed.sh tests/lib .github/workflows 'flake.nix flake.lock'; do
  mutant "the guard leaves out $path" run_mutant plan-guard-runs-every-area \
    '-- tests/workflow-changed.sh tests/lib .github/workflows flake.nix flake.lock' \
    "-- $(sed "s#$path##; s/  */ /g; s/ *\$//" <<<'tests/workflow-changed.sh tests/lib .github/workflows flake.nix flake.lock')"
done
mutant 'nightly-range runs on every event' run_mutant 'plan-push-runs-every-area plan-pr-follows-the-decision' \
  'if [ "$EVENT_NAME" = schedule ]; then echo nightly=true; else echo nightly=false; fi' 'echo nightly=true'
mutant 'a decision that prints something else skips the area' run_mutant plan-fails-on-a-bad-decision \
  '                exit 1
                ;;' '                echo "$area=false"
                ;;'
mutant 'a failed decision skips the area' run_mutant plan-fails-on-a-failed-decision \
  'tests/workflow-changed.sh "$area")' 'tests/workflow-changed.sh "$area" || true)'
mutant 'the plan leaves out an area' run_mutant 'plan-push-runs-every-area plan-areas-bootstrap' \
  'for area in shell hooks agents nix spec bootstrap darwin; do' 'for area in shell hooks agents nix spec bootstrap; do'
mutant 'every area follows the decision for one area' run_mutant 'plan-areas-spec plan-areas-bootstrap plan-areas-hooks' \
  'tests/workflow-changed.sh "$area")' 'tests/workflow-changed.sh shell)'

mutate_finish
