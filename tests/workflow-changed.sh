#!/usr/bin/env bash
# Print changed=false when no input of <workflow> changed since the merge base
# of HEAD with MUTATE_BASE, and changed=true otherwise: when one did, when the
# diff cannot be computed, and when MUTATE_BASE is unset. The diff and the
# paths every workflow takes in (.github/workflows/, flake.nix, flake.lock) are
# tests/lib/mutate.sh's, as for the mutation runners.
# Usage: MUTATE_BASE=<rev> tests/workflow-changed.sh <workflow> >>"$GITHUB_OUTPUT"
set -euo pipefail
# shellcheck source=tests/lib/mutate.sh
source "$(dirname "$0")/lib/mutate.sh"

# This script and its helper decide for every workflow, so a change to either
# runs them all.
mutate_inputs tests/workflow-changed.sh tests/lib
case ${1-} in
shell) mutate_inputs home nix profiles tests scripts/pre-wipe-inventory.sh scripts/pr-conflicts.sh scripts/remote-commit.sh ;;
hooks)
  mutate_inputs home/.claude/hooks nix/agents.nix nix/ghtkn.nix nix/gh.sh nix/ghtkn-render.sh nix/op-documents.nix nix/op-documents-restore.sh hosts tests/hooks.sh tests/mutate-hooks.sh \
    tests/fixtures/hooks tests/reply-language.sh tests/fixtures/reply-language
  ;;
agents) mutate_inputs home hosts nix profiles tests/agents.sh tests/mutate-agents.sh tests/auto-mode.expected.json ;;
# .gitignore is here because tests/packages.sh asks git what it ignores.
nix) mutate_inputs .gitignore docs/design.md home hosts nix tests scripts/op-documents-store.sh ;;
spec) mutate_inputs spec ;;
bootstrap)
  mutate_inputs scripts/bootstrap.sh spec/bootstrap.tla hosts/wsl.nix profiles/work.example tests/bootstrap.sh \
    tests/mutate-bootstrap.sh
  ;;
*)
  echo "unknown workflow '${1-}': want shell, hooks, agents, nix, spec or bootstrap" >&2
  exit 2
  ;;
esac
mutate_select >&2
if [[ $mutate_mode == none ]]; then
  echo changed=false
else
  echo changed=true
fi
