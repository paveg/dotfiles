# Includes agent.gitconfig for the git an agent runs (docs/adr/0005-commit-signing.md).
# codex's launcher runs this before codex (nix/agent-signing.nix). Claude Code
# runs it in bash or zsh before each Bash command, from a SessionStart hook
# (nix/claude-settings.sh). The include goes in the next free GIT_CONFIG_*
# slot, so entries the caller set survive.
# git reads the count in base 10, leading zeros too, up to INT_MAX (measured
# on git 2.56.1 and Apple Git 2.54.0: 010 is ten, 2147483648 is refused), and
# the include needs one slot more.
agent_git_n=${GIT_CONFIG_COUNT:-0}
if [[ ! $agent_git_n =~ ^[0-9]{1,10}$ ]] || ((10#$agent_git_n >= 2147483647)); then
  echo "agent-git-env: GIT_CONFIG_COUNT is not a count the include fits after" >&2
  exit 1
fi
agent_git_n=$((10#$agent_git_n))
# shellcheck disable=SC2088 # git expands the ~ itself
export "GIT_CONFIG_KEY_$agent_git_n=include.path" "GIT_CONFIG_VALUE_$agent_git_n=~/.config/git/agent.gitconfig" \
  "GIT_CONFIG_COUNT=$((agent_git_n + 1))"
unset agent_git_n
