# Runs an agent CLI with agent.gitconfig included (docs/adr/0005-commit-signing.md).
# nix/agent-signing.nix prepends real, the CLI's own binary. The include goes
# in the next free GIT_CONFIG_* slot, so entries the caller set survive.
# git reads the count as C does with base 0, so a leading 0 means octal, and
# bash's arithmetic reads digits the same way (measured: 02 is 2, 010 is 8).
n=${GIT_CONFIG_COUNT:-0}
if [[ ! $n =~ ^(0[0-7]*|[1-9][0-9]*)$ ]]; then
  echo "agent-git-env: GIT_CONFIG_COUNT is not a count git reads" >&2
  exit 1
fi
n=$((n))
# shellcheck disable=SC2088 # git expands the ~ itself
export "GIT_CONFIG_KEY_$n=include.path" "GIT_CONFIG_VALUE_$n=~/.config/git/agent.gitconfig" \
  "GIT_CONFIG_COUNT=$((n + 1))"
exec "$real" "$@"
