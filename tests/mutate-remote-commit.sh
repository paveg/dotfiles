#!/usr/bin/env bash
# Break one condition of scripts/remote-commit.sh at a time; each must turn the
# checks of tests/remote-commit.sh named with it red, and every check of that
# test is named by one.
# SC2016: each mutation target is literal source text, not an expansion.
# shellcheck disable=SC2016
set -euo pipefail
repo_dir=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

run_mutant() { # <dir> <old> <new> <check>...
  local copy=$1/remote-commit.sh out
  cp "$repo_dir/scripts/remote-commit.sh" "$copy"
  mutate_apply "$copy" "$2" "$3" || return
  out=$("$repo_dir/tests/remote-commit.sh" "$copy" 2>&1) || true
  mutate_has_summary "$out" && mutate_checks_failed "$out" "${@:4}"
}

run_unmutated() { # <dir>
  cp "$repo_dir/scripts/remote-commit.sh" "$1/remote-commit.sh"
  "$repo_dir/tests/remote-commit.sh" "$1/remote-commit.sh" >/dev/null 2>&1
}

expect_caught() { # <description> <old> <new> <check>...
  mutant "$1" run_mutant "${@:2}"
}

mutate_inputs scripts/remote-commit.sh tests/remote-commit.sh tests/mutate-remote-commit.sh tests/lib/
mutate_baseline 'the script as committed' "$repo_dir/tests/remote-commit.sh"
# A copy the test cannot run would count every mutant as caught.
clean_mutant 'an unmutated copy passes its tests' run_unmutated

# Which repository and branch.
expect_caught 'any remote URL is taken for GitHub' '[[ $url =~ $repo_pattern ]] ||' 'true ||' refuses-non-github-remote
expect_caught 'the request names another repository' 'repositoryNameWithOwner: $repo' 'repositoryNameWithOwner: "acme/other"' names-repository
expect_caught 'a detached HEAD reads as a branch named HEAD' 'git symbolic-ref --quiet --short HEAD' 'git rev-parse --abbrev-ref HEAD' refuses-detached-head
expect_caught 'the default branch is committed on' '[[ $branch != "$default_branch" ]] ||' 'true ||' refuses-default-branch
expect_caught 'the default branch is taken to be main' '[[ $branch != "$default_branch" ]]' '[[ $branch != main ]]' refuses-renamed-default-branch

# The message.
expect_caught 'a message with no subject is sent' '[[ -n ${headline//[[:space:]]/} ]] ||' 'true ||' refuses-empty-subject
expect_caught 'the blank line after the subject stays in the body' "sed '1d' \"\$message_file\" | sed '1{/^[[:space:]]*\$/d;}'" "sed '1d' \"\$message_file\"" commits-message
expect_caught 'the body is dropped' ' + (if $body == "" then {} else {body: $body} end)' '' commits-message
expect_caught 'an empty body is sent' '(if $body == "" then {} else {body: $body} end)' '{body: $body}' subject-only

# What is committed.
expect_caught 'the work tree is committed instead of the index' 'git cat-file blob "$new_sha"' 'cat "$path"' commits-index
expect_caught 'deletions are dropped' '>>"$work/deletions.jsonl"' '>/dev/null' commits-index
expect_caught 'an empty index is sent' '((changes > 0)) ||' 'true ||' refuses-nothing-staged
expect_caught 'a new file of any mode is sent' '[[ $new_mode == 100644 ]] ||' 'true ||' refuses-new-executable refuses-symlink
expect_caught 'a mode change is sent' '[[ $old_mode == "$new_mode" ]] ||' 'true ||' refuses-mode-change
expect_caught 'a modified symlink is sent' '[[ $new_mode == 100644 || $new_mode == 100755 ]] ||' 'true ||' refuses-symlink-edit
expect_caught 'a modified executable is refused' '[[ $new_mode == 100644 || $new_mode == 100755 ]]' '[[ $new_mode == 100644 ]]' commits-index keeps-executable-mode
expect_caught 'a type change is sent' \
  'die "$path changes type ($status, $old_mode to $new_mode), which createCommitOnBranch cannot express"' ':' refuses-type-change

# The hooks.
expect_caught 'the pre-commit hook is not run' \
  'git hook run --ignore-missing pre-commit || die "the pre-commit hook failed; nothing was sent"' ':' refuses-pre-commit-failure
expect_caught 'the commit-msg hook is not run' \
  'git hook run --ignore-missing commit-msg -- "$work/message" || die "the commit-msg hook failed; nothing was sent"' ':' commit-msg-hook-rewrites
expect_caught 'the message is read before commit-msg rewrites it' 'message_file=$work/message' ':' commit-msg-hook-rewrites

expect_caught 'gitleaks is not run' \
  'gitleaks git --staged --redact --verbose >&2 || die "gitleaks found a secret in the staged changes, or failed; nothing was sent"' ':' runs-gitleaks refuses-gitleaks-finding
expect_caught 'gitleaks checks the work tree, not the staged changes' 'gitleaks git --staged --redact' 'gitleaks git --redact' runs-gitleaks commits-index
expect_caught 'a missing gitleaks is not named' \
  'command -v gitleaks >/dev/null || die "gitleaks is not on PATH, so the staged changes cannot be checked for secrets; nothing was sent"' ':' refuses-missing-gitleaks

# The remote branch.
expect_caught 'a remote branch elsewhere is committed on' 'elif [[ $remote_head != "$head" ]]; then' 'elif false; then' refuses-remote-elsewhere
expect_caught 'a missing remote branch is not created' 'gh api "repos/$repo/git/refs" -f "ref=refs/heads/$branch" -f "sha=$head" >/dev/null ||' 'false ||' creates-branch
expect_caught 'the expected head is not HEAD' 'expectedHeadOid: $head' 'expectedHeadOid: "0000000000000000000000000000000000000000"' commits-index

# After GitHub answers.
expect_caught 'a refusal from GitHub is not reported as one' '  die "GitHub refused the commit; nothing changed locally"' '  true' graphql-failure-keeps-head
expect_caught 'a tree that differs from the index is accepted' '[[ $(git rev-parse "$oid^{tree}") == "$(git write-tree)" ]] ||' 'true ||' tree-mismatch-keeps-head
expect_caught 'HEAD stays where it was' 'git reset --quiet --soft "$oid"' ':' commits-index
expect_caught 'the work tree is reset to the commit' 'git reset --quiet --soft "$oid"' 'git reset --quiet --hard "$oid"' work-tree-kept
expect_caught 'the commit is not named' 'echo "committed $oid on' 'echo "committed on' reports-commit

mutate_finish
