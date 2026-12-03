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
    # One render per session and directory refreshes the cache, holding a
    # lock directory; a lock left by a killed render is stale after 30
    # seconds. The others draw the cache as it is, or without one, run git
    # through a pipe and write nothing.
    lock=$cache.lock
    if [[ -d $lock && -O $lock ]] && ((now - $(stat -c %Y "$lock" 2>/dev/null || echo "$now") >= 30)); then
      rmdir "$lock" 2>/dev/null || true
    fi
    if ((age >= 0 && age < 5)); then
      git_src=$cache
    elif mkdir "$lock" 2>/dev/null; then
      tmp=''
      cancelled=0
      # Claude Code cancels a render when a new one starts. A cancelled render
      # still keeps a status it has finished, so a slow repository's cache
      # fills while the session is busy, and leaves no partial file or lock.
      trap 'rm -f "$tmp"; rmdir "$lock" 2>/dev/null || true' EXIT
      trap 'cancelled=1' TERM INT HUP
      if tmp=$(mktemp "$cache.XXXXXX" 2>/dev/null); then # mode 600, never an existing path
        status >"$tmp"
        # -T: a directory at the cache's path is not a place to move into.
        # When the rename fails, as at another user's file in a shared /tmp,
        # the render reads the status it has, and the EXIT trap removes it.
        if mv -fT "$tmp" "$cache" 2>/dev/null; then
          git_src=$cache
          tmp=''
        else
          git_src=$tmp
        fi
      else
        git_src=pipe
      fi
      if ((cancelled)); then exit 143; fi
      # This session's files for other directories, and the partial files of
      # renders killed before their trap ran, once 10 seconds old: a younger
      # one may be what another render of the session is reading. Any
      # session's files of this user's once a day old.
      for old in "$cache_dir"/claude-statusline-"${session:-none}"-*; do
        if [[ $old != "$cache" && $old != "$tmp" && -f $old && -O $old ]] &&
          ((now - $(stat -c %Y "$old" 2>/dev/null || echo "$now") >= 10)); then
          rm -f "$old"
        fi
      done
      find "$cache_dir" -maxdepth 1 -name 'claude-statusline-*' -user "$(id -u)" -mmin +1440 -delete 2>/dev/null || true
    elif ((age >= 0)); then
      git_src=$cache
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
