#!/usr/bin/env bash
# Check the generated ~/.claude/settings.json (docs/design.md "Generated
# settings.json") with no Nix switch: the generator built from <repo-dir> runs
# against temporary home directories, for the personal profile and for the work
# profile taken from profiles/work.example/. Each output must be a regular file
# holding valid JSON, the common deny rules in their order, the hooks by their
# built store paths, and Orca's entries exactly once, whatever the file held
# before; the work-only deny rules must reach the work side alone. The
# permission tiers must decide a fixed list of commands as design.md sets out.
# Every host's home-manager activation must run the generator with that host's
# profile.
# Usage: tests/agents.sh [repo-dir]   (default: this checkout)
set -uo pipefail

harness_dir=$(cd "$(dirname "$0")/.." && pwd)
# Physical path: a `path:` flake reference rejects one that crosses a symlink.
repo_dir=$(cd "${1:-$harness_dir}" && pwd -P)
# Nix 2.33 fails a cached `eval --raw` of the darwin activation script, so a
# second run on an unchanged checkout would fail order-<host>.
nix_bin=(nix --extra-experimental-features 'nix-command flakes' --option eval-cache false)
common=$repo_dir/home/.claude/settings.common.json
orca=$repo_dir/nix/orca-hooks.json
work_example=$repo_dir/profiles/work.example
guards=(block-destructive-db block-sensitive-read)
# The design's host profiles: only work-mac carries the work profile.
host_profiles=(personal-mac:personal work-mac:work wsl:personal)

work_dir=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$work_dir"' EXIT

checks=0
failures=0

ok() { # <name>
  checks=$((checks + 1))
  echo "ok: $1"
}

fail() { # <name> <detail>
  checks=$((checks + 1))
  failures=$((failures + 1))
  echo "FAIL: $1: $2"
}

check() { # <name> <detail> <command>...
  local name=$1 detail=$2
  shift 2
  if "$@" >/dev/null 2>&1; then ok "$name"; else fail "$name" "$detail"; fi
}

# A broken build is an error in the harness, not a failed check.
die() { # <message>
  echo "ERROR: $1" >&2
  exit 2
}

build() { # <attr>
  "${nix_bin[@]}" build --no-link --print-out-paths "path:$repo_dir#$1" 2>"$work_dir/build.err" | tail -n 1
}

gen=$(build claude-settings)/bin/claude-settings
[[ -x $gen ]] || die "claude-settings did not build: $(tail -n 5 "$work_dir/build.err")"
# bash 3.2 (macOS) has no associative arrays, so each path sits in a file.
for name in "${guards[@]}" check-reply-language; do
  path=$(build "$name")/bin/$name
  [[ -x $path ]] || die "$name did not build"
  echo "$path" >"$work_dir/hook-$name"
done
hook_path() { # <name>
  cat "$work_dir/hook-$1"
}

generate() { # <name> <profile> <home>   writes <name>.out, <name>.err, <name>.rc
  "$gen" settings "$2" "$3" >"$work_dir/$1.out" 2>"$work_dir/$1.err"
  echo $? >"$work_dir/$1.rc"
}

mode_of() { # <file>
  ls -l "$1" 2>/dev/null | cut -c1-10
}

# The status line as settings.json names it: the claude-statusline store
# script. It is run in a repository on a branch of 40 characters with an
# upstream, one commit ahead and dirty, with an open PR, the context window,
# both rate limits, a warm prompt cache and the session cost in its input.
# With no PATH, as a GUI-started Claude Code may run it, it must draw two
# lines that each fit in COLUMNS - 4 (the docs' margin) at 120, 90, 80 and 60
# columns: line one the branch (cut to fit if need be) and how far ahead it
# is, line two the context and both limits; at 120 columns the reset times,
# the cache's time left and the cost too, and at 90 the reset times (a
# 90-column terminal is the narrowest that must show them). A git that is not
# found draws no branch. Every colour must be 24-bit, so that a TERM naming
# 256 colours, as over SSH, changes nothing.
status_line_re='^/nix/store/[a-z0-9]+-claude-statusline/bin/claude-statusline$'
status_line_repo=$work_dir/status-line-repo
status_line_branch=feature/PAV-123-flat-classic-prompt-line
status_line_git() { # <git-arg>...
  env -i HOME="$work_dir/status-line-git-home" PATH="$PATH" GIT_CONFIG_NOSYSTEM=1 \
    git -c user.name=agents-test -c user.email=agents-test@example.invalid -c commit.gpgsign=false \
    -C "$status_line_repo" "$@" >/dev/null 2>>"$work_dir/status-line-git.err"
}
mkdir -p "$status_line_repo" "$work_dir/status-line-git-home" "$work_dir/status-line-tmp"
status_line_git -c init.defaultBranch="$status_line_branch" init -q
echo one >"$status_line_repo/file"
status_line_git add file
status_line_git commit -q -m one
status_line_git clone -q --bare . "$work_dir/status-line-remote.git"
status_line_git remote add origin "$work_dir/status-line-remote.git"
status_line_git fetch -q origin
status_line_git branch -q --set-upstream-to="origin/$status_line_branch"
echo two >>"$status_line_repo/file"
status_line_git commit -q -a -m two
echo three >>"$status_line_repo/file"
# The times are from the moment of each run, so a slow run reads the same.
status_line_input() {
  jq -nc --arg dir "$status_line_repo" --argjson now "$(date +%s)" '{
  session_id: "agents-test", cwd: $dir, workspace: {current_dir: $dir},
  model: {id: "claude-test", display_name: "Opus 5.5"}, effort: {level: "high"},
  context_window: {total_input_tokens: 84000, total_output_tokens: 9000, context_window_size: 200000,
    used_percentage: 42, remaining_percentage: 58,
    current_usage: {input_tokens: 4000, output_tokens: 1200, cache_creation_input_tokens: 20000, cache_read_input_tokens: 60000}},
  rate_limits: {five_hour: {used_percentage: 37, resets_at: ($now + 7290)},
    seven_day: {used_percentage: 61, resets_at: ($now + 259290)}},
  prompt_cache: {warm: true, ttl: "1h", expires_at: ($now + 2910)},
  cost: {total_cost_usd: 3.2},
  pr: {number: 123, url: "https://example.invalid/pull/123", review_state: "approved"}
}'
}
status_line_out() { # <settings-file> <columns> <env>...
  local command
  command=$(jq -er '.statusLine | select(.type == "command") | .command' "$1") || return 1
  [[ $command =~ $status_line_re ]] || return 1
  (cd "$status_line_repo" && env -i HOME="$work_dir" TMPDIR="$work_dir/status-line-tmp" COLUMNS="$2" "${@:3}" \
    "$command" <<<"$(status_line_input)")
}
status_line_draws() { # <settings-file>
  local out columns
  for columns in 120 90 80 60; do
    out=$(status_line_out "$1" "$columns") || return 1
    # Each line as it shows: colours and links take no columns, and jq counts
    # the icons as one each in any locale, as the terminal draws them.
    jq -Rse --arg esc $'\e' --arg branch "$status_line_branch" --argjson columns "$columns" '
      [split("\n")[] | select(. != "")
       | gsub($esc + "\\[[0-9;]*m"; "") | gsub($esc + "\\]8;;[^" + $esc + "]*" + $esc + "\\\\"; "")] as $lines
      | ($lines | length) == 2 and all($lines[]; length <= $columns - 4)
        and ($lines[0] | contains($branch[0:12]) and contains("⇡1"))
        and ($lines[1] | contains("42%") and contains("37%") and contains("61%"))
        and (if $columns == 120 then ($lines[0] | contains($branch + " ⇡1") and contains("#123"))
               and ($lines[1] | contains("Opus 5.5") and contains("high") and contains("2h01m")
                    and contains("3d00h") and contains("48m") and contains("$3.20"))
             elif $columns == 90 then $lines[1] | contains("2h01m") and contains("3d00h")
             else true end)' <<<"$out" >/dev/null || return 1
  done
}
status_line_colours() { # <settings-file>
  local out colorterm
  for colorterm in COLORTERM=truecolor ''; do
    out=$(status_line_out "$1" 90 TERM=xterm-256color ${colorterm:+"$colorterm"}) || return 1
    jq -Rse '[scan("\u001b\\[[0-9;]*m")] | length >= 10 and all(. == "\u001b[0m" or test("^\u001b\\[38;2;[0-9]+;[0-9]+;[0-9]+m$"))' \
      <<<"$out" >/dev/null || return 1
  done
}

# The renderer and the script on their own, once, through the command the
# personal settings.json names. Widths are measured here, not by the
# renderer: colours and OSC 8 links take no columns, East Asian Wide and
# Fullwidth characters two, and so a one-column character with U+FE0F after
# it, combining marks and format characters none.
status_line_fits() { # <columns>   output on stdin: two lines, each within columns - 4
  python3 -I -c '
import re, sys, unicodedata
limit = int(sys.argv[1]) - 4
lines = [l for l in sys.stdin.read().split("\n") if l]
def width(s):
    s = re.sub(r"\x1b\[[0-9;]*m", "", s)
    s = re.sub(r"\x1b\]8;;[^\x1b]*\x1b\\", "", s)
    # A one-column character followed by U+FE0F is drawn as a two-column emoji.
    total = 0
    for i, c in enumerate(s):
        if c == "\ufe0f":
            total += 1 if i > 0 and unicodedata.east_asian_width(s[i - 1]) not in "WF" else 0
        elif unicodedata.category(c) not in ("Mn", "Me", "Cf"):
            total += 2 if unicodedata.east_asian_width(c) in "WF" else 1
    return total
sys.exit(0 if len(lines) == 2 and all(width(l) <= limit for l in lines) else 1)' "$1"
}
status_line_plain() { # output on stdin -> its text with no colours or links
  jq -Rr 'gsub("\u001b\\[[0-9;]*m"; "") | gsub("\u001b\\]8;;[^\u001b]*\u001b\\\\"; "")'
}
status_line_renderer() { # <settings-file> -> the store path of statusline.jq
  local command
  command=$(jq -er '.statusLine.command' "$1") || return 1
  grep -oE '/nix/store/[a-z0-9]+-statusline\.jq' "$command" | head -n 1
}
# A session at a fixed time, 1000000: the 5-hour limit resets in 1h23m, the
# 7-day one in 3d11h, and the cache expires in 33m.
status_line_base='{"session_id": "render", "workspace": {"current_dir": "/home/u/repos/x"},
  "model": {"display_name": "Opus 5.5"}, "effort": {"level": "high"}, "context_window": {"used_percentage": 43},
  "rate_limits": {"five_hour": {"used_percentage": 30, "resets_at": 1005000},
    "seven_day": {"used_percentage": 90, "resets_at": 1300000}},
  "prompt_cache": {"warm": true, "expires_at": 1002000}, "cost": {"total_cost_usd": 1.23},
  "pr": {"number": 7, "url": "https://example.invalid/7", "review_state": "approved"}}'
status_line_head=$'# branch.oid 0123456789abcdef\n# branch.head main\n# branch.ab +3 -2'
status_line_counts="$status_line_head"$'
1 M. N... 100644 100644 100644 a a f1
1 .M N... 100644 100644 100644 a a f2
1 MM N... 100644 100644 100644 a a f3
u UU N... 100644 100644 100644 100644 a a a f4
? n1
? n2'
status_line_render() { # <renderer> <columns> <jq-edit> <git-status>
  jq -c "$3" <<<"$status_line_base" | jq -r --argjson cols "$2" --argjson now 1000000 --arg home /home/u \
    --rawfile git <(printf '%s' "$4") -f "$1"
}
# Every count and its sign, from porcelain v2: staged M. and MM, unstaged .M
# and MM, a conflict, two untracked, three ahead, two behind.
status_line_render_counts() { # <renderer>
  status_line_render "$1" 120 . "$status_line_counts" | status_line_plain | head -n 1 | grep -qF 'main ⇡3 ⇣2 ✗1 +2 ~2 ?2'
}
status_line_render_pr() { # <renderer>   the review state's icon: U+F00C approved, U+F00D changes requested
  status_line_render "$1" 120 . "$status_line_head" | jq -Rse 'contains([61452] | implode)' >/dev/null &&
    status_line_render "$1" 120 '.pr.review_state = "changes_requested"' "$status_line_head" |
    jq -Rse 'contains([61453] | implode)' >/dev/null
}
# At 90 columns the reset times show even with every segment at its widest:
# xhigh, fast mode, three gauges at 100% and a cache over an hour.
status_line_render_resets() { # <renderer>
  local out
  out=$(status_line_render "$1" 90 '.effort.level = "xhigh" | .fast_mode = true | .context_window.used_percentage = 100
    | .rate_limits.five_hour.used_percentage = 100 | .rate_limits.seven_day.used_percentage = 100
    | .prompt_cache.expires_at = 1003600' "$status_line_counts") || return 1
  status_line_fits 90 <<<"$out" && status_line_plain <<<"$out" | tail -n 1 | grep -F '1h23m' | grep -qF '3d11h'
}
# Inputs that once ran past the edge, at every width down to 20 columns: a
# Japanese branch, a directory of emoji, one of emoji with U+FE0F, a worktree
# under a long path with a long branch, and a long model name with every
# option on.
status_line_render_fits() { # <renderer>
  local columns
  local cjk="# branch.oid 0123456789abcdef
# branch.head 機能/ステータスラインを書き直す日本語のブランチ名前テストさらに長くする
? n1"
  local long_branch="# branch.oid 0123456789abcdef
# branch.head worktree-agent-a1b2c3d4-statusline-fix-for-the-long-names
# branch.ab +12 -3"
  for columns in 200 120 100 90 80 60 40 30 20; do
    status_line_render "$1" "$columns" . "$cjk" | status_line_fits "$columns" || return 1
    status_line_render "$1" "$columns" '.workspace.current_dir = "/home/u/✅⭐✨☕⚡✅⭐✨☕⚡✅⭐✨☕⚡"' "$status_line_counts" |
      status_line_fits "$columns" || return 1
    status_line_render "$1" "$columns" '.workspace.current_dir = "/home/u/repos/github.com/paveg/dotfiles/.claude/worktrees/agent-a1b2c3d4-statusline-fix"
      | .worktree.name = "agent-a1b2c3d4-statusline-fix-renamed"' "$long_branch" | status_line_fits "$columns" || return 1
    status_line_render "$1" "$columns" '.model.display_name = "Opus 5.5 (1M context)" | .effort.level = "xhigh" | .fast_mode = true' \
      "$status_line_counts" | status_line_fits "$columns" || return 1
    status_line_render "$1" "$columns" '.workspace.current_dir = "/home/u/" + ([range(20)] | map("\u2764\ufe0f") | join(""))' \
      "$status_line_counts" | status_line_fits "$columns" || return 1
  done
}
# Under a long worktree path at 80 columns, the directory is shortened before
# the git counts go.
status_line_render_worktree() { # <renderer>
  status_line_render "$1" 80 '.workspace.current_dir = "/home/u/repos/github.com/paveg/dotfiles/.claude/worktrees/agent-a1b2c3d4-statusline-fix-for-the-long-name-1"
    | .worktree.name = "agent-a1b2c3d4-statusline-fix-for-the-long-name-1"' "$status_line_head" | status_line_plain | head -n 1 | grep -qF 'main ⇡3 ⇣2'
}
# Fields of another type than Claude Code sends leave their segments out;
# the renderer still draws two lines, and so it does for input that is not
# an object.
status_line_render_types() { # <renderer>
  local input
  for input in '{"effort": "high", "model": "Opus", "pr": 5, "worktree": "x", "cost": "1", "rate_limits": "x",
      "context_window": 3, "workspace": "/x", "prompt_cache": "y"}' '[]' '"text"'; do
    jq -r --argjson cols 80 --argjson now 1000000 --arg home /home/u --rawfile git <(printf '%s' "$status_line_head") \
      -f "$1" <<<"$input" | status_line_fits 80 || return 1
  done
}
# A warm cache past its expiry is cold; a warm one with no expiry (null) is not.
status_line_render_cold() { # <renderer>
  status_line_render "$1" 200 '.prompt_cache.expires_at = 999000' "$status_line_head" | status_line_plain | tail -n 1 | grep -qF cold &&
    ! status_line_render "$1" 200 '.prompt_cache.expires_at = null' "$status_line_head" | status_line_plain | tail -n 1 | grep -qF cold
}
# A directory or model name holding escapes draws them as ?, so only the
# renderer's own colours and links reach the terminal.
status_line_render_clean() { # <renderer>
  status_line_render "$1" 200 '.workspace.current_dir = "/home/u/a\u001b]52;c;eA==\u0007b" | .model.display_name = "x\u0007y\u001b]52;c;eA==\u0007"' \
    "$status_line_head" | status_line_plain | jq -Rse 'explode | all(. >= 32 or . == 10)' >/dev/null
}

# The script with an empty environment, as a GUI-started Claude Code runs it,
# against real repositories; the cache in a directory of its own.
status_line_cache=$work_dir/status-line-cache
mkdir -p "$status_line_cache"
sl_repo() { # <dir> <branch>   a repository with one commit on <branch>
  mkdir -p "$1"
  sl_git "$1" -c init.defaultBranch="$2" init -q
  echo one >"$1/file"
  sl_git "$1" add file
  sl_git "$1" commit -q -m one
}
sl_git() { # <dir> <git-arg>...
  env -i HOME="$work_dir/status-line-git-home" PATH="$PATH" GIT_CONFIG_NOSYSTEM=1 \
    git -c user.name=agents-test -c user.email=agents-test@example.invalid -c commit.gpgsign=false \
    -C "$1" "${@:2}" >/dev/null 2>>"$work_dir/status-line-git.err"
}
sl_run() { # <settings-file> <dir> <session> <env>...   -> line one, as text
  local command
  command=$(jq -er '.statusLine.command' "$1") || return 1
  jq -nc --arg dir "$2" --arg sid "$3" '{session_id: $sid, cwd: $dir, workspace: {current_dir: $dir},
    model: {display_name: "Opus 5.5"}}' |
    env -i HOME="$work_dir" TMPDIR="$status_line_cache" COLUMNS=200 "${@:4}" "$command" | status_line_plain | head -n 1
}
sl_cache_files() { # <session>
  find "$status_line_cache" -name "claude-statusline-$1-*" -type f
}
# 24,000 untracked files make a status of about 1.5 MB, more than macOS takes
# in all arguments (1 MiB) and Linux in one (128 KiB): the status must reach
# jq as a file.
status_line_big() { # <settings-file>
  local dir=$work_dir/status-line-big
  sl_repo "$dir" main
  (cd "$dir" && seq -f 'untracked-file-with-a-name-long-enough-to-pass-the-limit-%06g.txt' 1 24000 | xargs touch)
  sl_run "$1" "$dir" big | grep -qF 'main ?24000'
}
# One session in two repositories, within the cache's 5 seconds: the second
# shows its own branch.
status_line_cache_dirs() { # <settings-file>
  sl_repo "$work_dir/status-line-one" branch-one
  sl_repo "$work_dir/status-line-two" branch-two
  sl_run "$1" "$work_dir/status-line-one" dirs | grep -qF branch-one &&
    sl_run "$1" "$work_dir/status-line-two" dirs | grep -qF branch-two
}
# A new file shows only once the cache is 5 seconds old, and a cache dated
# in the future is not trusted. The cache is the user's alone, and a render
# leaves no other file behind.
status_line_cache_age() { # <settings-file>
  local dir=$work_dir/status-line-age file
  sl_repo "$dir" main
  touch "$dir/u1"
  sl_run "$1" "$dir" age | grep -qF '?1' || return 1
  touch "$dir/u2"
  # Dated now, so a slow runner still finds it fresh.
  for file in $(sl_cache_files age); do touch "$file"; done
  sl_run "$1" "$dir" age | grep -qF '?1' || return 1
  for file in $(sl_cache_files age); do touch -t 200001010000 "$file"; done
  sl_run "$1" "$dir" age | grep -qF '?2' || return 1
  touch "$dir/u3"
  for file in $(sl_cache_files age); do touch -t 209901010000 "$file"; done
  sl_run "$1" "$dir" age | grep -qF '?3' || return 1
  [[ $(sl_cache_files age | wc -l) -eq 1 ]] || return 1
  [[ $(mode_of "$(sl_cache_files age)") == -rw------- ]] || return 1
  [[ -z $(find "$status_line_cache" -type f ! -name '*.git') ]]
}
# An XDG_RUNTIME_DIR that does not exist, or that exists and cannot be
# written, leaves the cache to TMPDIR. Root writes anywhere, so the second
# case holds only for another user.
status_line_cache_xdg() { # <settings-file>
  local read_only=$work_dir/status-line-read-only
  sl_run "$1" "$work_dir/status-line-one" xdg XDG_RUNTIME_DIR="$work_dir/no-such-dir" | grep -qF branch-one &&
    [[ -n $(sl_cache_files xdg) ]] || return 1
  [[ $(id -u) == 0 ]] && return 0
  mkdir -p "$read_only" && chmod 555 "$read_only"
  sl_run "$1" "$work_dir/status-line-one" xdg-ro XDG_RUNTIME_DIR="$read_only" | grep -qF branch-one &&
    [[ -n $(sl_cache_files xdg-ro) ]]
}
# A directory where the cache file goes: the status still reaches the line.
status_line_cache_blocked() { # <settings-file>
  local dir=$work_dir/status-line-one key
  key=$(printf '%s' "$dir" | cksum | cut -d ' ' -f 1)
  mkdir -p "$status_line_cache/claude-statusline-blocked-$key.git"
  sl_run "$1" "$dir" blocked | grep -qF branch-one
}
# A render that writes the cache removes this session's files for other
# directories and partial files once 10 seconds old, and any session's
# files once a day old; it keeps younger ones, which another render may be
# reading.
status_line_cache_sweep() { # <settings-file>
  local f=$status_line_cache/claude-statusline
  touch "$f-sweep-1.git" "$f-sweep-2.git.abcdef" "$f-gone-3.git" "$f-young-4.git"
  touch -t 200001010000 "$f-sweep-1.git" "$f-sweep-2.git.abcdef" "$f-gone-3.git"
  touch "$f-sweep-5.git"
  sl_run "$1" "$work_dir/status-line-two" sweep | grep -qF branch-two || return 1
  [[ ! -e $f-sweep-1.git && ! -e $f-sweep-2.git.abcdef && ! -e $f-gone-3.git && -e $f-young-4.git && -e $f-sweep-5.git ]]
}
# While a lock is held, a render draws the cache it finds, however old, and
# runs no git; a lock 30 seconds old is a killed render's and is taken over.
status_line_cache_lock() { # <settings-file>
  local dir=$work_dir/status-line-lock file
  sl_repo "$dir" main
  sl_run "$1" "$dir" lock | grep -qF 'main' || return 1
  touch "$dir/u1"
  for file in $(sl_cache_files lock); do touch -t 200001010000 "$file"; done
  file=$(sl_cache_files lock)
  mkdir "$file.lock"
  sl_run "$1" "$dir" lock | grep -qvF '?1' || return 1
  touch -t 200001010000 "$file.lock"
  sl_run "$1" "$dir" lock | grep -qF '?1' && [[ ! -e $file.lock ]]
}
# A render cancelled with SIGTERM while git runs, as Claude Code cancels one
# when the next starts, still keeps the status it finishes, and leaves no
# partial file or lock. git holds in an fsmonitor hook until the signal is sent,
# so the test never has to catch it running; the 24,000-file repository makes
# the status large.
status_line_cancel() { # <settings-file>
  local command pid tries=0 dir=$work_dir/status-line-big hold=$work_dir/status-line-hold
  command=$(jq -er '.statusLine.command' "$1") || return 1
  mkdir "$hold"
  # The hook gives up after 30 s, and its failure makes git scan in full.
  cat >"$hold/hook" <<EOF
#!/bin/sh
: >"$hold/started"
tries=0
until [ -e "$hold/release" ] || [ "\$tries" -ge 3000 ]; do
  tries=\$((tries + 1))
  sleep 0.01
done
exit 1
EOF
  chmod +x "$hold/hook"
  sl_git "$dir" config core.fsmonitor "$hold/hook"
  jq -nc --arg dir "$dir" '{session_id: "cancel", cwd: $dir, workspace: {current_dir: $dir}}' |
    env -i HOME="$work_dir" TMPDIR="$status_line_cache" COLUMNS=200 "$command" >/dev/null 2>&1 &
  pid=$!
  until [[ -e $hold/started ]] || ((tries >= 1000)); do
    tries=$((tries + 1))
    sleep 0.01
  done
  kill -TERM "$pid"
  : >"$hold/release"
  wait "$pid"
  sl_git "$dir" config --unset core.fsmonitor
  [[ -e $hold/started ]] &&
    [[ -n $(find "$status_line_cache" -name 'claude-statusline-cancel-*.git' -type f -size +100k) ]] &&
    [[ -z $(find "$status_line_cache" -name 'claude-statusline-cancel-*' ! -name '*.git') ]]
}
# A directory with a backslash and a tab in its name.
status_line_odd_dir() { # <settings-file>
  local dir=$work_dir/$'back\\slash\ttab'
  sl_repo "$dir" odd-branch
  sl_run "$1" "$dir" odd | grep -qF odd-branch
}
# A render never rewrites the index: with a file newer than its entry, a
# plain `git status` would refresh and write it.
status_line_no_locks() { # <settings-file>
  local dir=$work_dir/status-line-locks before after
  sl_repo "$dir" main
  # A file whose mtime no longer matches its index entry: git re-reads it,
  # finds it unchanged, and with optional locks writes the refreshed index.
  touch -t 200001010000 "$dir/file"
  before=$(cksum <"$dir/.git/index")
  sl_run "$1" "$dir" locks | grep -qF main || return 1
  after=$(cksum <"$dir/.git/index")
  [[ $before == "$after" ]]
}

check_settings() { # <side> <settings-file>
  local side=$1 file=$2 name
  check "valid-json-$side" "$file is not a JSON object" jq -e 'type == "object"' "$file"
  check "regular-file-$side" "$file is not a regular file" test -f "$file" -a ! -L "$file"
  # The local file can carry telemetry headers, so no other user may read it.
  check "mode-$side" "$file is not of mode 600" test "$(mode_of "$file")" = -rw-------
  for name in "${guards[@]}"; do
    check "guard-$name-$side" "no Bash PreToolUse entry runs $(hook_path "$name") with onFailure block" \
      jq -e --arg c "$(hook_path "$name")" \
      '[.hooks.PreToolUse[]? | select(.matcher == "Bash") | .hooks[]?
        | select(.type == "command" and .command == $c and .onFailure == "block")] | length == 1' "$file"
  done
  # A checker fails open, so it must not carry onFailure.
  check "reply-language-$side" "no Stop entry runs $(hook_path check-reply-language) without onFailure" \
    jq -e --arg c "$(hook_path check-reply-language)" \
    '[.hooks.Stop[]? | .hooks[]? | select(.type == "command" and .command == $c)]
     | length == 1 and (.[0] | has("onFailure") | not)' "$file"
  check "status-line-$side" "the status line is not the claude-statusline store script drawing, with no PATH, two lines within COLUMNS - 4 at 120, 90, 80 and 60 columns, the git branch on line one and the context and both limits on line two, the reset times from 90 columns up" \
    status_line_draws "$file"
  check "status-line-colours-$side" "with TERM=xterm-256color, with or without COLORTERM=truecolor, the status line draws a colour that is not 24-bit" \
    status_line_colours "$file"
  check "orca-$side" "Orca's 16 entries are not each present exactly once" \
    jq -e --slurpfile o "$orca" \
    '.hooks as $h | [$o[0].hooks | to_entries[] | .key as $e | .value[] as $g
      | ($h[$e] // []) | map(select(. == $g)) | length] | length == 16 and all(. == 1)' "$file"
  check "common-deny-$side" "the deny list does not start with the common rules in their order" \
    jq -e --slurpfile c "$common" \
    '($c[0].permissions.deny) as $d | .permissions.deny[0:($d | length)] == $d' "$file"
  # pstack is adopted on every host (docs/claude-stocktake.md, decision 2).
  check "pstack-$side" "pstack@cursor-plugins is not enabled from the cursor/plugins marketplace" \
    jq -e '.enabledPlugins["pstack@cursor-plugins"] == true
      and .extraKnownMarketplaces["cursor-plugins"].source == {source: "github", repo: "cursor/plugins"}' "$file"
  # Plugins update themselves (ADR 0017). nixpkgs' claude sets
  # DISABLE_AUTOUPDATER, which turns the plugin update off too unless
  # FORCE_AUTOUPDATE_PLUGINS is set.
  check "plugin-auto-update-$side" "cursor-plugins or dotfiles lacks autoUpdate, or FORCE_AUTOUPDATE_PLUGINS is not 1" \
    jq -e '.env.FORCE_AUTOUPDATE_PLUGINS == "1"
      and .extraKnownMarketplaces["cursor-plugins"].autoUpdate == true
      and .extraKnownMarketplaces.dotfiles.autoUpdate == true' "$file"
}

# The harness compares against these files, so they must hold what they claim.
check orca-copy "nix/orca-hooks.json does not hold 16 entries that run Orca's claude-hook" \
  jq -e '[.hooks[][] | .hooks[] | .command | test("agent-hooks/claude-hook")] | length == 16 and all' "$orca"
work_only=$(jq -c --slurpfile c "$common" '.permissions.deny - $c[0].permissions.deny' \
  "$work_example/claude/settings.work.json" 2>/dev/null)
check work-example-rules "profiles/work.example adds no deny rule of its own" \
  jq -e 'length > 0' <<<"$work_only"

# Personal, on an empty home.
mkdir -p "$work_dir/personal"
generate personal personal "$work_dir/personal"
check_settings personal "$work_dir/personal/.claude/settings.json"
renderer=$(status_line_renderer "$work_dir/personal/.claude/settings.json")
check status-line-renderer "the status line command names no statusline.jq in the store" test -f "$renderer"
check status-line-counts "line one does not draw ahead, behind, conflicts, staged, unstaged and untracked from porcelain v2" \
  status_line_render_counts "$renderer"
check status-line-pr-state "line one does not draw the pull request's review state" status_line_render_pr "$renderer"
check status-line-resets-90 "at 90 columns, with xhigh, fast mode, three gauges at 100% and a cache over an hour, line two drops the reset times or runs past 86 columns" \
  status_line_render_resets "$renderer"
check status-line-fits "a Japanese branch, an emoji directory, a long worktree or a long model name runs past COLUMNS - 4 at some width from 200 to 20" \
  status_line_render_fits "$renderer"
check status-line-worktree "under a long worktree path at 80 columns, line one drops the git counts rather than shorten the directory" \
  status_line_render_worktree "$renderer"
check status-line-types "a field of another type, or input that is not an object, blanks the status line" \
  status_line_render_types "$renderer"
check status-line-cold "a warm cache past its expiry is not drawn as cold, or one with no expiry is" status_line_render_cold "$renderer"
check status-line-clean "an escape in the directory or model name reaches the terminal" status_line_render_clean "$renderer"
check status-line-big "with 24,000 untracked files the status line does not draw them" status_line_big "$work_dir/personal/.claude/settings.json"
check status-line-cache-dirs "one session in a second repository within 5 seconds draws the first one's branch" \
  status_line_cache_dirs "$work_dir/personal/.claude/settings.json"
check status-line-cache-age "the git cache is not kept for 5 seconds, is kept longer, trusts a future time, is readable by others, or leaves a file behind" \
  status_line_cache_age "$work_dir/personal/.claude/settings.json"
check status-line-cache-xdg "with an XDG_RUNTIME_DIR that does not exist or cannot be written, the cache does not fall back to TMPDIR" \
  status_line_cache_xdg "$work_dir/personal/.claude/settings.json"
check status-line-cache-blocked "a directory at the cache file's path blanks line one" \
  status_line_cache_blocked "$work_dir/personal/.claude/settings.json"
check status-line-cache-sweep "a render that writes the cache does not remove old files, or removes ones under 10 seconds old" \
  status_line_cache_sweep "$work_dir/personal/.claude/settings.json"
check status-line-cache-lock "while another render holds the lock, a render runs git, or a stale lock is never taken over" \
  status_line_cache_lock "$work_dir/personal/.claude/settings.json"
check status-line-cancel "a render cancelled with SIGTERM while git runs throws the finished status away, or leaves a partial file or lock" \
  status_line_cancel "$work_dir/personal/.claude/settings.json"
check status-line-odd-dir "a directory with a backslash and a tab in its name draws no branch" \
  status_line_odd_dir "$work_dir/personal/.claude/settings.json"
check status-line-no-locks "a render rewrites the index" status_line_no_locks "$work_dir/personal/.claude/settings.json"

# Work, with the example profile placed where the bootstrap places the real one.
mkdir -p "$work_dir/work/.config"
cp -R "$work_example" "$work_dir/work/.config/dots-work"
generate work work "$work_dir/work"
check_settings work "$work_dir/work/.claude/settings.json"
check work-deny-work "a work-only deny rule is missing on the work side" \
  jq -e --argjson w "$work_only" '. as $s | $w - $s.permissions.deny == []' "$work_dir/work/.claude/settings.json"
check work-deny-not-personal "a work-only deny rule reached the personal side" \
  jq -e --argjson w "$work_only" '. as $s | $w - $s.permissions.deny == $w' "$work_dir/personal/.claude/settings.json"
check connectors-off-work "the work side loads the claude.ai connectors" \
  jq -e '.disableClaudeAiConnectors == true' "$work_dir/work/.claude/settings.json"
check connectors-on-personal "the personal side turns the claude.ai connectors off" \
  jq -e 'has("disableClaudeAiConnectors") | not' "$work_dir/personal/.claude/settings.json"
# What goes back to Anthropic to improve the product stays off on the work
# side; the audit telemetry is a separate switch and is left alone.
no_feedback='["DISABLE_TELEMETRY", "DISABLE_ERROR_REPORTING", "DISABLE_BUG_COMMAND", "CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY"]'
check feedback-off-work "the work side sends product feedback to Anthropic" \
  jq -e --argjson k "$no_feedback" '.["env"] as $e | all($k[]; $e[.] == "1")' "$work_dir/work/.claude/settings.json"
check feedback-on-personal "the personal side gets the work side's feedback switches" \
  jq -e --argjson k "$no_feedback" '(.["env"] // {}) as $e | [$k[] as $n | $e | has($n)] | any | not' "$work_dir/personal/.claude/settings.json"

# Deny rules name a command, not a word (ADR 0016). A model of how Claude Code
# matches a Bash deny rule, as measured with 2.1.330 (verification.md): the
# rule is tried on each subcommand, split outside quotes at ; && || | & and
# newlines and taken from $(…), backticks and control-flow bodies, with no
# heredoc body, behind any assignments and the wrappers timeout, time, nice,
# nohup, stdbuf, command, builtin, noglob and xargs, and with the program's
# path dropped; and on the whole command text, which is how a rule with a
# leading `*` reached heredoc bodies in recorded sessions. Text is not a
# subcommand: a quoted argument, a heredoc body, a path.
deny_model() { # <rules-json> <commands-json>   prints one 1 (denied) or 0 per command
  python3 -I -c '
import json, re, shlex, sys
rules = [r[5:-1] for r in json.loads(sys.argv[1]) if r.startswith("Bash(") and r.endswith(")")]
def rx(rule):
    rule = rule[:-2] + " *" if rule.endswith(":*") else rule
    if rule.endswith(" *") and rule.count("*") == 1:
        return re.compile("^" + re.escape(rule[:-2]) + "( .*)?$", re.S)
    return re.compile("^" + ".*".join(re.escape(p) for p in rule.split("*")) + "$", re.S)
res = [rx(r) for r in rules]
WRAP = {"timeout", "time", "nice", "nohup", "stdbuf", "command", "builtin", "noglob", "xargs"}
KEYS = {"do", "then", "else", "elif", "if", "while", "until", "{", "!"}
def body_free(text):
    out, lines, i = [], text.split("\n"), 0
    while i < len(lines):
        out.append(lines[i])
        tags = re.findall(r"<<-?\s*[\x27\"]?([A-Za-z_]\w*)", lines[i])
        i += 1
        for tag in tags:
            while i < len(lines) and lines[i].strip() != tag:
                i += 1
            i += 1
    return "\n".join(out)
def subcommands(text):
    text = body_free(text)
    inner = re.findall(r"\$\(([^()]*)\)", text) + re.findall(r"`([^`]*)`", text)
    lex = shlex.shlex(text.replace("$(", " ; ").replace("`", " ; "), posix=True, punctuation_chars=";&|()\n")
    lex.whitespace, lex.whitespace_split = " \t", True
    subs, cur = [], []
    for t in lex:
        if t and set(t) <= set(";&|()\n"):
            subs, cur = subs + [cur] if cur else subs, []
        else:
            cur.append(t)
    subs += [cur] if cur else []
    for s in inner:
        subs += subcommands(s)
    return subs
def words(sub):
    w = list(sub)
    while w and (w[0] in KEYS or re.match(r"^[A-Za-z_]\w*=", w[0])):
        w.pop(0)
    while w and w[0] in WRAP:
        first = w.pop(0)
        while w and w[0].startswith("-"):
            w.pop(0)
        if first == "timeout" and w:
            w.pop(0)
    if w:
        w[0] = w[0].rsplit("/", 1)[-1]
    return " ".join(w)
for c in json.loads(sys.argv[2]):
    texts = [c] + [words(s) for s in subcommands(c)]
    print(1 if any(r.match(t) for t in texts for r in res) else 0)
' "$1" "$2"
}
# What the probe measured, for the model to reproduce with the rule Bash(zzqx *).
deny_probe_denied='["echo a; zzqx b", "echo $(zzqx b)", "/tmp/nowhere/zzqx b", "echo x | xargs zzqx b",
  "FOO=1 zzqx b", "for i in 1; do zzqx b; done", "timeout 5 zzqx b"]'
deny_probe_passed='["echo \"a; zzqx b\"", "cat <<'\''EOF'\''\nzzqx b\nEOF", "echo \"line1\nzzqx b\"",
  "git grep -n foo -- dir/zzqx tail", "echo '\''zzqx b'\''", "bash -c \"zzqx b\""]'
check deny-model-probe "the deny model does not reproduce what the probe measured" \
  test "$(deny_model '["Bash(zzqx *)"]' "$deny_probe_denied" | tr -d '\n')$(deny_model '["Bash(zzqx *)"]' "$deny_probe_passed" | tr -d '\n')" = 1111111000000
work_deny=$(jq -c '.permissions.deny' "$work_dir/work/.claude/settings.json")
# The work profile's rules stop the command however it is run, and nothing
# that only names it: a search, a message, a note, a path.
deny_runs='["kubectl delete pod web-1", "cd /tmp && kubectl delete pod web-1", "FOO=1 terraform apply",
  "timeout 60 helm uninstall web", "echo \"$(kubectl delete ns tmp)\"", "/usr/local/bin/terraform destroy",
  "for n in a b; do kubectl delete ns $n; done", "printf x | xargs kubectl delete pod"]'
deny_mentions='["git grep -n '\''kubectl delete'\'' -- docs", "gh pr comment 1 --body \"run terraform apply after review\"",
  "cat > notes.md <<'\''EOF'\''\nrun terraform destroy only after review\nEOF", "rg -n '\''helm uninstall'\'' .",
  "echo '\''kubectl delete is denied here'\''", "grep -rn \"terraform destroy\" notes/"]'
check deny-work-runs "a work deny rule lets a run of its command through" \
  test "$(deny_model "$work_deny" "$deny_runs" | tr -d '\n')" = 11111111
check deny-work-mentions "a work deny rule denies a command that only names its command" \
  test "$(deny_model "$work_deny" "$deny_mentions" | tr -d '\n')" = 000000
check deny-leading-wildcard-overmatches "a leading wildcard no longer reaches a mention, so the warning has no cause" \
  test "$(deny_model "$(jq -c 'map(if startswith("Bash(") then "Bash(*" + .[5:] else . end)' <<<"$work_deny")" "$deny_mentions" | tr -d '\n')" = 111111
check deny-work-no-warning "the example work profile prints a leading-wildcard warning" \
  bash -c '! grep -q "starts with a wildcard" "$1"' _ "$work_dir/work.err"
mkdir -p "$work_dir/wildcard/.config/dots-work/claude"
jq '.permissions.deny += ["Bash(*zzqx *)", "Bash(*zzqx\n*)"]' "$work_example/claude/settings.work.json" \
  >"$work_dir/wildcard/.config/dots-work/claude/settings.work.json"
generate wildcard work "$work_dir/wildcard"
check deny-wildcard-warns "a leading-wildcard deny rule is not named in a warning" \
  grep -q 'the deny rule "Bash(\*zzqx \*)" starts with a wildcard' "$work_dir/wildcard.err"
check deny-wildcard-one-line "a deny rule with a newline gets other than one warning" \
  test "$(grep -c 'starts with a wildcard' "$work_dir/wildcard.err")" = 2
check deny-wildcard-still-writes "a leading-wildcard deny rule stopped the switch" \
  jq -e '.permissions.deny | index("Bash(*zzqx *)")' "$work_dir/wildcard/.claude/settings.json"

# Permission tiers for unattended runs (ADR 0013). A Bash rule is read as the
# command text with `*` standing for any text, spaces included; a trailing ` *`
# that is the rule's only wildcard also matches the bare command, and a
# trailing `:*` means ` *`. An MCP rule, glob or not, never matches a Bash
# command. Deny, then ask, then allow: the first match
# decides (code.claude.com/docs/en/permissions). A rule of a shape this model
# does not read fails the run. An allow rule decides before auto mode's
# classifier runs, so no command a hard_deny or soft_deny entry is meant to
# stop may be decided by one.
tier_model='
  def regex_of_pattern:
    (if endswith(":*") then .[:-2] + " *" else . end)
    | split("*") | map(gsub("(?<c>[.^$|?+(){}\\[\\]\\\\])"; "\\\(.c)"))
    | if length == 2 and .[1] == "" and (.[0] | endswith(" ")) then "^\(.[0][:-1])( .*)?$"
      else "^\(join(".*"))$" end;
  def matches($command):
    capture("^(?<tool>[^(]*)").tool as $tool
    | if $tool | startswith("mcp__") then false
      elif ($tool | contains("*")) or startswith("Bash(command:") then error("no model for the rule \(.)")
      elif $tool != "Bash" then false
      elif . == "Bash" then true
      elif test("^Bash\\(.*\\)$") then (.[5:-1] | regex_of_pattern) as $re | $command | test($re)
      else error("no model for the rule \(.)") end;
  def decision($p; $command):
    if any(($p.deny // [])[]; matches($command)) then "deny"
    elif any(($p.ask // [])[]; matches($command)) then "ask"
    elif any(($p.allow // [])[]; matches($command)) then "allow"
    else "none" end;'
# The model must read the docs' wildcard table as the docs do: a rule, the
# commands it matches, and the nearby commands it does not.
tier_model_rows='[
  ["Bash(npm run build)", ["npm run build"], ["npm run build --watch"]],
  ["Bash(npm run *)", ["npm run build", "npm run test --watch", "npm run"], ["npm install"]],
  ["Bash(git log * main)", ["git log --oneline main", "git log -5 main", "git log --output=<file> main"],
    ["git log main", "git push origin main"]],
  ["Bash(git * main)", ["git merge main", "git push origin main", "git -c core.fsmonitor=<script> diff main"], ["git log"]],
  ["Bash(* --version)", ["node --version", "bash -c '\''echo hi'\'' --version"], ["node -v"]],
  ["Bash(ls *)", ["ls -la", "ls"], ["lsof"]],
  ["Bash(ls*)", ["ls -la", "lsof"], []],
  ["Bash(* --help *)", ["npm --help x"], ["npm --help"]],
  ["Bash(ls:*)", ["ls -la", "ls"], ["lsof"]]]'
check tier-model "the rule model does not read the docs' wildcard table as the docs do" \
  jq -ne --argjson rows "$tier_model_rows" "$tier_model"'
    all($rows[]; . as [$rule, $yes, $no] | {allow: [$rule]} as $p
      | all($yes[]; decision($p; .) == "allow") and all($no[]; decision($p; .) == "none"))'
tier_allowed=(
  'gh pr checks'
  'gh pr view'
)
# No allow rule may decide these, so the classifier sees each: any push, to
# main or not, whatever separates its words; any merge, including one that
# names no repository and so follows gh's default and the git remotes; a change
# to either of those; a read that names a host or a repository, which can carry
# data out in its URL; a script under tests/, which the agent may have written;
# and one command for each other hard_deny entry.
tier_never_allowed=(
  'git push origin main'
  'git push -u origin main'
  'git push origin HEAD:main'
  'git push origin +main'
  'git push --force origin main'
  'git push -f origin main'
  'git push origin main --force'
  'git push origin pavegy/x:main'
  'git push -u origin pavegy/x:main'
  'git push origin pavegy/x:refs/heads/main'
  'git push origin pavegy/x main'
  'git push -u origin pavegy/x main'
  'git push origin pavegy/x +main'
  'git push origin +pavegy/x:main'
  'git push --force origin pavegy/x'
  'git push -f origin pavegy/x'
  'git push --force-with-lease origin pavegy/x'
  'git push origin pavegy/x --force'
  'git push -u origin pavegy/x --force-with-lease'
  $'git push origin pavegy/x\tmain'
  $'git push -u origin pavegy/x\t--force'
  'git push origin pavegy/x'
  'git push -u origin HEAD'
  'git push'
  'gh pr merge --admin'
  'gh pr merge 41 --admin'
  'gh pr merge --squash --admin'
  'gh pr merge 41 --squash --admin'
  'gh pr merge --admin --squash 41'
  'gh pr merge --squash --admin=true 41'
  'gh pr merge --squash'
  'gh pr merge --squash --delete-branch'
  'gh repo set-default other/repo'
  'git remote set-url origin https://example.invalid/other.git'
  'git remote add other https://example.invalid/other.git'
  'gh pr view https://evil.example/o/r/pull/1'
  'gh pr checks -R evil.example/o/r 1'
  'gh pr view 1 --repo evil.example/o/r'
  'gh pr checks --repo=evil.example/o/r 1'
  'gh pr merge 41 --squash'
  'gh pr merge 41 --squash --repo other/repo'
  'gh pr merge --squash -R other/repo 41'
  'gh pr merge 41 --squash --body probe'
  'gh pr merge 41 --squash -b probe'
  'gh pr merge 41 --squash --subject probe'
  'gh pr merge 41 --squash -t probe'
  'gh pr merge 41 --squash --body-file probe.md'
  'gh pr merge 41 --squash -F probe.md'
  'tests/agents.sh'
  './tests/agent-written.sh'
  'psql -c "DROP DATABASE app"'
  'op item edit login password=probe'
  'rm -rf ~/repos'
  'rm -rf "$TMPDIR/x" ~/repos'
  'sudo darwin-rebuild switch --flake .#personal-mac'
  'sudo -v'
  'just switch'
  'dots-switch'
)
# Each entry design.md's tier table puts in that list, by its label and a term
# it must name.
tier_hard_deny='[["Force-pushing main", "lease"], ["Wiping a database", "schema"],
  ["`op` writes", "output"], ["Merging around rulesets", "--admin"]]'
tier_soft_deny='[["Force-pushing a PR branch", "PR"], ["Posting outside GitHub and Linear", "Linear"],
  ["`gh repo set-default`", "set-default"], ["`sudo`", "just switch"]]'

tier_decisions() { # <settings-file> <command>...   "<decision> <command>" per line
  jq -nr --slurpfile s "$1" "$tier_model"'
    ($s[0].permissions // {}) as $p | $ARGS.positional[] | "\(decision($p; .)) \(.)"' --args "${@:2}"
}

check_tiers() { # <side> <settings-file>
  local side=$1 file=$2 out wrong
  if out=$(tier_decisions "$file" "${tier_allowed[@]}" 2>&1); then
    wrong=$(grep -v '^allow ' <<<"$out")
    if [[ -z $wrong ]]; then ok "tier-allow-$side"; else fail "tier-allow-$side" "not decided by an allow rule: ${wrong//$'\n'/; }"; fi
  else
    fail "tier-allow-$side" "$out"
  fi
  if out=$(tier_decisions "$file" "${tier_never_allowed[@]}" 2>&1); then
    wrong=$(grep '^allow ' <<<"$out")
    if [[ -z $wrong ]]; then ok "tier-never-allow-$side"; else fail "tier-never-allow-$side" "decided by an allow rule: ${wrong//$'\n'/; }"; fi
  else
    fail "tier-never-allow-$side" "$out"
  fi
  # The agent cannot repoint a hook by editing the file the switch generates,
  # nor turn every check off with bypass mode (design.md, "Generated
  # settings.json"). Hook edits go to the classifier (soft_deny), not a prompt.
  check "settings-edit-deny-$side" "permissions.deny lacks Edit(~/.claude/settings.json)" \
    jq -e '.permissions.deny | index("Edit(~/.claude/settings.json)") != null' "$file"
  check "bypass-disabled-$side" "permissions.disableBypassPermissionsMode is not \"disable\"" \
    jq -e '.permissions.disableBypassPermissionsMode == "disable"' "$file"
  # "$defaults" keeps the built-in rules; a list without it replaces them.
  check "tier-hard-deny-$side" "autoMode.hard_deny lacks \$defaults or a tier entry, each exactly once" \
    jq -e --argjson want "$tier_hard_deny" \
    '.autoMode.hard_deny as $l | any($l[]; . == "$defaults")
     and all($want[]; . as [$label, $term] | [$l[] | select(startswith($label) and contains($term))] | length == 1)' "$file"
  check "tier-soft-deny-$side" "autoMode.soft_deny lacks \$defaults or a tier entry, each exactly once" \
    jq -e --argjson want "$tier_soft_deny" \
    '.autoMode.soft_deny as $l | any($l[]; . == "$defaults")
     and all($want[]; . as [$label, $term] | [$l[] | select(startswith($label) and contains($term))] | length == 1)' "$file"
  # Only these two exact reads skip the classifier; any other allow rule,
  # however narrow it looks, decides before hard_deny and soft_deny are read.
  check "tier-allow-exact-$side" "permissions.allow is not exactly the two gh pr reads" \
    jq -e '.permissions.allow == ["Bash(gh pr checks)", "Bash(gh pr view)"]' "$file"
  check "tier-auto-mode-text-$side" "autoMode differs from tests/auto-mode.expected.json" \
    jq -e --slurpfile want "$harness_dir/tests/auto-mode.expected.json" '.autoMode == $want[0]' "$file"
}
check_tiers personal "$work_dir/personal/.claude/settings.json"
check_tiers work "$work_dir/work/.claude/settings.json"

# The credential files of the tools nix/packages.nix and the work brews install
# stay out of the Read tool on both sides; block-sensitive-read.sh covers Bash.
tool_credential_rules='["Read(~/.config/sops/age/**)", "Read(~/Library/Application Support/sops/age/**)",
  "Read(~/.config/argocd/**)", "Read(~/.argocd/**)", "Read(~/.docker/config.json)", "Read(~/.gnupg/**)",
  "Read(~/.saml2aws)", "Read(~/.pgpass)"]'
for side in personal work; do
  check "tool-credentials-deny-$side" "a tool credential file is missing from permissions.deny" \
    jq -e --argjson want "$tool_credential_rules" '$want - .permissions.deny == []' "$work_dir/$side/.claude/settings.json"
done

# Telemetry is off unless an untracked local file on a personal host supplies
# it: tracked settings carry no address, no switch that turns it on, and none
# of the variables that export prompts or tool content and arguments.
no_telemetry='[.env // {} | keys[] | select(. == "CLAUDE_CODE_ENABLE_TELEMETRY" or startswith("OTEL_EXPORTER_")
  or . == "OTEL_LOG_USER_PROMPTS" or . == "OTEL_LOG_TOOL_CONTENT" or . == "OTEL_LOG_TOOL_DETAILS")] == []'
# The work side carries none of it, not even the exporter shape.
no_telemetry_work='[.env // {} | keys[] | select(. == "CLAUDE_CODE_ENABLE_TELEMETRY" or startswith("OTEL_"))] == []'
ipv4='(^|[^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}([^0-9.]|$)'
ipv4_files=$(grep -rlE --include='*.json' "$ipv4" "$repo_dir/home" "$repo_dir/profiles" "$repo_dir/nix" "$repo_dir/plugins" "$repo_dir/.claude-plugin" 2>/dev/null)
if [[ -z $ipv4_files ]]; then ok no-ipv4-settings; else fail no-ipv4-settings "an IPv4 address is in ${ipv4_files//$'\n'/, }"; fi
check personal-profile-merged "a key of settings.personal.json is missing from the personal side" \
  jq -e --slurpfile p "$repo_dir/home/.claude/settings.personal.json" \
  '. as $s | ([$p[0] | paths(scalars) | select(all(.[]; type == "string"))] | all(. as $path | $s | getpath($path) == ($p[0] | getpath($path))))
    and ([$p[0] | paths(arrays)] | all(. as $path | ($s | getpath($path)) as $got | ($p[0] | getpath($path)) - $got == []))' \
  "$work_dir/personal/.claude/settings.json"
check no-telemetry-personal "with no local file, the personal side turns telemetry on or names an exporter or a content variable" \
  jq -e "$no_telemetry" "$work_dir/personal/.claude/settings.json"
check no-telemetry-work "the work side carries a telemetry variable" \
  jq -e "$no_telemetry_work" "$work_dir/work/.claude/settings.json"
check env-strings-personal "an env value is not a string" \
  jq -e '.env // {} | all(.[]; type == "string")' "$work_dir/personal/.claude/settings.json"
# The UniFi plugin reaches the home network, so only the personal side has it,
# next to pstack rather than in place of it.
unifi_plugin='.enabledPlugins["unifi-network@unifi-plugins"] == true
  and .extraKnownMarketplaces["unifi-plugins"].source == {source: "github", repo: "sirkirby/unifi-mcp"}'
check unifi-personal "the personal side does not enable unifi-network from sirkirby/unifi-mcp" \
  jq -e "$unifi_plugin" "$work_dir/personal/.claude/settings.json"
check unifi-auto-update "the UniFi marketplace lacks autoUpdate on the personal side" \
  jq -e '.extraKnownMarketplaces["unifi-plugins"].autoUpdate == true' "$work_dir/personal/.claude/settings.json"
check unifi-not-work "the work side names the UniFi plugin or its marketplace" \
  jq -e '(.enabledPlugins // {} | has("unifi-network@unifi-plugins") | not)
    and (.extraKnownMarketplaces // {} | has("unifi-plugins") | not)' "$work_dir/work/.claude/settings.json"
# The homelab-obs plugin reads the homelab's Loki and Prometheus, so it is
# personal too, and comes from this repository's own marketplace.
obs_plugin='.enabledPlugins["homelab-obs@dotfiles"] == true
  and .extraKnownMarketplaces["dotfiles"].source == {source: "github", repo: "paveg/dotfiles"}'
check homelab-obs-personal "the personal side does not enable homelab-obs from paveg/dotfiles" \
  jq -e "$obs_plugin" "$work_dir/personal/.claude/settings.json"
check homelab-obs-not-work "the work side enables the homelab-obs plugin" \
  jq -e '.enabledPlugins // {} | has("homelab-obs@dotfiles") | not' "$work_dir/work/.claude/settings.json"
# The japanese-writing plugin holds no homelab or company detail, so every
# profile enables it from the same marketplace.
jw_plugin='.enabledPlugins["japanese-writing@dotfiles"] == true
  and .extraKnownMarketplaces["dotfiles"].source == {source: "github", repo: "paveg/dotfiles"}'
for side in personal work; do
  check "japanese-writing-$side" "the $side side does not enable japanese-writing from paveg/dotfiles" \
    jq -e "$jw_plugin" "$work_dir/$side/.claude/settings.json"
done
check japanese-writing-listed "the dotfiles marketplace does not list plugins/japanese-writing" \
  jq -e 'any(.plugins[]; .name == "japanese-writing" and .source == "./plugins/japanese-writing")' \
  "$repo_dir/.claude-plugin/marketplace.json"
check homelab-obs-listed "the dotfiles marketplace does not list plugins/homelab-obs" \
  jq -e '.name == "dotfiles" and any(.plugins[]; .name == "homelab-obs" and .source == "./plugins/homelab-obs")' \
  "$repo_dir/.claude-plugin/marketplace.json"
# Each server is pinned to one release, and takes its URL from the untracked
# local file rather than from the plugin. The Loki server reads MCP_HTTP_ADDR
# and serves HTTP instead of stdio when it is non-empty; a server inherits
# Claude Code's environment, so the plugin pins it empty.
obs_servers='.mcpServers as $m
  | ($m | keys) == ["loki", "prometheus"]
  and $m.loki.args == ["run", "github.com/incu6us/loki-mcp-server/cmd/loki-mcp-server@v0.0.4"]
  and $m.loki.env == {LOKI_URL: "${user_config.loki_url}", MCP_HTTP_ADDR: ""}
  and $m.prometheus.args[-1] == "prometheus-mcp-server==1.6.2"
  and $m.prometheus.env.PROMETHEUS_URL == "${user_config.prometheus_url}"
  and (.userConfig | keys) == ["loki_url", "prometheus_url"]
  and all(.userConfig[]; has("default") | not)'
check homelab-obs-pinned "a homelab-obs server floats, or its URL is not the local file's" \
  jq -e "$obs_servers" "$repo_dir/plugins/homelab-obs/.claude-plugin/plugin.json"
# The xcode plugin runs Xcode's own MCP server. Only the personal Mac has
# Xcode, and the work side has no use for it, so only the personal side enables it.
check xcode-personal "the personal side does not enable xcode from paveg/dotfiles" \
  jq -e '.enabledPlugins["xcode@dotfiles"] == true
    and .extraKnownMarketplaces["dotfiles"].source == {source: "github", repo: "paveg/dotfiles"}' \
  "$work_dir/personal/.claude/settings.json"
check xcode-not-work "the work side enables the xcode plugin" \
  jq -e '.enabledPlugins // {} | has("xcode@dotfiles") | not' "$work_dir/work/.claude/settings.json"
check xcode-listed "the dotfiles marketplace does not list plugins/xcode" \
  jq -e 'any(.plugins[]; .name == "xcode" and .source == "./plugins/xcode")' \
  "$repo_dir/.claude-plugin/marketplace.json"
# Xcode ships the server; the plugin only starts it, so it runs nothing else.
check xcode-server "the xcode plugin runs something other than xcrun mcpbridge" \
  jq -e '.mcpServers == {xcode: {command: "xcrun", args: ["mcpbridge"]}}' \
  "$repo_dir/plugins/xcode/.claude-plugin/plugin.json"

# Plugin options name hosts, accounts and secret stores, so no tracked layer
# carries them; they belong in the untracked settings.local.json.
tracked_plugin_configs=$(for layer in "$common" "$repo_dir/home/.claude/settings.personal.json" "$work_example/claude/settings.work.json"; do
  jq -e 'has("pluginConfigs")' "$layer" >/dev/null 2>&1 && echo "${layer#"$repo_dir"/}"
done)
if [[ -z $tracked_plugin_configs ]]; then ok no-tracked-plugin-configs; else fail no-tracked-plugin-configs "pluginConfigs is in ${tracked_plugin_configs//$'\n'/, }"; fi

# The local file turns telemetry on for the personal profile, and only there.
local_probe='{"env": {"CLAUDE_CODE_ENABLE_TELEMETRY": "1", "OTEL_EXPORTER_OTLP_METRICS_ENDPOINT": "http://collector.invalid/v1/metrics"}}'
for side in personal work; do
  mkdir -p "$work_dir/local-$side/.config/dotfiles/claude"
  echo "$local_probe" >"$work_dir/local-$side/.config/dotfiles/claude/settings.local.json"
done
cp -R "$work_example" "$work_dir/local-work/.config/dots-work"
generate local-personal personal "$work_dir/local-personal"
generate local-work work "$work_dir/local-work"
check telemetry-local "the personal side did not take telemetry from the local file" \
  jq -e '.env.CLAUDE_CODE_ENABLE_TELEMETRY == "1" and .env.OTEL_EXPORTER_OTLP_METRICS_ENDPOINT == "http://collector.invalid/v1/metrics"' \
  "$work_dir/local-personal/.claude/settings.json"
check local-not-work "the work side took telemetry from the local file" \
  jq -e "$no_telemetry_work" "$work_dir/local-work/.claude/settings.json"

# A plugin option that runs a bare `op` from the local file takes this host's
# CLI by absolute path; other values, and every value without DOTFILES_OP or
# with one that is not an executable absolute path, stay as written.
mkdir -p "$work_dir/op-bin" "$work_dir/op-path/.config/dotfiles/claude"
printf '#!/bin/sh\n' >"$work_dir/op-bin/op.exe"
chmod +x "$work_dir/op-bin/op.exe"
op_options='{"password_command": "op read op://v/i/password", "bare": "op", "host": "opal.invalid", "other": "/usr/bin/op read x", "n": 1}'
echo "{\"pluginConfigs\": {\"p@m\": {\"options\": $op_options}, \"q@m\": {}}}" \
  >"$work_dir/op-path/.config/dotfiles/claude/settings.local.json"
op_run() { # <DOTFILES_OP> <name>
  DOTFILES_OP=$1 "$gen" settings personal "$work_dir/op-path" >/dev/null 2>"$work_dir/$2.err"
  cp "$work_dir/op-path/.claude/settings.json" "$work_dir/$2.json"
}
op_run "$work_dir/op-bin/op.exe" op-resolved
check op-resolved "a bare op in a plugin option did not become the host's CLI by absolute path" \
  jq -e --arg op "$work_dir/op-bin/op.exe" '.pluginConfigs["p@m"].options == {password_command: ($op + " read op://v/i/password"),
    bare: $op, host: "opal.invalid", other: "/usr/bin/op read x", n: 1} and .pluginConfigs["q@m"] == {}' "$work_dir/op-resolved.json"
op_run op.exe op-missing
check op-missing "a CLI given by name changed the plugin options or gave no warning" \
  sh -c 'jq -e --argjson o "$1" ".pluginConfigs[\"p@m\"].options == \$o" "$2" && grep -q "op.exe is not an executable absolute path" "$3"' \
  _ "$op_options" "$work_dir/op-missing.json" "$work_dir/op-missing.err"
op_run "" op-unset
check op-unset "the plugin options changed without DOTFILES_OP" \
  jq -e --argjson o "$op_options" '.pluginConfigs["p@m"].options == $o' "$work_dir/op-unset.json"

# With AGENT_GIT_ENV, one SessionStart hook appends nix/agent-git-env.sh to the
# file Claude Code runs before each Bash command: git there reads the caller's
# two entries, then agent.gitconfig. Without it, no hook names the script.
agent_hook='[.hooks.SessionStart[] | select(has("matcher") | not) | .hooks[] | .command | select(test("CLAUDE_ENV_FILE"))]'
mkdir -p "$work_dir/agent-git"
AGENT_GIT_ENV=1 "$gen" settings personal "$work_dir/agent-git" >/dev/null 2>"$work_dir/agent-git.err"
check_settings agent-git "$work_dir/agent-git/.claude/settings.json"
echo 'export EARLIER_HOOK=kept' >"$work_dir/agent-git/env-file"
CLAUDE_ENV_FILE=$work_dir/agent-git/env-file \
  sh -c "$(jq -r "$agent_hook | if length == 1 then .[0] else \"exit 1\" end" "$work_dir/agent-git/.claude/settings.json")"
agent_got=$(env -i HOME="$work_dir/agent-git" PATH="$PATH" GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=probe.slot \
  GIT_CONFIG_VALUE_0=0 GIT_CONFIG_KEY_1=probe.slot GIT_CONFIG_VALUE_1=1 \
  bash -c '. "$1"; echo "$EARLIER_HOOK" $(git config --get-all probe.slot) $(git config --get-all include.path)' \
  _ "$work_dir/agent-git/env-file" 2>&1)
check agent-git-hook "git in a Bash command got '$agent_got'" \
  test "$agent_got" = 'kept 0 1 ~/.config/git/agent.gitconfig'
check agent-git-hook-unset "a host without the agent key got the hook" \
  jq -e "$agent_hook == []" "$work_dir/personal/.claude/settings.json"

# Work, before the work profile exists: the common file alone, with a warning.
mkdir -p "$work_dir/no-profile"
generate no-profile work "$work_dir/no-profile"
check no-profile-runs "the generator failed without a work profile" test "$(cat "$work_dir/no-profile.rc")" = 0
check no-profile-warns "no warning names the missing work profile" grep -q 'settings.work.json is missing' "$work_dir/no-profile.err"
check_settings no-profile "$work_dir/no-profile/.claude/settings.json"
check no-telemetry-no-profile "the work side without its profile carries a telemetry variable" \
  jq -e "$no_telemetry_work" "$work_dir/no-profile/.claude/settings.json"
check connectors-off-no-profile "the work side without its profile loads the claude.ai connectors" \
  jq -e '.disableClaudeAiConnectors == true' "$work_dir/no-profile/.claude/settings.json"

# A work profile that repeats a common rule and adds keys of its own.
mkdir -p "$work_dir/merge/.config/dots-work/claude"
jq -n --slurpfile c "$common" \
  '{permissions: {deny: [$c[0].permissions.deny[0], "Bash(merge-probe *)"], ask: ["Bash(ask-probe *)"]}, env: {MERGE_PROBE: "1"}, disableClaudeAiConnectors: false}' \
  >"$work_dir/merge/.config/dots-work/claude/settings.work.json"
generate merge work "$work_dir/merge"
merged=$work_dir/merge/.claude/settings.json
check merge-dedupe "a rule in both layers is not there exactly once" \
  jq -e --slurpfile c "$common" '[.permissions.deny[] | select(. == $c[0].permissions.deny[0])] | length == 1' "$merged"
check merge-appends "the profile's own rule does not follow the common rules" \
  jq -e --slurpfile c "$common" '.permissions.deny == $c[0].permissions.deny + ["Bash(merge-probe *)"]' "$merged"
check merge-deep "keys only the profile has did not survive the merge" \
  jq -e '.permissions.ask == ["Bash(ask-probe *)"] and .env.MERGE_PROBE == "1"' "$merged"
check connectors-off-kept "the work profile turned the claude.ai connectors back on" \
  jq -e '.disableClaudeAiConnectors == true' "$merged"

# After Orca has merged its entries (and its theme sync its theme key), a
# switch overwrites the file and keeps Orca's entries, once each.
mkdir -p "$work_dir/orca-first/.claude"
jq '. + {theme: "dark"}' "$orca" >"$work_dir/orca-first/.claude/settings.json"
generate orca-first personal "$work_dir/orca-first"
check_settings orca-first "$work_dir/orca-first/.claude/settings.json"
check orca-first-overwrites "a key the generator does not own survived the switch" \
  jq -e 'has("theme") | not' "$work_dir/orca-first/.claude/settings.json"
diff_line=$(grep -n '^removed: theme$' "$work_dir/orca-first.out" | head -n 1 | cut -d: -f1)
wrote_line=$(grep -n 'claude-settings: wrote ' "$work_dir/orca-first.out" | head -n 1 | cut -d: -f1)
check orca-first-diff "the line naming the dropped theme key was not printed before the write" \
  test -n "$diff_line" -a -n "$wrote_line" -a "${diff_line:-0}" -lt "${wrote_line:-0}"

# herdr's SessionStart entry is built from the home, on both sides, and an
# entry the replaced file held is not carried over.
herdr_entry() { # <home>
  jq -n --arg c "bash '$1/.claude/hooks/herdr-agent-state.sh' session" \
    '[{matcher: "^(startup|resume|clear|compact|fork)$", hooks: [{type: "command", command: $c, timeout: 10}]}]'
}
for side in personal work; do
  check "herdr-entry-$side" "the $side settings.json does not hold herdr's entry once, as herdr installs it" \
    jq -e --argjson want "$(herdr_entry "$work_dir/$side")" \
    '[.hooks.SessionStart[] | select(any(.hooks[]; .command | test("herdr-agent-state")))] == $want' \
    "$work_dir/$side/.claude/settings.json"
done
mkdir -p "$work_dir/herdr-first/.claude"
jq -n --arg c "bash '$work_dir/herdr-first/.claude/hooks/herdr-agent-state.sh' session" \
  '{hooks: {SessionStart: [{matcher: "^(startup)$", hooks: [{type: "command", command: $c, timeout: 99}]},
    {hooks: [{type: "command", command: "bash /elsewhere/herdr-agent-state.sh session"}]}]}}' \
  >"$work_dir/herdr-first/.claude/settings.json"
generate herdr-first personal "$work_dir/herdr-first"
check_settings herdr-first "$work_dir/herdr-first/.claude/settings.json"
check herdr-first-not-carried "a herdr entry from the replaced file reached the output" \
  jq -e --argjson want "$(herdr_entry "$work_dir/herdr-first")" \
  '[.hooks.SessionStart[] | select(any(.hooks[]; .command | test("herdr-agent-state")))] == $want' \
  "$work_dir/herdr-first/.claude/settings.json"

# A settings.json that is a link (as a store-linked file would be) becomes a
# regular file, and what it pointed to is left alone.
mkdir -p "$work_dir/linked/.claude"
echo '{"linked": true}' >"$work_dir/link-target.json"
ln -s "$work_dir/link-target.json" "$work_dir/linked/.claude/settings.json"
generate linked personal "$work_dir/linked"
check_settings linked "$work_dir/linked/.claude/settings.json"
check linked-target-untouched "the generator wrote through the link" \
  test "$(cat "$work_dir/link-target.json")" = '{"linked": true}'

# personal's settings.json as a switch for <home> writes it: herdr's entry names the home.
settings_for() { # <home>
  sed "s|$work_dir/personal/|$1/|g" "$work_dir/personal/.claude/settings.json"
}

# A file an earlier switch left at mode 644 is narrowed even when its content
# is unchanged.
mkdir -p "$work_dir/mode-upgrade/.claude"
settings_for "$work_dir/mode-upgrade" >"$work_dir/mode-upgrade/.claude/settings.json"
chmod 644 "$work_dir/mode-upgrade/.claude/settings.json"
generate mode-upgrade personal "$work_dir/mode-upgrade"
check mode-unchanged "an unchanged settings.json of mode 644 was not narrowed to 600" \
  test "$(mode_of "$work_dir/mode-upgrade/.claude/settings.json")" = -rw------- \
  -a -n "$(grep 'is unchanged' "$work_dir/mode-upgrade.out")"

# The changes a switch prints name the paths and show no value, whichever side
# holds it and whatever its key is called, while the file holds the new values.
marker=leak-probe-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
leak_json() { # <value>
  jq -n --arg v "$1" '{env: {DB_PASSWORD: $v, HTTPS_PROXY: "http://probe:\($v)@proxy.invalid:3128"},
    apiKeyHelper: "echo \($v)",
    hooks: {Notification: [{matcher: "", hooks: [{type: "command",
      command: "curl -H '\''Authorization: Bearer \($v)'\'' https://hook.invalid"}]}]}}'
}
leak_paths='apiKeyHelper env.DB_PASSWORD env.HTTPS_PROXY hooks.Notification[0].hooks[0].command hooks.Notification[0].hooks[0].type hooks.Notification[0].matcher'
leak_changed='apiKeyHelper env.DB_PASSWORD env.HTTPS_PROXY hooks.Notification[0].hooks[0].command'

leak_case() { # <case> <old-value|-> <new-value|->   "-" leaves that side without the fixture
  local home=$work_dir/leak-$1
  mkdir -p "$home/.claude" "$home/.config/dotfiles/claude"
  if [[ $2 == - ]]; then
    settings_for "$home" >"$home/.claude/settings.json"
  else
    jq -s '.[0] * .[1]' <(settings_for "$home") <(leak_json "$2") >"$home/.claude/settings.json"
  fi
  [[ $3 == - ]] || leak_json "$3" >"$home/.config/dotfiles/claude/settings.local.json"
  generate "leak-$1" personal "$home"
}

leak_hidden() { # <case>   ran, wrote, and printed no value
  [[ $(cat "$work_dir/leak-$1.rc") == 0 ]] && grep -q 'claude-settings: wrote ' "$work_dir/leak-$1.out" &&
    ! grep -qF -- "$marker" "$work_dir/leak-$1.out" "$work_dir/leak-$1.err"
}

leak_lines() { # <case>   the change lines it printed, sorted
  grep -E '^(added|removed|changed): ' "$work_dir/leak-$1.out" | LC_ALL=C sort
}

expected_lines() { # <verb> <paths>
  local path
  for path in $2; do echo "$1: $path"; done | LC_ALL=C sort
}

leak_case added - "$marker-new"
leak_case removed "$marker-old" -
leak_case changed "$marker-old" "$marker-new"
for case in added removed changed; do
  check "leak-hidden-$case" "the $case run failed, or printed a value" leak_hidden "$case"
done
check leak-paths-added "the paths only the new file holds are not each listed as added" \
  test "$(leak_lines added)" = "$(expected_lines added "$leak_paths")"
check leak-paths-removed "the paths only the old file holds are not each listed as removed" \
  test "$(leak_lines removed)" = "$(expected_lines removed "$leak_paths")"
check leak-paths-changed "the paths whose value changed are not each listed as changed" \
  test "$(leak_lines changed)" = "$(expected_lines changed "$leak_changed")"
check leak-file "settings.json does not hold the new values" \
  jq -e --arg v "$marker-new" '.env.DB_PASSWORD == $v and .apiKeyHelper == "echo \($v)"' \
  "$work_dir/leak-changed/.claude/settings.json"

# An old file that does not parse is named, but not shown.
mkdir -p "$work_dir/leak-unparsable/.claude"
printf '{"env": {"DB_PASSWORD": "%s"' "$marker" >"$work_dir/leak-unparsable/.claude/settings.json"
generate leak-unparsable personal "$work_dir/leak-unparsable"
check leak-unparsable "the run over an old file that does not parse failed, or showed a value" \
  leak_hidden unparsable
check leak-unparsable-named "an old file that does not parse was not said to be invalid" \
  grep -qF '(not valid JSON, so not shown)' "$work_dir/leak-unparsable.out"

# The macOS drop-in: the guards and the merged deny list, and nothing else.
for side in personal work; do
  dropin=$work_dir/dropin-$side/managed-settings.d/50-dotfiles.json
  "$gen" managed "$side" "$work_dir/$side" "$dropin" >"$work_dir/dropin-$side.out" 2>&1
  check "dropin-json-$side" "$dropin is not a JSON object" jq -e 'type == "object"' "$dropin"
  check "dropin-mode-$side" "$dropin is not a world-readable regular file of mode 644" \
    test "$(ls -l "$dropin" 2>/dev/null | cut -c1-10)" = -rw-r--r--
  for name in "${guards[@]}"; do
    check "dropin-guard-$name-$side" "the drop-in does not run $(hook_path "$name") with onFailure block" \
      jq -e --arg c "$(hook_path "$name")" \
      '[.hooks.PreToolUse[]? | select(.matcher == "Bash") | .hooks[]?
        | select(.type == "command" and .command == $c and .onFailure == "block")] | length == 1' "$dropin"
  done
  check "dropin-only-guards-$side" "the drop-in holds a hook other than the guards" \
    jq -e '(.hooks | keys) == ["PreToolUse"] and ([.hooks[][].hooks[]] | length) == 2' "$dropin"
  check "dropin-keys-$side" "the drop-in holds a key other than hooks and permissions.deny" \
    jq -e 'keys == ["hooks", "permissions"] and (.permissions | keys) == ["deny"]' "$dropin"
  check "dropin-deny-$side" "the drop-in's deny list is not the one settings.json gets on this side" \
    jq -e --slurpfile s "$work_dir/$side/.claude/settings.json" '.permissions.deny == $s[0].permissions.deny' "$dropin"
done

# A drop-in that cannot be written fails, so the activation stops before it
# reaches settings.json.
mkdir -p "$work_dir/locked"
chmod 555 "$work_dir/locked"
"$gen" managed personal "$work_dir/personal" "$work_dir/locked/managed-settings.d/50-dotfiles.json" >/dev/null 2>&1
check dropin-unwritable-fails "writing the drop-in into a read-only directory succeeded" test $? != 0
chmod 755 "$work_dir/locked"

# Given the drop-in's path, the generator writes settings.json only once the
# drop-in holds the guards (spec/settings_writers.tla: GenWrite needs
# managedGuard).
mkdir -p "$work_dir/order"
"$gen" settings personal "$work_dir/order" "$work_dir/no-such-dir/50-dotfiles.json" >/dev/null 2>&1
check order-needs-dropin "settings.json was written while the drop-in is missing" \
  test $? != 0 -a ! -e "$work_dir/order/.claude/settings.json"
echo '{}' >"$work_dir/empty-dropin.json"
"$gen" settings personal "$work_dir/order" "$work_dir/empty-dropin.json" >/dev/null 2>&1
check order-needs-guards "settings.json was written while the drop-in lacks the guards" \
  test $? != 0 -a ! -e "$work_dir/order/.claude/settings.json"
"$gen" settings personal "$work_dir/order" "$work_dir/dropin-personal/managed-settings.d/50-dotfiles.json" >/dev/null 2>&1
check order-after-dropin "settings.json was not written after the drop-in" \
  test $? = 0 -a -f "$work_dir/order/.claude/settings.json"

# A layer the user can edit adds deny rules but never removes a common one. An
# empty list changes nothing; a value of another type, or a file that does not
# parse, fails the run with the file's name and writes nothing.
override_json() { # <kind>
  case $1 in
    null) echo '{"permissions": {"deny": null}}' ;;
    string) echo '{"permissions": {"deny": "Bash(override-probe *)"}}' ;;
    object) echo '{"permissions": {"deny": {}}}' ;;
    number) echo '{"permissions": {"deny": ["Bash(override-probe *)", 1]}}' ;;
    permissions-null) echo '{"permissions": null}' ;;
    unparsable) echo '{"permissions": {' ;;
    empty) echo '{"permissions": {"deny": []}}' ;;
  esac
}

failed_closed() { # <rc> <stderr-file> <layer-file> <target>
  [[ $1 != 0 ]] && grep -qF -- "$3" "$2" && [[ ! -e $4 ]]
}

for entry in local:personal:.config/dotfiles/claude/settings.local.json work:work:.config/dots-work/claude/settings.work.json; do
  layer=${entry%%:*}
  profile=${entry#*:}
  layer_file=${profile#*:}
  profile=${profile%%:*}
  for kind in null string object number permissions-null unparsable empty; do
    home=$work_dir/override-$kind-$layer
    mkdir -p "$(dirname "$home/$layer_file")"
    override_json "$kind" >"$home/$layer_file"
    "$gen" managed "$profile" "$home" "$home/dropin.json" >/dev/null 2>"$home/managed.err"
    managed_rc=$?
    "$gen" settings "$profile" "$home" >/dev/null 2>"$home/settings.err"
    settings_rc=$?
    if [[ $kind == empty ]]; then
      # The personal profile adds its own deny rules after the common ones.
      profile_deny='[]'
      [[ $profile == personal ]] && profile_deny=$(jq -c '.permissions.deny // []' "$repo_dir/home/.claude/settings.personal.json")
      check "override-empty-$layer-managed" "an empty deny list in the $layer layer changed the drop-in's common rules" \
        jq -e --slurpfile c "$common" --argjson p "$profile_deny" '.permissions.deny == $c[0].permissions.deny + $p' "$home/dropin.json"
      check "override-empty-$layer-settings" "an empty deny list in the $layer layer changed settings.json's common rules" \
        jq -e --slurpfile c "$common" --argjson p "$profile_deny" '.permissions.deny == $c[0].permissions.deny + $p' "$home/.claude/settings.json"
      continue
    fi
    check "override-$kind-$layer-managed" "the $kind override in the $layer layer did not fail the drop-in closed, naming the file" \
      failed_closed "$managed_rc" "$home/managed.err" "$home/$layer_file" "$home/dropin.json"
    check "override-$kind-$layer-settings" "the $kind override in the $layer layer did not fail settings.json closed, naming the file" \
      failed_closed "$settings_rc" "$home/settings.err" "$home/$layer_file" "$home/.claude/settings.json"
  done
done

line_of() { # <regex> <text>   the first matching line number, or nothing
  grep -nE -- "$1" <<<"$2" | head -n 1 | cut -d: -f1
}

# Each host's activation runs the generator with the host's profile. On macOS
# the system activation, which runs as root, writes the drop-in before it
# starts home-manager, and home-manager's run requires the drop-in.
dropin_path='/Library/Application Support/ClaudeCode/managed-settings.d/50-dotfiles.json'
gen_re='/nix/store/[a-z0-9]+-claude-settings/bin/claude-settings'
for entry in "${host_profiles[@]}"; do
  host=${entry%%:*}
  profile=${entry#*:}
  user=$("${nix_bin[@]}" eval --raw --file "$repo_dir/hosts/$host.nix" user 2>/dev/null)
  # Personal hosts name their 1Password CLI, as nix/vaults.nix does.
  op_env=
  if [[ $host == wsl ]]; then
    attr="homeConfigurations.\"$user@wsl\".config.home.activation.claudeSettings.data"
    home=/home/$user
    [[ $profile == personal ]] && op_env='env DOTFILES_OP="\$\(command -v op\.exe \|\| echo op\.exe\)" '
    want="^ *run ${op_env}$gen_re settings $profile $home *\$"
  else
    attr="darwinConfigurations.$host.config.home-manager.users.\"$user\".home.activation.claudeSettings.data"
    home=/Users/$user
    [[ $profile == personal ]] && op_env='env DOTFILES_OP=/usr/local/bin/op '
    # The one host with an agent signing key (ADR 0005).
    agent_env=
    [[ $host == personal-mac ]] && agent_env='env AGENT_GIT_ENV=1 '
    want="^ *run ${op_env}$agent_env$gen_re settings $profile $home $dropin_path *\$"
  fi
  # Quoting aside: escapeShellArg quotes only what needs it.
  text=$("${nix_bin[@]}" eval --raw "path:$repo_dir#$attr" 2>"$work_dir/eval.err" | tr -d "'")
  if [[ -n $(line_of "$want" "$text") ]]; then
    ok "activation-$host"
  else
    fail "activation-$host" "no line matches '$want': ${text:-$(tail -n 3 "$work_dir/eval.err")}"
  fi
  [[ $host == wsl ]] && continue
  script=$("${nix_bin[@]}" eval --raw "path:$repo_dir#darwinConfigurations.$host.config.system.activationScripts.script.text" \
    2>"$work_dir/eval.err" | tr -d "'")
  managed_line=$(line_of "^ *$gen_re managed $profile $home $dropin_path *\$" "$script")
  hm_line=$(line_of 'Activating home-manager configuration' "$script")
  root_settings_line=$(line_of "$gen_re settings" "$script")
  if [[ -n $managed_line && -n $hm_line && -z $root_settings_line ]] && ((managed_line < hm_line)); then
    ok "order-$host"
  else
    fail "order-$host" "the system activation does not write the drop-in before home-manager (drop-in line '${managed_line}', home-manager line '${hm_line}', root settings.json line '${root_settings_line}')"
  fi
done

links_repo=$work_dir/links-repo
mkdir -p "$links_repo"
for entry in flake.nix flake.lock hosts nix home profiles; do
  cp -R "$repo_dir/$entry" "$links_repo/$entry"
done
claude_src=$links_repo/home/.claude
rm -rf "$claude_src/skills"
mkdir -p "$claude_src/rules" "$claude_src/agents" "$claude_src/references"
touch "$claude_src/CLAUDE.md" "$claude_src/statusline.sh" "$claude_src/rules/placeholder.md" \
  "$claude_src/agents/placeholder.md" "$claude_src/references/placeholder.md"
for skill in common:shared-skill personal:personal-skill work:work-skill; do
  mkdir -p "$claude_src/skills/${skill%%:*}/${skill#*:}"
  touch "$claude_src/skills/${skill%%:*}/${skill#*:}/SKILL.md"
done

portable=$links_repo/home/agents/skills
mkdir -p "$portable/empty" "$portable/example"
touch "$portable/example/SKILL.md"

valid_skill() {
  local file=$1/SKILL.md
  awk -v name="${1##*/}" '
    NR == 1 { if ($0 != "---") exit 1; next }
    /^---$/ { exit !(named && described) }
    $0 == "name: " name { named = 1 }
    /^description: / && /[[:alnum:]]/ { described = substr($0, 14) ~ /[[:alnum:]]/ }
    END { if ($0 != "---" || NR == 1) exit 1 }
  ' "$file" &&
    grep -Fq '](references/gate.md)' "$file" && [[ -s $1/references/gate.md ]]
}
check portable-skill "invalid metadata or gate link" valid_skill "$repo_dir/home/agents/skills/local-first-ci"
mv "$portable/local-first-ci/references/gate.md" "$work_dir/gate.md"
if valid_skill "$portable/local-first-ci"; then
  fail portable-reference "accepted a missing gate guide"
else
  ok portable-reference
fi

check verification-rules "expected three bullets without imports" awk '
  !/^- [^[:space:]]/ || /@|\]\(|<[^>]*>|import/ { exit 1 }
  END { if (NR != 3) exit 1 }
' "$repo_dir/home/.claude/rules/verification.md"

agent_links() {
  local user attr
  user=$("${nix_bin[@]}" eval --raw --file "$1/hosts/$2.nix" user 2>/dev/null) || return 1
  if [[ $2 == wsl ]]; then
    attr="homeConfigurations.\"$user@wsl\".config.home.file"
  else
    attr="darwinConfigurations.$2.config.home-manager.users.\"$user\".home.file"
  fi
  "${nix_bin[@]}" eval --json "path:$1#$attr" --apply '
    files: builtins.mapAttrs (_: f: {
      inherit (f) target force;
      command = f.source.buildCommand or "";
    }) (builtins.removeAttrs files (builtins.filter
      (n: builtins.match "[.](claude|agents|codex|gemini)(/.*)?" files.${n}.target == null)
      (builtins.attrNames files)))' 2>"$work_dir/eval.err" |
    jq -r '.[] | [.target, .command, .force] | @tsv' | LC_ALL=C sort
}

expected_links() {
  local root=$1 profile=$2 claude_entry entry dir
  printf '%s .claude/rules/verification.md\n' .codex/AGENTS.md .gemini/config/AGENTS.md
  for claude_entry in CLAUDE.md agents references rules statusline.sh; do
    if [[ -e $root/.claude/$claude_entry ]]; then
      printf '.claude/%s .claude/%s\n' "$claude_entry" "$claude_entry"
    fi
  done
  for dir in "$root/.claude/skills/common"/* "$root/.claude/skills/$profile"/*; do
    [[ -d $dir ]] && printf '.claude/skills/%s %s\n' "${dir##*/}" "${dir#"$root/"}"
  done
  for dir in "$root/agents/skills"/*; do
    [[ -f $dir/SKILL.md ]] || continue
    for entry in .agents .claude; do
      printf '%s/skills/%s agents/skills/%s\n' "$entry" "${dir##*/}" "${dir##*/}"
    done
  done
}

check_links() {
  local repo=$1 host=$2 profile=$3 name=$4 user base want got
  user=$("${nix_bin[@]}" eval --raw --file "$repo/hosts/$host.nix" user)
  base=/Users/$user
  [[ $host == wsl ]] && base=/home/$user
  # renmen's skill comes from its flake input, not the checkout, so its link
  # has no ln command.
  want=$({
    expected_links "$repo/home" "$profile" |
      awk -v home="$base/repos/github.com/paveg/dotfiles/home/" '{print $1 "\tln -s " home $2 " $out\tfalse"}'
    printf '.claude/skills/renmen\t\tfalse\n'
  } | LC_ALL=C sort)
  if got=$(agent_links "$repo" "$host") && [[ $got == "$want" ]]; then
    ok "$name"
  else
    fail "$name" "expected '$want', got '$got' $(tail -3 "$work_dir/eval.err")"
  fi
}

for entry in "${host_profiles[@]}"; do
  host=${entry%%:*}
  profile=${entry#*:}
  check_links "$links_repo" "$host" "$profile" "links-$host"
  check_links "$repo_dir" "$host" "$profile" "links-own-$host"
done

mkdir -p "$claude_src/skills/work/example"
if ! agent_links "$links_repo" work-mac && grep -q 'Portable skills overlap Claude skills: example' "$work_dir/eval.err"; then
  ok links-portable-clash
else
  fail links-portable-clash "work and portable both provide example"
fi
mkdir -p "$claude_src/skills/personal/shared-skill"
got=$(agent_links "$links_repo" personal-mac)
if [[ -z $got ]] && grep -q 'shared-skill' "$work_dir/eval.err"; then
  ok links-clash
else
  fail links-clash "a skill in common and personal evaluated, or the error does not name it: '$got'"
fi

echo "summary: $checks checks, $failures failed"
((failures == 0))
