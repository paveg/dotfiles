# Runs an agent CLI with agent.gitconfig included (docs/adr/0005-commit-signing.md).
# nix/agent-signing.nix prepends real, the CLI's own binary. The include goes
# in the next free GIT_CONFIG_* slot, so entries the caller set survive.
# git reads the count in base 10, leading zeros too, up to INT_MAX (measured
# on git 2.56.1 and Apple Git 2.54.0: 010 is ten, 2147483648 is refused), and
# the include needs one slot more.
n=${GIT_CONFIG_COUNT:-0}
if [[ ! $n =~ ^[0-9]{1,10}$ ]] || ((10#$n >= 2147483647)); then
  echo "agent-git-env: GIT_CONFIG_COUNT is not a count the include fits after" >&2
  exit 1
fi
n=$((10#$n))
# shellcheck disable=SC2088 # git expands the ~ itself
export "GIT_CONFIG_KEY_$n=include.path" "GIT_CONFIG_VALUE_$n=~/.config/git/agent.gitconfig" \
  "GIT_CONFIG_COUNT=$((n + 1))"
exec "$real" "$@"
