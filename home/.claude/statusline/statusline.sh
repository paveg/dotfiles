# Claude Code's status line (docs/design.md "Status line"). Reads the session
# JSON on stdin and hands it to the renderer ($renderer, set by nix/agents.nix)
# with the terminal width and the git status of the session's directory.
# `git status` runs at most once every 5 seconds per session and directory:
# the result is cached in a file named by the session id, the key the status
# line docs recommend since each render is a new process, and a checksum of
# the directory. The status reaches jq as a file, never as an argument, so a
# repository with any number of untracked files stays under ARG_MAX.
input=$(cat)
dir='' session=''
# NUL-separated, so a directory with a tab, a backslash or a newline arrives as is.
{ IFS= read -r -d '' dir && IFS= read -r -d '' session; } < <(
  jq -j 'if type == "object" then . else {} end
    | ((.workspace | if type == "object" then .current_dir else null end) // .cwd // "" | tostring), "\u0000",
      (.session_id // "none" | tostring), "\u0000"' <<<"$input" 2>/dev/null
) || true
session=$(tr -cd 'A-Za-z0-9_-' <<<"$session")

git_src=/dev/null
if [[ -n $dir && -d $dir ]]; then
  cache_dir=
  for candidate in "${XDG_RUNTIME_DIR:-}" "${TMPDIR:-}" /tmp; do
    if [[ -n $candidate && -d $candidate && -w $candidate ]]; then
      cache_dir=${candidate%/}
      break
    fi
  done
  status() { # --no-optional-locks: a render must not take index.lock from a git command the session runs.
    git -C "$dir" --no-optional-locks status --porcelain=v2 --branch 2>/dev/null || true
  }
  if [[ -z $cache_dir ]]; then
    git_src=pipe
  else
    key=$(printf '%s' "$dir" | cksum | cut -d ' ' -f 1)
    cache=$cache_dir/claude-statusline-${session:-none}-$key.git
    now=$(date +%s)
    # Only a regular file of this user's, written in the last 5 seconds: a
    # file from another user, a symlink, or a time in the future is redone.
    age=-1
    if [[ -f $cache && ! -L $cache && -O $cache ]]; then
      age=$((now - $(stat -c %Y "$cache" 2>/dev/null || echo 0)))
    fi
    if ((age >= 0 && age < 5)); then
      git_src=$cache
    elif tmp=$(mktemp "$cache.XXXXXX" 2>/dev/null); then # mode 600, never an existing path
      # Claude Code cancels a render when a new one starts: leave no partial file.
      trap 'rm -f "$tmp"' EXIT
      trap 'exit 143' TERM INT HUP
      status >"$tmp"
      # -T: a directory at the cache's path is not a place to move into. When
      # the rename fails (a file of another user's in a shared /tmp), the
      # status still reaches jq, through a pipe.
      if mv -fT "$tmp" "$cache" 2>/dev/null; then
        git_src=$cache
      else
        rm -f "$tmp"
        git_src=pipe
      fi
      # This session's files for other directories, and the partial files of
      # renders killed before their trap ran, once 10 seconds old: a younger
      # one may be what another render of the session is reading. Any
      # session's files of this user's once a day old.
      for old in "$cache_dir"/claude-statusline-"${session:-none}"-*; do
        if [[ $old != "$cache" && -f $old && -O $old ]] && ((now - $(stat -c %Y "$old" 2>/dev/null || echo "$now") >= 10)); then
          rm -f "$old"
        fi
      done
      find "$cache_dir" -maxdepth 1 -name 'claude-statusline-*' -user "$(id -u)" -mmin +1440 -delete 2>/dev/null || true
    else
      git_src=pipe
    fi
  fi
fi

# Claude Code sets COLUMNS on every run.
cols=${COLUMNS:-80}
[[ $cols =~ ^[0-9]+$ ]] || cols=80
render() { # <git-status-file>
  jq -r --argjson cols "$cols" --argjson now "$(date +%s)" --arg home "${HOME:-}" --rawfile git "$1" \
    -f "$renderer" <<<"$input"
}
if [[ $git_src == pipe ]]; then
  render /dev/fd/3 3< <(status)
else
  render "$git_src"
fi
