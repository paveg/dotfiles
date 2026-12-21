# Runs an agent CLI with agent.gitconfig included (docs/adr/0005-commit-signing.md).
# nix/agent-signing.nix prepends real, the CLI's own binary. The include goes
# in the next free GIT_CONFIG_* slot, so entries the caller set survive.
n=${GIT_CONFIG_COUNT:-0}
# shellcheck disable=SC2088 # git expands the ~ itself
export "GIT_CONFIG_KEY_$n=include.path" "GIT_CONFIG_VALUE_$n=~/.config/git/agent.gitconfig" \
  "GIT_CONFIG_COUNT=$((n + 1))"
exec "$real" "$@"
