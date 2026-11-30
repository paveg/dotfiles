#!/usr/bin/env bash
# Break one condition of the runner selection at a time: of tests/lib/mutate.sh,
# which tests/selection.sh must catch, of the workflow selection in
# tests/workflow-changed.sh and that helper, which tests/workflow-selection.sh
# must catch, and of what a runner declares and of where the workflows run it,
# which tests/mutation-coverage.sh must catch.
# SC2016: each mutation target is literal source text, not an expansion.
# shellcheck disable=SC2016
set -euo pipefail
repo_dir=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

run_selection() { # <dir> <check>... <old> <new>
  local out
  mkdir -p "$1/lib"
  cp "$repo_dir/tests/lib/mutate.sh" "$1/lib/mutate.sh"
  mutate_apply "$1/lib/mutate.sh" "$3" "$4" || return
  out=$("$repo_dir/tests/selection.sh" "$1/lib/mutate.sh" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $2
}

# Copies of tests/workflow-changed.sh and the helper, with <file> broken by
# each <old> <new> pair in turn.
run_workflow_selection() { # <dir> <check>... <file> <old> <new> [<old> <new>]...
  local dir=$1 checks=$2 file=$3 out
  shift 3
  cp "$repo_dir/tests/workflow-changed.sh" "$repo_dir/$lib" "$dir/"
  while (($# >= 2)); do
    mutate_apply "$dir/${file##*/}" "$1" "$2" || return
    shift 2
  done
  out=$("$repo_dir/tests/workflow-selection.sh" "$dir/workflow-changed.sh" "$dir/mutate.sh" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

# A copy of tests/ and .github/ beside links to the rest of the checkout, with
# <file> broken by each <old> <new> pair in turn.
run_coverage() { # <dir> <check>... <file> <old> <new> [<old> <new>]...
  local dir=$1 checks=$2 file=$3 entry out
  shift 3
  for entry in "$repo_dir"/* "$repo_dir"/.github; do
    case ${entry##*/} in
    tests | .github) cp -R "$entry" "$dir/" ;;
    *) ln -s "$entry" "$dir/${entry##*/}" ;;
    esac
  done
  while (($# >= 2)); do
    mutate_apply "$dir/$file" "$1" "$2" || return
    shift 2
  done
  out=$("$dir/tests/mutation-coverage.sh" "$dir" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

lib=tests/lib/mutate.sh

# The coverage copies link the rest of the checkout, and the fixtures name paths
# under every top-level directory; the mutants take seconds.
mutate_inputs tests .github/workflows nix home docs hosts profiles scripts spec flake.nix flake.lock
selection_tests() { "$repo_dir/tests/selection.sh" && "$repo_dir/tests/workflow-selection.sh"; }
mutate_baseline 'the selection as committed' selection_tests

mutant 'an input matches every path it is a prefix of' run_selection \
  'sibling-of-input-file prefix-of-input-directory' \
  '[[ $path == "$input" || $path == "$input"/* ]] && return 0' '[[ $path == "$input"* ]] && return 0'
mutant 'a workflow or flake change runs only the runners it is an input of' run_selection \
  'workflow flake-lock flake-nix' \
  'for input in .github/workflows flake.nix flake.lock "${mutate_input_paths[@]}"; do' \
  'for input in "${mutate_input_paths[@]}"; do'
mutant 'a diff that cannot be computed runs nothing' run_selection unknown-diff-runs-everything \
  '    echo "mode: full (no diff against' '    mutate_mode=none; echo "mode: full (no diff against'

workflow=tests/workflow-changed.sh
mutant 'a workflow leaves out a path its paths filter matched' run_workflow_selection hooks-runs \
  "$workflow" 'nix/op-documents-restore.sh hosts tests/hooks.sh' 'nix/op-documents-restore.sh tests/hooks.sh'
mutant 'a change to the workflow selection runs only the workflows that name it' run_workflow_selection \
  'hooks-runs agents-runs spec-runs bootstrap-runs' "$workflow" 'mutate_inputs tests/workflow-changed.sh tests/lib' ':'
mutant 'a workflow or flake change runs only the workflows that name it' run_workflow_selection \
  'shell-runs hooks-runs agents-runs nix-runs spec-runs bootstrap-runs darwin-runs' "$lib" \
  'for input in .github/workflows flake.nix flake.lock "${mutate_input_paths[@]}"; do' \
  'for input in "${mutate_input_paths[@]}"; do'
mutant 'a pull request that changes no input runs every workflow' run_workflow_selection \
  'shell-skips hooks-skips agents-skips nix-skips spec-skips bootstrap-skips darwin-skips darwin-skips-design-and-spec' \
  "$workflow" 'if [[ $mutate_mode == none ]]; then' 'if false; then'
mutant 'the macOS job runs on a change to docs/design.md alone' run_workflow_selection darwin-skips-design-and-spec \
  "$workflow" '[[ $input == docs/design.md ]] || mutate_inputs "$input"' 'mutate_inputs "$input"'
mutant 'the macOS job leaves out the bootstrap inputs' run_workflow_selection darwin-runs "$workflow" \
  'for input in "${shell[@]}" "${nix[@]}" "${bootstrap[@]}"; do' 'for input in "${shell[@]}" "${nix[@]}"; do'
mutant 'an unset MUTATE_BASE runs only the workflows whose inputs changed' run_workflow_selection push-runs \
  "$lib" '    echo "mode: full (MUTATE_BASE is unset)"' '    mutate_mode=none; echo "mode: full (MUTATE_BASE is unset)"'
mutant 'a diff that cannot be computed skips the workflow' run_workflow_selection \
  'unknown-base-runs no-merge-base-runs shallow-clone-runs' "$lib" \
  '    echo "mode: full (no diff against' '    mutate_mode=none; echo "mode: full (no diff against'
mutant 'the changed paths are read a line at a time' run_workflow_selection unusual-name-runs "$lib" \
  'diff --name-only -z --no-renames' 'diff --name-only --no-renames' \
  "while IFS= read -r -d '' path; do" 'while IFS= read -r path; do'
mutant 'an unknown workflow decides on the inputs every workflow takes in' run_workflow_selection \
  unknown-workflow-fails "$workflow" '  exit 2' '  :'

mutant 'a runner leaves its subject out of its inputs' run_coverage inputs-mutate-ssh.sh \
  tests/mutate-ssh.sh 'mutate_inputs nix/ssh_config tests/ssh.sh' 'mutate_inputs tests/ssh.sh'
mutant 'a mutant names an OS no workflow runs its runner on' run_coverage run-mutate-ssh.sh \
  tests/mutate-ssh.sh "mutate_runs_on='linux macos'" "mutate_runs_on='macOS'"
mutant 'a workflow stops running a runner on an OS one of its mutants declares' run_coverage run-mutate-ssh.sh \
  .github/workflows/nix.yml 'MUTATE_OS=macos tests/mutate-ssh.sh' 'true'
linux_rule="(github.event_name == 'push' || github.event_name == 'workflow_dispatch')"
macos_rule="(github.event_name == 'schedule' || github.event_name == 'workflow_dispatch')"
# The macos-stock job's mutation step, and the Linux one of the shell workflow.
macos_step="!cancelled() && $macos_rule
        run: |
          MUTATE_OS=macos tests/mutate-git.sh"
linux_step="$linux_rule
        run: |
          MUTATE_OS=linux tests/mutate-selection.sh"
mutant 'a macOS mutation step runs on pull requests' run_coverage mutants-macos-nightly-nix \
  .github/workflows/nix.yml "$macos_step" "${macos_step/" && $macos_rule"/}"
mutant 'a macOS mutation step runs on a push to main' run_coverage mutants-macos-nightly-nix \
  .github/workflows/nix.yml "$macos_step" "${macos_step/"$macos_rule"/"$linux_rule"}"
mutant 'a macOS mutation step adds a push to its nightly rule' run_coverage mutants-macos-nightly-nix \
  .github/workflows/nix.yml "$macos_rule
        env:
          DOTFILES_HOST: work-mac
        run: tests/mutate-macos-defaults.sh" "$macos_rule || github.event_name == 'push'
        env:
          DOTFILES_HOST: work-mac
        run: tests/mutate-macos-defaults.sh"
mutant 'a Linux mutation step also runs nightly' run_coverage mutants-linux-on-push-shell \
  .github/workflows/shell.yml "$linux_step" "${linux_step/"$linux_rule"/"github.event_name != 'pull_request'"}"
mutant 'a Linux mutation step runs on pull requests' run_coverage mutants-linux-on-push-repo-checks \
  .github/workflows/repo-checks.yml "if: $linux_rule
        run: tests/mutate-deny-paths.sh" 'if: true
        run: tests/mutate-deny-paths.sh'
mutant 'a mutation step in a job on both OSes does not say which one it runs on' run_coverage mutants-os-shell \
  .github/workflows/shell.yml '    timeout-minutes: 20
    runs-on: ubuntu-latest' "    timeout-minutes: 20
    runs-on: \${{ github.event_name == 'schedule' && 'macos-latest' || 'ubuntu-latest' }}"
mutant 'a mutation step tests a runner.os its job never runs on' run_coverage mutants-os-nix \
  .github/workflows/nix.yml "$macos_rule
        env:
          DOTFILES_HOST: personal-mac
        run: tests/mutate-macos-defaults.sh" "runner.os == 'Linux' && $linux_rule
        env:
          DOTFILES_HOST: personal-mac
        run: tests/mutate-macos-defaults.sh"
mutant 'the nightly range job runs on pull requests' run_coverage nightly-range-ci \
  .github/workflows/ci.yml "if: needs.plan.outputs.nightly == 'true'" "if: github.event_name == 'pull_request'"
mutant 'the nightly a workflow with macOS mutation steps leans on is gone' run_coverage 'mutants-on-schedule-nix mutants-on-schedule-ci' \
  .github/workflows/ci.yml "    - cron: '17 18 * * *'" "    - cron: '17 18 * * 0'"
mutant 'a workflow besides ci.yml runs nightly again' run_coverage nightly-in-ci-alone \
  .github/workflows/nix.yml '  workflow_dispatch:' "  schedule:
    - cron: '17 18 * * *'
  workflow_dispatch:"
mutant 'a workflow with mutation steps loses its manual run' run_coverage 'mutants-on-main-nix mutants-on-schedule-nix' \
  .github/workflows/nix.yml '  workflow_dispatch:' '  release:'
mutant 'a nightly workflow stops printing the commits it covers' run_coverage nightly-range-ci \
  .github/workflows/ci.yml 'git log --oneline "$previous..HEAD"' 'git log --oneline -1'
packages_step="run: exec bash tests/lib/side-by-side.sh --time-limit 300 'DOTFILES_HOST=personal-mac tests/packages.sh' 'DOTFILES_HOST=work-mac tests/packages.sh'"
mutant 'a configuration check that needs macOS runs only nightly' run_coverage checks-on-pr-nix \
  .github/workflows/nix.yml "!cancelled()
        $packages_step" "!cancelled() && $macos_rule
        $packages_step"
mutant 'a check that needs macOS moves into a nightly macOS check step' run_coverage nightly-checks-nix \
  .github/workflows/nix.yml "$packages_step" "${packages_step% \'DOTFILES_HOST=work-mac*}" \
  'run: tests/hooks.sh' "run: tests/hooks.sh && DOTFILES_HOST=work-mac tests/packages.sh"
mutant 'a macOS check runs only nightly while Linux runs only a check of the same script' run_coverage checks-on-pr-nix \
  .github/workflows/hooks.yml '      - name: Check the built reply-language hook against its fixtures
        if: needs.changes.outputs.changed != '"'false'"' && startsWith(matrix.shard, '"'0/'"')
        run: tests/reply-language.sh "$(nix build --no-link --print-out-paths .#check-reply-language)/bin/check-reply-language"
' ''
mutant 'a macOS check runs only nightly while Linux no longer runs it on pull requests' run_coverage checks-on-pr-nix \
  .github/workflows/hooks.yml "startsWith(matrix.shard, '0/')
        run: tests/hooks.sh" "startsWith(matrix.shard, '0/') && $linux_rule
        run: tests/hooks.sh"
mutant 'a macOS check that may run nightly also runs on a push to main' run_coverage checks-on-pr-nix \
  .github/workflows/nix.yml "$macos_rule
        run: tests/agents.sh" "$macos_rule || github.event_name == 'push'
        run: tests/agents.sh"
mutant 'a configuration check skips pull requests' run_coverage checks-on-pr-shell \
  .github/workflows/shell.yml "!= 'false'
        run: tests/ssh.sh" "!= 'false' && github.event_name != 'pull_request'
        run: tests/ssh.sh"
mutant 'a workflow with mutation steps stops running on a push to main' run_coverage mutants-on-main-shell \
  .github/workflows/shell.yml '    branches: [main]' '    branches: [release]'
mutant 'no workflow runs a runner that is not on tests/lib/mutate.sh' run_coverage run-mutate-deny-paths.sh \
  .github/workflows/repo-checks.yml 'run: tests/mutate-deny-paths.sh' 'run: true'
# ci.yml, whose wiring is checked apart from the other workflows'.
mutant 'ci.yml stops running a runner on an OS one of its mutants declares' run_coverage ci.yml-run-mutate-ssh.sh \
  .github/workflows/ci.yml 'MUTATE_OS=macos tests/mutate-ssh.sh' 'true'
mutant 'ci.yml stops running a runner that is not on tests/lib/mutate.sh' run_coverage ci.yml-run-mutate-deny-paths.sh \
  .github/workflows/ci.yml 'run: tests/mutate-deny-paths.sh' 'run: true'
mutant 'ci.yml drops a shard of a runner' run_coverage ci.yml-ci-shards-mutate-hooks.sh-linux \
  .github/workflows/ci.yml '          - { os: ubuntu-latest, runner: mutate-hooks.sh, shard: 4/5 }
' ''
ci_macos_step="$macos_rule && !cancelled()
        run: |
          MUTATE_OS=macos tests/mutate-git.sh"
ci_linux_step="$linux_rule && !cancelled()
        run: |
          MUTATE_OS=linux tests/mutate-selection.sh"
mutant 'a macOS mutation step of ci.yml runs on pull requests' run_coverage mutants-macos-nightly-ci \
  .github/workflows/ci.yml "$ci_macos_step" "${ci_macos_step/"$macos_rule && "/}"
mutant 'a macOS mutation step of ci.yml runs on a push to main' run_coverage mutants-macos-nightly-ci \
  .github/workflows/ci.yml "$ci_macos_step" "${ci_macos_step/"$macos_rule"/"$linux_rule"}"
mutant 'a Linux mutation step of ci.yml runs on pull requests' run_coverage mutants-linux-on-push-ci \
  .github/workflows/ci.yml "$ci_linux_step" "${ci_linux_step/"$linux_rule && "/}"
mutant 'ci.yml loses its nightly schedule' run_coverage mutants-on-schedule-ci \
  .github/workflows/ci.yml "    - cron: '17 18 * * *'" "    - cron: '17 18 * * 0'"
mutant 'ci.yml stops running on a push to main' run_coverage mutants-on-main-ci \
  .github/workflows/ci.yml '    branches: [main]' '    branches: [release]'
mutant "ci.yml's nightly range job runs on another area's plan" run_coverage nightly-range-ci \
  .github/workflows/ci.yml "if: needs.plan.outputs.nightly == 'true'" "if: needs.plan.outputs.shell == 'true'"
mutant 'a configuration check of ci.yml that needs macOS runs only nightly' run_coverage checks-on-pr-ci \
  .github/workflows/ci.yml "\${{ !cancelled() }}
        $packages_step" "$macos_rule && !cancelled()
        $packages_step"
mutant "a macOS check of ci.yml runs only nightly while ci.yml's Linux twin is gone" run_coverage checks-on-pr-ci \
  .github/workflows/ci.yml "      - name: Check the built reply-language hook against its fixtures
        if: startsWith(matrix.shard, '0/')
        run: tests/reply-language.sh \"\$(nix build --no-link --print-out-paths .#check-reply-language)/bin/check-reply-language\"
" ''
mutant 'a shard also takes the mutants of the shards before it' run_coverage \
  'shards-mutate-ssh.sh shards-mutate.sh shards-mutate-hooks.sh' \
  "$lib" '(((mutate_declared - 1) % mutate_shard_count != mutate_shard_index))' \
  '(((mutate_declared - 1) % mutate_shard_count > mutate_shard_index))'

mutate_finish
