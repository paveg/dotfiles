# The claude on PATH. nix/claude.nix prepends claude, the real binary's store
# path, so a prefix that runs a command never runs this wrapper again.
#
# ~/.config/dots-work/claude-exec-prefix, when the work profile has one, holds
# a command line that runs before claude, such as one that hands claude its API
# headers. Every caller gets it: a shell, and an app that starts claude without
# a shell, so a shell alias would never reach it.
prefix_file=$HOME/.config/dots-work/claude-exec-prefix
prefix=()
if [[ -r $prefix_file ]]; then
  read -r -a prefix <"$prefix_file" || :
fi
exec "${prefix[@]}" "$claude" "$@"
