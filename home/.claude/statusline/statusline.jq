# Draws Claude Code's status line from the session JSON on stdin: two lines,
# each the widest variant that fits in $cols - 4 columns.
# Arguments: $cols (terminal width), $now (epoch seconds), $home (HOME), and
# $git (the output of `git status --porcelain=v2 --branch`, empty outside a
# repository).

# Tokyo Night, always as 24-bit colour: a TERM that names 256 colours, as
# over SSH, must not change it.
def fg($r; $g; $b): "\u001b[38;2;\($r);\($g);\($b)m";
def blue: fg(122; 162; 247);
def green: fg(158; 206; 106);
def purple: fg(187; 154; 247);
def cyan: fg(125; 207; 255);
def teal: fg(42; 195; 222);
def yellow: fg(224; 175; 104);
def red: fg(247; 118; 142);
def orange: fg(255; 158; 100);
def text: fg(192; 202; 245);
def dim: fg(86; 95; 137);
def track: fg(59; 66; 97);
def paint($colour; $s): $colour + $s + "\u001b[0m";

# Nerd Font icons (Material Design and Octicons), by code point.
def icon($cp): [$cp] | implode;
def i_dir: icon(61564);       # U+F07C folder open
def i_branch: icon(62488);    # U+F418 git branch
def i_pr: icon(62471);        # U+F407 git pull request
def i_tree: icon(984645);     # U+F0645 file tree (worktree)
def i_model: icon(984745);    # U+F06A9 robot
def i_effort: icon(984261);   # U+F04C5 speedometer
def i_fast: icon(61671);      # U+F0E7 bolt
def i_ctx: icon(983899);      # U+F035B memory
def i_5h: icon(984351);       # U+F051F timer sand
def i_7d: icon(983277);       # U+F00ED calendar
def i_cache: icon(983484);    # U+F01BC database
def i_ok: icon(61452);        # U+F00C check
def i_changes: icon(61453);   # U+F00D close
def i_pending: icon(62529);   # U+F441 eye
def i_draft: icon(984043);    # U+F03EB pencil
def i_pie($p): icon(985758 + ([[(($p * 8 + 99) / 100 | floor), 1] | max, 8] | min) - 1);  # U+F0A9E..U+F0AA5 circle slices

# Columns a line takes on screen: colours and OSC 8 links take none, East
# Asian wide characters and emoji take two, anything else (icons included) one.
def width:
  gsub("\u001b\\[[0-9;]*m"; "") | gsub("\u001b\\]8;;[^\u001b]*\u001b\\\\"; "")
  | explode
  | map(if (. >= 4352 and . <= 4447) or (. >= 11904 and . <= 42191) or (. >= 44032 and . <= 55203)
          or (. >= 63744 and . <= 64255) or (. >= 65040 and . <= 65049) or (. >= 65072 and . <= 65135)
          or (. >= 65280 and . <= 65376) or (. >= 65504 and . <= 65510)
          or (. >= 127744 and . <= 129791) or (. >= 131072 and . <= 262141)
        then 2 else 1 end)
  | add // 0;
# The first variant that fits, or the last when none does.
def fit($max): (map(select(width <= $max)) | first) // last;

def pad2: tostring | if length < 2 then "0" + . else . end;
def span: [., 0] | max | floor
  | if . < 3600 then "\(. / 60 | floor)m"
    elif . < 86400 then "\(. / 3600 | floor)h\(. % 3600 / 60 | floor | pad2)m"
    else "\(. / 86400 | floor)d\(. % 86400 / 3600 | floor | pad2)h" end;
def level($p): if $p >= 80 then red elif $p >= 60 then yellow else green end;
def bar($p; $w):
  ([[($p * $w / 100 + 0.5 | floor), 0] | max, $w] | min) as $n
  | paint(level($p); [range($n)] | map("━") | join("")) + paint(track; [range($w - $n)] | map("━") | join(""));
# ~/repos/github.com/paveg/dotfiles -> ~/r/g/p/dotfiles
def fish:
  (if $home != "" and (. == $home or startswith($home + "/")) then "~" + .[($home | length):] else . end)
  | split("/") | (.[:-1] | map(if startswith(".") then .[0:2] else .[0:1] end)) + [.[-1]] | join("/");
def link($url; $s): if $url then "\u001b]8;;\($url)\u001b\\" + $s + "\u001b]8;;\u001b\\" else $s end;

def git_info:
  ($git | split("\n")) as $l
  | ($l | map(select(startswith("# branch.oid ")) | .[13:]) | first) as $oid
  | ($l | map(select(startswith("# branch.head ")) | .[14:]) | first) as $head
  | if $oid == null then null else {
      branch: (if $head == "(detached)" then $oid[0:7] else $head end),
      ab: (($l | map(select(startswith("# branch.ab ")) | .[12:] | split(" ") | map(.[1:] | tonumber)) | first) // [0, 0]),
      staged: ($l | map(select(test("^[12] [^.]"))) | length),
      unstaged: ($l | map(select(test("^[12] .[^.]"))) | length),
      untracked: ($l | map(select(startswith("? "))) | length),
      conflicts: ($l | map(select(startswith("u "))) | length)
    } end;

def line1($max):
  git_info as $g
  | (" " + paint(blue; i_dir + " " + ((.workspace.current_dir // .cwd // "") | fish))
     + (if .worktree.name then "  " + paint(teal; i_tree + " " + .worktree.name) else "" end)) as $where
  | (if $g then [
        (if $g.ab[0] > 0 then paint(cyan; "⇡\($g.ab[0])") else empty end),
        (if $g.ab[1] > 0 then paint(cyan; "⇣\($g.ab[1])") else empty end),
        (if $g.conflicts > 0 then paint(red; "✗\($g.conflicts)") else empty end),
        (if $g.staged > 0 then paint(green; "+\($g.staged)") else empty end),
        (if $g.unstaged > 0 then paint(yellow; "~\($g.unstaged)") else empty end),
        (if $g.untracked > 0 then paint(dim; "?\($g.untracked)") else empty end)
      ] | join(" ") else "" end) as $counts
  | (.pr // {}) as $pr
  | (if $pr.number then
       paint(teal; link($pr.url; i_pr + " #\($pr.number)"))
       + ({approved: paint(green; " " + i_ok), changes_requested: paint(red; " " + i_changes),
           pending: paint(yellow; " " + i_pending), draft: paint(dim; " " + i_draft)}[$pr.review_state // ""] // "")
     else "" end) as $prpart
  | def build($b; $c; $p): $where
      + (if $g then "  " + paint(purple; i_branch + " " + $b) + (if $c != "" then " " + $c else "" end) else "" end)
      + (if $p != "" then "  " + $p else "" end);
    # A branch cut to the room left, or null when under 12 columns are left.
    def cut($c; $p): ($max - (build(""; $c; $p) | width)) as $room
      | if $g == null then "" elif ($g.branch | length) <= $room then $g.branch
        elif $room >= 12 then $g.branch[0:$room - 1] + "…" else null end;
    [[$counts, $prpart], [$counts, ""], ["", ""]]
    | map(. as [$c, $p] | cut($c; $p) as $b | if $b == null then empty else build($b; $c; $p) end)
    | if length == 0 then [build(($g.branch // "")[0:11] + "…"; ""; "")] else . end
    | fit($max);

def line2($max):
  (.context_window.used_percentage | if . == null then null else round end) as $ctx
  | ([.rate_limits.five_hour, .rate_limits.seven_day]
     | map(if . != null and .used_percentage != null
           then {p: (.used_percentage | round), left: (if .resets_at then .resets_at - $now else null end)}
           else null end)) as [$h5, $d7]
  | (.prompt_cache // null) as $pc
  | (if $pc == null then null
     elif $pc.warm == true and $pc.expires_at != null then paint(cyan; i_cache + " " + ($pc.expires_at - $now | span))
     else paint(dim; i_cache + " cold") end) as $cache
  | (.cost.total_cost_usd | if type == "number" then (. * 100 | round) as $c | paint(dim; "$\($c / 100 | floor).\($c % 100 | pad2)") else null end) as $cost
  | paint(purple; i_model + " " + (.model.display_name // .model.id // "?")) as $model
  | (if .effort.level then " " + paint(orange; i_effort + " " + .effort.level) else "" end) as $effort
  | (if .fast_mode == true then " " + paint(yellow; i_fast) else "" end) as $fast
  | (" " + paint(dim; "│") + " ") as $sep
  | def seg($icon; $x; $w; $reset):
      if $x == null then empty
      else paint(text; $icon) + " " + bar($x.p; $w) + " " + paint(level($x.p); "\($x.p)%")
        + (if $reset and $x.left != null then " " + paint(dim; $x.left | span) else "" end) end;
    def full($a; $b; $c; $reset; $withcost):
      [" " + $model + $effort + $fast,
       seg(i_ctx; (if $ctx == null then null else {p: $ctx} end); $a; false),
       seg(i_5h; $h5; $b; $reset), seg(i_7d; $d7; $c; $reset),
       ($cache // empty), (if $withcost then $cost // empty else empty end)] | join($sep);
    def pie($icon; $x): if $x == null then empty else paint(level($x.p); $icon + i_pie($x.p) + " \($x.p)%") end;
    [full(10; 8; 8; true; true), full(6; 5; 5; true; true), full(6; 5; 5; true; false), full(5; 4; 4; false; false),
     ([" " + $model + $fast,
       pie(""; (if $ctx == null then null else {p: $ctx} end)), pie(i_5h; $h5), pie(i_7d; $d7),
       (if $pc == null then empty elif $pc.warm == true then paint(cyan; i_cache) else paint(dim; i_cache) end)]
      | join(" "))]
    | fit($max);

($cols - 4) as $max | line1($max) + "\n" + line2($max)
