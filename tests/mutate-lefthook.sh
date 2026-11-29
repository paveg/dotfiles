#!/usr/bin/env bash
# Break one line of lefthook.yml or .gitattributes at a time; tests/lefthook.sh
# must fail the checks named for it. A surviving mutant means those checks prove
# nothing. Every check has a mutant here except pre-commit-hook-installed and
# without-the-hook-a-secret-commits, which guard the harness rather than the
# files under test.
# Usage: tests/mutate-lefthook.sh   (needs lefthook, gitleaks and git on PATH)
set -euo pipefail
repo_dir=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

# A copy of the two configuration files, with <file> broken by <old> <new>.
run_mutant() { # <dir> <check>... <file> <old> <new>
  local dir=$1 checks=$2 file=$3 old=$4 new=$5 out
  cp "$repo_dir/lefthook.yml" "$repo_dir/.gitattributes" "$dir/"
  mutate_apply "$dir/$file" "$old" "$new" || return
  out=$("$repo_dir/tests/lefthook.sh" "$dir" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

# A copy, changed when a change is given; succeeds when every check passes.
run_passing() { # <dir> [<file> <old> <new>]
  cp "$repo_dir/lefthook.yml" "$repo_dir/.gitattributes" "$1/"
  if (($# == 4)); then mutate_apply "$1/$2" "$3" "$4" || return; fi
  "$repo_dir/tests/lefthook.sh" "$1" >/dev/null 2>&1
}

expect_caught() { # <check>... <description> <file> <old> <new>
  mutant "$2" run_mutant "$1" "${@:3}"
}

mutate_inputs lefthook.yml .gitattributes tests/lefthook.sh tests/mutate-lefthook.sh tests/lib/
mutate_baseline 'the hook configuration as committed' "$repo_dir/tests/lefthook.sh"
# A copy layout the test cannot run in would count every mutant as caught.
clean_mutant 'an unmutated copy passes its tests' run_passing

L=lefthook.yml
A=.gitattributes
conflict_checks='staged-conflict-marker-refused markdown-conflict-markers-refused'

expect_caught staged-secret-refused 'no gitleaks job' $L \
  '    - name: gitleaks
      run: gitleaks git --staged --redact --verbose
' ''
expect_caught staged-secret-refused 'gitleaks reads the unstaged diff' $L \
  'gitleaks git --staged' 'gitleaks git --pre-commit'
expect_caught staged-secret-refused 'the secret is printed in full' $L ' --redact' ''
expect_caught a-secret-in-an-earlier-commit-refuses-no-later-commit 'gitleaks reads the whole history' $L \
  'gitleaks git --staged' 'gitleaks git'
expect_caught "$conflict_checks" 'no diff-check job' $L \
  '    - name: diff-check
      run: git diff --cached --check
' ''
expect_caught "$conflict_checks" 'diff-check reads the working tree, not the index' $L \
  'git diff --cached --check' 'git diff --check'
expect_caught 'clean-commit-passes a-setext-heading-passes' 'diff-check refuses every staged change' $L \
  'git diff --cached --check' 'git diff --cached --exit-code'
expect_caught a-setext-heading-passes 'Markdown keeps the default conflict-marker size' $A \
  '*.md conflict-marker-size=32' '*.md text'
expect_caught markdown-conflict-markers-refused 'the conflict-marker size is longer than a marker' $A \
  'conflict-marker-size=32' 'conflict-marker-size=64'
clean_mutant 'a job is renamed' run_passing $L '- name: diff-check' '- name: whitespace'
mutate_finish
