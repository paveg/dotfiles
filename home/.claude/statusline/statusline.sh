# Claude Code's status line (docs/design.md "Status line"). Reads the session
# JSON on stdin and hands it to the renderer ($renderer, set by nix/agents.nix)
# with the terminal width and the git status of the session's directory.
# `git status` runs at most once every 5 seconds per session: the result is
# cached under the session id, the key the status line docs recommend, since
# each render is a new process.
input=$(cat)
IFS=$'\t' read -r dir session < <(jq -r '[.workspace.current_dir // .cwd // "", .session_id // "none"] | @tsv' <<<"$input") || true
session=$(tr -cd 'A-Za-z0-9_-' <<<"${session:-none}")

git_status=
if [[ -n ${dir:-} && -d $dir ]]; then
  umask 077  # the cache names the repository's files
  cache=${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/claude-statusline-$session.git
  now=$(date +%s)
  if [[ -f $cache ]] && ((now - $(stat -c %Y "$cache") < 5)) && [[ $(head -n 1 "$cache") == "$dir" ]]; then
    git_status=$(tail -n +2 "$cache")
  else
    # --no-optional-locks: a render must not take index.lock from a git
    # command the session itself is running.
    git_status=$(git -C "$dir" --no-optional-locks status --porcelain=v2 --branch 2>/dev/null) || git_status=
    if ! { printf '%s\n%s' "$dir" "$git_status" >"$cache.$$" && mv -f "$cache.$$" "$cache"; } 2>/dev/null; then
      rm -f "$cache.$$"
    fi
  fi
fi

# Claude Code sets COLUMNS on every run.
cols=${COLUMNS:-80}
[[ $cols =~ ^[0-9]+$ ]] || cols=80
jq -r --argjson cols "$cols" --argjson now "$(date +%s)" --arg home "${HOME:-}" --arg git "$git_status" \
  -f "$renderer" <<<"$input"
