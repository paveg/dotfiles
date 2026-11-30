#!/usr/bin/env bash
# Commit the staged changes of the current branch on GitHub rather than
# locally, with the GraphQL mutation createCommitOnBranch. GitHub signs such a
# commit itself, so it is Verified and meets a ruleset that requires signed
# commits, with no signing key on the machine and no 1Password prompt: an
# agent can commit while nobody is at the desk. The token is the one gh holds,
# from ghtkn (docs/adr/0004-github-auth-ghtkn.md).
#
# It commits what `git commit` would: the index against HEAD, after the
# pre-commit and commit-msg hooks `git commit` would run, and after gitleaks on
# the staged changes, which it runs itself and requires. It refuses what
# the mutation cannot express rather than commit something else: a new file
# that is executable (GitHub creates every new file as 100644), a mode change,
# a symlink or a submodule. A modified file keeps its mode, 100755 included.
# It refuses the repository's default branch, a detached HEAD, and a branch
# whose remote head is not HEAD. A branch the remote lacks is created at HEAD,
# which the remote must already have. Once GitHub has the commit, the branch is
# fetched and HEAD moves to it only if its tree is the index's tree; the work
# tree is left as it is.
#
# Usage: scripts/remote-commit.sh <message file> [remote]
#   The first line of the file is the subject; the rest, after one blank line,
#   is the body. The remote (default: origin) must be a github.com URL.
set -euo pipefail

die() {
  echo "remote-commit: $*" >&2
  exit 1
}

(($# >= 1 && $# <= 2)) || die "usage: $0 <message file> [remote]"
message_file=$1
remote=${2:-origin}
[[ -r $message_file ]] || die "cannot read the message file $message_file"

# The URL as configured: `git remote get-url` applies insteadOf rewrites.
url=$(git config --get "remote.$remote.url") || die "no remote named $remote"
repo_pattern='^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$'
[[ $url =~ $repo_pattern ]] || die "$remote is not a github.com repository: $url"
repo=${BASH_REMATCH[2]%.git}

branch=$(git symbolic-ref --quiet --short HEAD) || die "HEAD is detached; check out a branch"
default_branch=$(gh api "repos/$repo" --jq .default_branch) || die "gh could not read $repo"
[[ $branch != "$default_branch" ]] || die "$branch is the default branch of $repo; commit on a branch and open a pull request"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# What the index changes against HEAD, with the modes, one record per path.
: >"$work/additions.jsonl"
: >"$work/deletions.jsonl"
changes=0
while IFS= read -r -d '' meta && IFS= read -r -d '' path; do
  read -r old_mode new_mode _ new_sha status <<<"${meta#:}"
  changes=$((changes + 1))
  case $status in
  D)
    jq -cn --arg p "$path" '{path: $p}' >>"$work/deletions.jsonl"
    continue
    ;;
  A)
    [[ $new_mode == 100644 ]] ||
      die "$path is a new file with mode $new_mode; GitHub would create it as 100644 (add it in a local commit, or as a plain file first)"
    ;;
  M)
    [[ $old_mode == "$new_mode" ]] || die "$path changes mode from $old_mode to $new_mode, which createCommitOnBranch cannot express"
    [[ $new_mode == 100644 || $new_mode == 100755 ]] || die "$path has mode $new_mode; only regular files can be committed this way"
    ;;
  *)
    die "$path changes type ($status, $old_mode to $new_mode), which createCommitOnBranch cannot express"
    ;;
  esac
  git cat-file blob "$new_sha" | base64 | tr -d '\n' >"$work/blob"
  jq -cn --arg p "$path" --rawfile c "$work/blob" '{path: $p, contents: $c}' >>"$work/additions.jsonl"
done < <(git diff-index --cached --no-renames -z HEAD)
((changes > 0)) || die "nothing is staged"

# The hooks `git commit` runs, before anything leaves the machine: here the
# contents reach GitHub at once, where a local commit waits for a push. In this
# repository pre-commit runs gitleaks on the staged changes (lefthook.yml).
# commit-msg may rewrite the message, as it may for git commit.
cp "$message_file" "$work/message"
git hook run --ignore-missing pre-commit || die "the pre-commit hook failed; nothing was sent"
git hook run --ignore-missing commit-msg -- "$work/message" || die "the commit-msg hook failed; nothing was sent"
message_file=$work/message

# gitleaks on the staged changes whether or not the hooks are installed: a
# clone without `lefthook install` runs no pre-commit hook at all, and the
# repository is public the moment GitHub has the commit.
command -v gitleaks >/dev/null || die "gitleaks is not on PATH, so the staged changes cannot be checked for secrets; nothing was sent"
gitleaks git --staged --redact --verbose >&2 || die "gitleaks found a secret in the staged changes, or failed; nothing was sent"

headline=$(sed -n 1p "$message_file")
[[ -n ${headline//[[:space:]]/} ]] || die "the message file has no subject line"
body=$(sed '1d' "$message_file" | sed '1{/^[[:space:]]*$/d;}')

head=$(git rev-parse HEAD)
remote_head=$(git ls-remote "$remote" "refs/heads/$branch" | cut -f1)
if [[ -z $remote_head ]]; then
  gh api "repos/$repo/git/refs" -f "ref=refs/heads/$branch" -f "sha=$head" >/dev/null ||
    die "could not create $branch on $repo at $head; push the commits under it first"
elif [[ $remote_head != "$head" ]]; then
  die "$remote/$branch is at $remote_head, not at HEAD ($head); fetch or push first"
fi

jq -n \
  --arg repo "$repo" --arg branch "$branch" --arg head "$head" \
  --arg headline "$headline" --arg body "$body" \
  --slurpfile add "$work/additions.jsonl" --slurpfile del "$work/deletions.jsonl" '{
  query: "mutation($input: CreateCommitOnBranchInput!) { createCommitOnBranch(input: $input) { commit { oid url } } }",
  variables: {input: {
    branch: {repositoryNameWithOwner: $repo, branchName: $branch},
    expectedHeadOid: $head,
    message: ({headline: $headline} + (if $body == "" then {} else {body: $body} end)),
    fileChanges: ({}
      + (if ($add | length) > 0 then {additions: $add} else {} end)
      + (if ($del | length) > 0 then {deletions: $del} else {} end))
  }}}' >"$work/request.json"

oid=$(gh api graphql --input "$work/request.json" --jq .data.createCommitOnBranch.commit.oid) ||
  die "GitHub refused the commit; nothing changed locally"
[[ $oid =~ ^[0-9a-f]{40}$ ]] || die "GitHub returned no commit id; nothing changed locally"

git fetch --quiet "$remote" "refs/heads/$branch" || die "committed $oid on GitHub, but fetching $branch failed; HEAD is unchanged"
[[ $(git rev-parse FETCH_HEAD) == "$oid" ]] || die "committed $oid on GitHub, but $remote/$branch is now at $(git rev-parse FETCH_HEAD); HEAD is unchanged"
[[ $(git rev-parse "$oid^{tree}") == "$(git write-tree)" ]] ||
  die "committed $oid on GitHub, but its tree differs from the index; HEAD is unchanged, compare with: git diff --cached $oid"
git reset --quiet --soft "$oid"
echo "committed $oid on $repo $branch (signed by GitHub)"
