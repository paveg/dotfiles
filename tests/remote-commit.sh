#!/usr/bin/env bash
# Check scripts/remote-commit.sh in clones of a temporary bare origin that
# stands in for github.com/acme/dotfiles (reached through insteadOf), with gh
# stubbed so nothing touches the network. The stub does what GitHub does with
# createCommitOnBranch: it refuses an expectedHeadOid that is not the branch
# head, keeps the mode of a file it modifies, creates a new file as 100644, and
# moves the branch to the new commit. The script must commit the index (not the
# work tree) with the subject and body of the message file, create a branch the
# origin lacks, move HEAD to the new commit, and refuse, without asking GitHub
# to commit anything, what it cannot commit faithfully.
# Usage: tests/remote-commit.sh [script]   (a mutant copy may be given)
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
script=${1:-$repo_dir/scripts/remote-commit.sh}
work_dir=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$work_dir"' EXIT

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

origin=$work_dir/origin.git
# None of the owner's configuration, which may sign commits through 1Password.
cat >"$work_dir/gitconfig" <<EOF
[init]
  defaultBranch = main
[commit]
  gpgsign = false
[url "$origin"]
  insteadOf = https://github.com/acme/dotfiles
EOF
export GIT_CONFIG_GLOBAL=$work_dir/gitconfig GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.com
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.com

# The gh stub. It logs every call, one line each, and each GraphQL request.
mkdir -p "$work_dir/bin"
cat >"$work_dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$STUB_LOG"
case "$1 $2" in
"api repos/acme/dotfiles")
  echo "${STUB_DEFAULT_BRANCH:-main}"
  ;;
"api repos/acme/dotfiles/git/refs")
  ref=${4#ref=} sha=${6#sha=}
  git -C "$STUB_ORIGIN" cat-file -e "$sha^{commit}" 2>/dev/null || {
    echo 'Object does not exist' >&2
    exit 1
  }
  git -C "$STUB_ORIGIN" update-ref "$ref" "$sha" ''
  ;;
"api graphql")
  request=$4
  cp "$request" "$STUB_LOG.request.$(wc -l <"$STUB_LOG" | tr -d ' ')"
  [[ -z ${STUB_GRAPHQL_FAIL-} ]] || {
    echo 'GraphQL: refused' >&2
    exit 1
  }
  input() { jq -r ".variables.input$1" "$request"; }
  branch=$(input .branch.branchName)
  head=$(input .expectedHeadOid)
  [[ $(git -C "$STUB_ORIGIN" rev-parse "refs/heads/$branch") == "$head" ]] || {
    echo 'GraphQL: Expected branch to point to a different commit' >&2
    exit 1
  }
  # A removal from the index wants a work tree, even an empty one.
  mkdir -p "$STUB_ORIGIN/stub-tree"
  export GIT_DIR=$STUB_ORIGIN GIT_INDEX_FILE=$STUB_ORIGIN/stub-index GIT_WORK_TREE=$STUB_ORIGIN/stub-tree
  git read-tree "$head"
  while IFS=$'\t' read -r path contents; do
    sha=$(base64 -d <<<"$contents" | git hash-object -w --stdin)
    mode=$(git ls-files -s -- "$path" | cut -d' ' -f1)
    git update-index --add --cacheinfo "${mode:-100644},$sha,$path"
  done < <(jq -r '.variables.input.fileChanges.additions // [] | .[] | [.path, .contents] | @tsv' "$request")
  while IFS= read -r path; do
    git update-index --force-remove -- "$path"
  done < <(jq -r '.variables.input.fileChanges.deletions // [] | .[].path' "$request")
  if [[ -n ${STUB_TAMPER-} ]]; then
    git update-index --add --cacheinfo "100644,$(git hash-object -w --stdin <<<tampered),tampered.txt"
  fi
  message=$(input .message.headline)
  if [[ $(input '.message | has("body")') == true ]]; then
    message+=$'\n\n'$(input .message.body)
  fi
  oid=$(git commit-tree "$(git write-tree)" -p "$head" -m "$message")
  git update-ref "refs/heads/$branch" "$oid" "$head"
  rm -f "$GIT_INDEX_FILE"
  echo "$oid"
  ;;
*)
  echo "gh stub: unexpected call: $*" >&2
  exit 1
  ;;
esac
STUB
chmod +x "$work_dir/bin/gh"
# The gitleaks stub: it finds a secret when STUB_GITLEAKS_FINDS is set.
cat >"$work_dir/bin/gitleaks" <<'STUB'
#!/usr/bin/env bash
printf 'gitleaks %s\n' "$*" >>"$STUB_LOG"
[[ $* == 'git --staged --redact --verbose' ]] || exit 2
[[ -z ${STUB_GITLEAKS_FINDS-} ]] || {
  echo 'leaks found: 1' >&2
  exit 1
}
STUB
chmod +x "$work_dir/bin/gitleaks"
# A PATH with every command the script uses and no gitleaks.
mkdir -p "$work_dir/no-gitleaks"
for tool in bash env git jq sed base64 tr cut mktemp rm cp cat; do
  ln -s "$(command -v "$tool")" "$work_dir/no-gitleaks/$tool"
done
ln -s "$work_dir/bin/gh" "$work_dir/no-gitleaks/gh"
export PATH="$work_dir/bin:$PATH" STUB_ORIGIN=$origin

git init -q --bare "$origin"
seed=$work_dir/seed
git init -q "$seed"
printf 'a\n' >"$seed/a.txt"
printf 'c\n' >"$seed/c.txt"
printf 'space\n' >"$seed/with space.txt"
printf '#!/bin/sh\necho x\n' >"$seed/x.sh"
chmod +x "$seed/x.sh"
ln -s a.txt "$seed/link0"
git -C "$seed" add -A
git -C "$seed" commit -qm base
git -C "$seed" push -q "$origin" main
git -C "$seed" push -q "$origin" main:refs/heads/topic

# A fresh clone on <branch>, with the remote named as GitHub knows it.
n=0
clone() { # <branch>
  n=$((n + 1))
  dir=$work_dir/clone-$n
  git clone -q https://github.com/acme/dotfiles "$dir"
  git -C "$dir" checkout -q -B "$1" origin/main
  export STUB_LOG=$work_dir/gh-$n.log
  : >"$STUB_LOG"
}

message() { # <text>
  printf '%s' "$1" >"$work_dir/message"
}

run() { # runs the script in $dir; sets out and rc
  rc=0
  out=$(cd "$dir" && bash "$script" "$work_dir/message" 2>&1) || rc=$?
}

graphql_calls() { grep -c '^api graphql' "$STUB_LOG" || true; }
request() { # the first GraphQL request of this clone
  local requests=("$STUB_LOG".request.*)
  printf '%s' "${requests[0]}"
}

# Refused: exit 1, a message naming the reason, no commit asked for, HEAD kept.
expect_refused() { # <name> <reason pattern>
  local head_before=$1
  shift
  if ((rc != 1)); then
    fail "$1" "exit $rc, want 1: $out"
  elif ! grep -qE -- "$2" <<<"$out"; then
    fail "$1" "the message does not say why: $out"
  elif [[ $(graphql_calls) != 0 ]]; then
    fail "$1" "GitHub was asked to commit"
  elif [[ $(git -C "$dir" rev-parse HEAD) != "$head_before" ]]; then
    fail "$1" "HEAD moved"
  else
    ok "$1"
  fi
}

# --- A commit of the index, on a branch the origin has.
clone topic
printf 'a2\n' >"$dir/a.txt"
printf 'b\n' >"$dir/b.txt"
printf 'space2\n' >"$dir/with space.txt"
printf '#!/bin/sh\necho y\n' >"$dir/x.sh"
git -C "$dir" rm -q c.txt
git -C "$dir" add a.txt b.txt 'with space.txt' x.sh
printf 'not staged\n' >>"$dir/a.txt"
message $'feat: the subject\n\nThe body,\nover two lines.\n'
run
tip=$(git -C "$origin" rev-parse refs/heads/topic)
if ((rc != 0)); then
  fail commits-index "exit $rc: $out"
elif [[ $tip == "$(git -C "$origin" rev-parse main)" ]]; then
  fail commits-index "the origin branch did not move"
elif [[ $(git -C "$dir" rev-parse HEAD) != "$tip" ]]; then
  fail commits-index "HEAD is not the new commit"
elif [[ $(git -C "$origin" show "$tip:a.txt") != a2 || $(git -C "$origin" show "$tip:b.txt") != b ]]; then
  fail commits-index "the commit does not hold the staged contents"
elif [[ $(git -C "$origin" show "$tip:with space.txt") != space2 ]]; then
  fail commits-index "a path with a space is not committed"
elif git -C "$origin" cat-file -e "$tip:c.txt" 2>/dev/null; then
  fail commits-index "the deleted file is still there"
else
  ok commits-index
fi
if [[ $(git -C "$origin" log -1 --format=%B "$tip") == $'feat: the subject\n\nThe body,\nover two lines.' ]]; then
  ok commits-message
else
  fail commits-message "got: $(git -C "$origin" log -1 --format=%B "$tip")"
fi
if [[ $(git -C "$origin" ls-tree "$tip" x.sh | cut -d' ' -f1) == 100755 &&
$(git -C "$origin" show "$tip:x.sh") == *'echo y' ]]; then
  ok keeps-executable-mode
else
  fail keeps-executable-mode "x.sh is not the new contents with mode 100755"
fi
if [[ $(git -C "$dir" status --porcelain) == ' M a.txt' && $(tail -1 "$dir/a.txt") == 'not staged' ]]; then
  ok work-tree-kept
else
  fail work-tree-kept "status: $(git -C "$dir" status --porcelain | tr '\n' ' ')"
fi
if grep -qx 'gitleaks git --staged --redact --verbose' "$STUB_LOG"; then
  ok runs-gitleaks
else
  fail runs-gitleaks "gitleaks was not run on the staged changes"
fi
if grep -q "committed $tip" <<<"$out"; then
  ok reports-commit
else
  fail reports-commit "the output does not name $tip: $out"
fi
if [[ $(jq -r '.variables.input.branch.repositoryNameWithOwner' "$(request)") == acme/dotfiles ]]; then
  ok names-repository
else
  fail names-repository "the request names another repository"
fi

# --- A subject alone sends no body.
clone topic
git -C "$dir" reset -q --hard origin/topic
printf 'a3\n' >"$dir/a.txt"
git -C "$dir" add a.txt
message $'fix: subject only\n'
run
if ((rc == 0)) && [[ $(jq -r '.variables.input.message | has("body")' "$(request)") == false ]]; then
  ok subject-only
else
  fail subject-only "exit $rc, request: $(jq -c .variables.input.message "$(request)" 2>/dev/null): $out"
fi

# --- A branch the origin lacks is created at HEAD, then committed on.
clone fresh
printf 'f\n' >"$dir/f.txt"
git -C "$dir" add f.txt
message $'feat: on a new branch\n'
run
if ((rc != 0)); then
  fail creates-branch "exit $rc: $out"
elif ! grep -q '^api repos/acme/dotfiles/git/refs -f ref=refs/heads/fresh -f sha=' "$STUB_LOG"; then
  fail creates-branch "the branch was not created through the API"
elif [[ $(git -C "$origin" rev-parse refs/heads/fresh^) != "$(git -C "$origin" rev-parse main)" ]]; then
  fail creates-branch "the new branch does not start at HEAD"
else
  ok creates-branch
fi

# --- Refusals.
message $'feat: refused\n'

clone main
printf 'm\n' >"$dir/a.txt"
git -C "$dir" add a.txt
head=$(git -C "$dir" rev-parse HEAD)
run
expect_refused "$head" refuses-default-branch 'default branch'

clone topic
git -C "$dir" reset -q --hard origin/topic
printf 'm\n' >"$dir/a.txt"
git -C "$dir" add a.txt
head=$(git -C "$dir" rev-parse HEAD)
STUB_DEFAULT_BRANCH=topic run
expect_refused "$head" refuses-renamed-default-branch 'default branch'

clone topic
git -C "$dir" reset -q --hard origin/topic
printf '#!/bin/sh\n' >"$dir/new.sh"
chmod +x "$dir/new.sh"
git -C "$dir" add new.sh
head=$(git -C "$dir" rev-parse HEAD)
run
expect_refused "$head" refuses-new-executable 'new.sh is a new file with mode 100755'

clone topic
git -C "$dir" reset -q --hard origin/topic
chmod -x "$dir/x.sh"
git -C "$dir" add x.sh
head=$(git -C "$dir" rev-parse HEAD)
run
expect_refused "$head" refuses-mode-change 'x.sh changes mode from 100755 to 100644'

clone topic
git -C "$dir" reset -q --hard origin/topic
ln -s a.txt "$dir/link"
git -C "$dir" add link
head=$(git -C "$dir" rev-parse HEAD)
run
expect_refused "$head" refuses-symlink 'link is a new file with mode 120000'

clone topic
git -C "$dir" reset -q --hard origin/topic
rm "$dir/link0"
ln -s c.txt "$dir/link0"
git -C "$dir" add link0
head=$(git -C "$dir" rev-parse HEAD)
run
expect_refused "$head" refuses-symlink-edit 'link0 has mode 120000'

clone topic
git -C "$dir" reset -q --hard origin/topic
rm "$dir/a.txt"
ln -s c.txt "$dir/a.txt"
git -C "$dir" add a.txt
head=$(git -C "$dir" rev-parse HEAD)
run
expect_refused "$head" refuses-type-change 'a.txt changes'

clone topic
git -C "$dir" reset -q --hard origin/topic
printf 'unstaged\n' >"$dir/a.txt"
head=$(git -C "$dir" rev-parse HEAD)
run
expect_refused "$head" refuses-nothing-staged 'nothing is staged'

clone topic
git -C "$dir" reset -q --hard origin/topic
git -C "$dir" commit -q --allow-empty -m 'local only'
printf 'l\n' >"$dir/a.txt"
git -C "$dir" add a.txt
head=$(git -C "$dir" rev-parse HEAD)
run
expect_refused "$head" refuses-remote-elsewhere 'not at HEAD'

clone topic
git -C "$dir" reset -q --hard origin/topic
git -C "$dir" checkout -q --detach
printf 'd\n' >"$dir/a.txt"
git -C "$dir" add a.txt
head=$(git -C "$dir" rev-parse HEAD)
run
expect_refused "$head" refuses-detached-head 'detached'

clone topic
git -C "$dir" reset -q --hard origin/topic
git -C "$dir" remote set-url origin "$origin"
printf 'u\n' >"$dir/a.txt"
git -C "$dir" add a.txt
head=$(git -C "$dir" rev-parse HEAD)
run
expect_refused "$head" refuses-non-github-remote 'not a github.com repository'

clone topic
git -C "$dir" reset -q --hard origin/topic
printf 's\n' >"$dir/a.txt"
git -C "$dir" add a.txt
message $'\n\nbody without a subject\n'
head=$(git -C "$dir" rev-parse HEAD)
run
expect_refused "$head" refuses-empty-subject 'no subject line'
message $'feat: refused\n'

# --- The hooks git commit runs, run first.
clone topic
git -C "$dir" reset -q --hard origin/topic
printf 'h\n' >"$dir/a.txt"
git -C "$dir" add a.txt
printf '#!/bin/sh\necho "pre-commit refuses" >&2\nexit 1\n' >"$dir/.git/hooks/pre-commit"
chmod +x "$dir/.git/hooks/pre-commit"
head=$(git -C "$dir" rev-parse HEAD)
run
expect_refused "$head" refuses-pre-commit-failure 'pre-commit hook failed'

clone topic
git -C "$dir" reset -q --hard origin/topic
printf 'r\n' >"$dir/a.txt"
git -C "$dir" add a.txt
# SC2016: the hook's own $1, written out literally.
# shellcheck disable=SC2016
printf '#!/bin/sh\nprintf "%%s\\n" "rewritten: subject" >"$1"\n' >"$dir/.git/hooks/commit-msg"
chmod +x "$dir/.git/hooks/commit-msg"
run
if ((rc == 0)) && [[ $(git -C "$origin" log -1 --format=%s refs/heads/topic) == 'rewritten: subject' ]]; then
  ok commit-msg-hook-rewrites
else
  fail commit-msg-hook-rewrites "exit $rc, subject: $(git -C "$origin" log -1 --format=%s refs/heads/topic): $out"
fi

# --- gitleaks, with or without the hooks.
clone topic
git -C "$dir" reset -q --hard origin/topic
printf 'k\n' >"$dir/a.txt"
git -C "$dir" add a.txt
head=$(git -C "$dir" rev-parse HEAD)
STUB_GITLEAKS_FINDS=1 run
expect_refused "$head" refuses-gitleaks-finding 'gitleaks found a secret'

clone topic
git -C "$dir" reset -q --hard origin/topic
printf 'p\n' >"$dir/a.txt"
git -C "$dir" add a.txt
head=$(git -C "$dir" rev-parse HEAD)
PATH=$work_dir/no-gitleaks run
expect_refused "$head" refuses-missing-gitleaks 'gitleaks is not on PATH'

# --- GitHub's failures leave HEAD where it was.
clone topic
git -C "$dir" reset -q --hard origin/topic
printf 'g\n' >"$dir/a.txt"
git -C "$dir" add a.txt
head=$(git -C "$dir" rev-parse HEAD)
STUB_GRAPHQL_FAIL=1 run
if ((rc == 1)) && grep -q 'refused the commit' <<<"$out" && [[ $(git -C "$dir" rev-parse HEAD) == "$head" ]]; then
  ok graphql-failure-keeps-head
else
  fail graphql-failure-keeps-head "exit $rc: $out"
fi

clone topic
git -C "$dir" reset -q --hard origin/topic
printf 't\n' >"$dir/a.txt"
git -C "$dir" add a.txt
head=$(git -C "$dir" rev-parse HEAD)
STUB_TAMPER=1 run
if ((rc == 1)) && grep -q 'tree differs from the index' <<<"$out" && [[ $(git -C "$dir" rev-parse HEAD) == "$head" ]]; then
  ok tree-mismatch-keeps-head
else
  fail tree-mismatch-keeps-head "exit $rc: $out"
fi

echo "summary: $checks checks, $failures failed"
((failures == 0))
