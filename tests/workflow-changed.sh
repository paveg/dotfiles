#!/usr/bin/env bash
# Print changed=false when no input of <area> changed since the merge base of
# HEAD with MUTATE_BASE, and changed=true otherwise: when one did, when the diff
# cannot be computed, and when MUTATE_BASE is unset. ci.yml's plan job asks it
# for each area, and the area's jobs skip on changed=false. The diff and the
# paths every area takes in (.github/workflows/, flake.nix, flake.lock) are
# tests/lib/mutate.sh's, as for the mutation runners. darwin is ci.yml's
# macos-stock and macos-nix jobs, which run the checks that need macOS for
# shell, nix and bootstrap.
# Usage: MUTATE_BASE=<rev> tests/workflow-changed.sh <area>
set -euo pipefail
# shellcheck source=tests/lib/mutate.sh
source "$(dirname "$0")/lib/mutate.sh"

shell=(home nix profiles tests scripts/pre-wipe-inventory.sh scripts/pr-conflicts.sh scripts/remote-commit.sh)
# .gitignore is here because tests/packages.sh asks git what it ignores.
nix=(.gitignore docs/design.md home hosts nix tests scripts/op-documents-store.sh)
bootstrap=(scripts/bootstrap.sh spec/bootstrap.tla hosts/wsl.nix profiles/work.example tests/bootstrap.sh tests/mutate-bootstrap.sh)

# This script and its helper decide for every area, so a change to either runs
# them all.
mutate_inputs tests/workflow-changed.sh tests/lib
case ${1-} in
shell) mutate_inputs "${shell[@]}" ;;
hooks)
  mutate_inputs home/.claude/hooks nix/agents.nix nix/ghtkn.nix nix/gh.sh nix/ghtkn-render.sh nix/op-documents.nix nix/op-documents-restore.sh hosts tests/hooks.sh tests/mutate-hooks.sh \
    tests/fixtures/hooks tests/reply-language.sh tests/fixtures/reply-language
  ;;
agents) mutate_inputs home hosts nix profiles tests/agents.sh tests/mutate-agents.sh tests/auto-mode.expected.json tests/excalidraw.sh tests/excalidraw tests/fixtures/excalidraw tests/mutate-excalidraw.sh \
    tests/print3d.sh tests/fixtures/print3d tests/mutate-print3d.sh
  ;;
nix) mutate_inputs "${nix[@]}" ;;
spec) mutate_inputs spec ;;
bootstrap) mutate_inputs "${bootstrap[@]}" ;;
# docs/design.md is a nix input for the licence check alone (tests/licenses.nix
# reads it), which runs on Linux.
darwin)
  for input in "${shell[@]}" "${nix[@]}" "${bootstrap[@]}"; do
    [[ $input == docs/design.md ]] || mutate_inputs "$input"
  done
  ;;
*)
  echo "unknown area '${1-}': want shell, hooks, agents, nix, spec, bootstrap or darwin" >&2
  exit 2
  ;;
esac
mutate_select >&2
if [[ $mutate_mode == none ]]; then
  echo changed=false
else
  echo changed=true
fi
