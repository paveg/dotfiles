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

# Columns a code point takes on screen: East Asian Wide and Fullwidth (from
# Unicode 17.0.0) two, combining marks, zero-width spaces and joiners and
# variation selectors none, anything else one, the Nerd Font icons included.
def wide_ranges: [
  [4352,4447],[8986,8987],[9001,9002],[9193,9196],[9200,9200],[9203,9203],[9725,9726],[9748,9749],
  [9776,9783],[9800,9811],[9855,9855],[9866,9871],[9875,9875],[9889,9889],[9898,9899],[9917,9918],
  [9924,9925],[9934,9934],[9940,9940],[9962,9962],[9970,9971],[9973,9973],[9978,9978],[9981,9981],
  [9989,9989],[9994,9995],[10024,10024],[10060,10060],[10062,10062],[10067,10069],[10071,10071],[10133,10135],
  [10160,10160],[10175,10175],[11035,11036],[11088,11088],[11093,11093],[11904,11929],[11931,12019],[12032,12245],
  [12272,12350],[12353,12438],[12441,12543],[12549,12591],[12593,12686],[12688,12773],[12783,12830],[12832,12871],
  [12880,42124],[42128,42182],[43360,43388],[44032,55203],[63744,64255],[65040,65049],[65072,65106],[65108,65126],
  [65128,65131],[65281,65376],[65504,65510],[94176,94180],[94192,94198],[94208,101589],[101631,101662],[101760,101874],
  [110576,110579],[110581,110587],[110589,110590],[110592,110882],[110898,110898],[110928,110930],[110933,110933],[110948,110951],
  [110960,111355],[119552,119638],[119648,119670],[126980,126980],[127183,127183],[127374,127374],[127377,127386],[127488,127490],
  [127504,127547],[127552,127560],[127568,127569],[127584,127589],[127744,127776],[127789,127797],[127799,127868],[127870,127891],
  [127904,127946],[127951,127955],[127968,127984],[127988,127988],[127992,128062],[128064,128064],[128066,128252],[128255,128317],
  [128331,128334],[128336,128359],[128378,128378],[128405,128406],[128420,128420],[128507,128591],[128640,128709],[128716,128716],
  [128720,128722],[128725,128728],[128732,128735],[128747,128748],[128756,128764],[128992,129003],[129008,129008],[129292,129338],
  [129340,129349],[129351,129535],[129648,129660],[129664,129674],[129678,129734],[129736,129736],[129741,129756],[129759,129770],
  [129775,129784],[131072,196605],[196608,262141]];
def zero_ranges: [[768,879],[6832,6911],[7616,7679],[8203,8207],[8232,8238],[8288,8292],[65024,65039],[917760,917999]];
def cell:
  . as $c
  | if $c < 768 then 1
    elif any(zero_ranges[]; $c >= .[0] and $c <= .[1]) then 0
    elif $c >= 4352 and any(wide_ranges[]; $c >= .[0] and $c <= .[1]) then 2
    else 1 end;
def plain: gsub("\u001b\\[[0-9;]*m"; "") | gsub("\u001b\\]8;;[^\u001b]*\u001b\\\\"; "");
# Code points grouped with a following U+FE0F (emoji presentation), which
# makes a one-column character such as U+2764 two columns wide.
def units: explode | reduce .[] as $c ([]; if $c == 65039 and length > 0 then .[-1] += [$c] else . + [[$c]] end);
def unit_width: if length > 1 and .[1] == 65039 and (.[0] | cell) == 1 then 2 else map(cell) | add end;
# Columns a line takes: colours and OSC 8 links take none.
def width: plain | units | map(unit_width) | add // 0;
# Plain text cut to $n columns, with … in the last column when anything is cut.
def clip($n):
  if width <= $n then .
  elif $n < 1 then ""
  else (units
        | reduce .[] as $u ({w: 0, out: [], done: false};
            if .done then . else ($u | unit_width) as $x
              | if .w + $x > $n - 1 then .done = true else .w += $x | .out += $u end end)
        | .out | implode) + "…" end;
# The value when it is an object, else an empty one: a field of another type
# leaves its segment out rather than stop the renderer.
def obj: if type == "object" then . else {} end;
# Text from the session JSON or git, with control characters shown as ?, so
# that none reaches the terminal as an escape.
def clean: tostring | explode | map(if . < 32 or (. >= 127 and . < 160) then 63 else . end) | implode;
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
def home_relative:
  if $home != "" and (. == $home or startswith($home + "/")) then "~" + .[($home | length):] else . end;
# ~/repos/github.com/paveg/dotfiles -> ~/r/g/p/dotfiles
def fish:
  home_relative | split("/") | (.[:-1] | map(if startswith(".") then .[0:2] else .[0:1] end)) + [.[-1]] | join("/");
def basename: home_relative | if . == "~" or . == "/" then . else split("/") | map(select(. != "")) | last // "/" end;
def link($url; $s): if $url then "\u001b]8;;\($url | clean)\u001b\\" + $s + "\u001b]8;;\u001b\\" else $s end;

def git_info:
  ($git | split("\n")) as $l
  | ($l | map(select(startswith("# branch.oid ")) | .[13:]) | first) as $oid
  | ($l | map(select(startswith("# branch.head ")) | .[14:]) | first) as $head
  | if $oid == null then null else {
      branch: (if $head == "(detached)" then $oid[0:7] else $head end | clean),
      ab: (($l | map(select(startswith("# branch.ab ")) | .[12:] | split(" ") | map(.[1:] | tonumber)) | first) // [0, 0]),
      staged: ($l | map(select(test("^[12] [^.]"))) | length),
      unstaged: ($l | map(select(test("^[12] .[^.]"))) | length),
      untracked: ($l | map(select(startswith("? "))) | length),
      conflicts: ($l | map(select(startswith("u "))) | length)
    } end;

# Line one. The variants, widest first: the fish-style directory, then the
# directory's last component alone; the pull request goes before the
# directory is shortened, the worktree name and the counts after. The branch
# is cut to the room each variant leaves, never under 12 columns while a later
# variant fits. The last variant is the plain text cut to fit, so the line
# always fits.
def line1($max):
  git_info as $g
  | ((.workspace | obj).current_dir // .cwd // "" | clean) as $dir
  | ($dir | basename) as $base
  | ((.worktree | obj).name // "" | clean | if . == $base then "" else . end) as $wt
  | (if $g then [
        (if $g.ab[0] > 0 then paint(cyan; "⇡\($g.ab[0])") else empty end),
        (if $g.ab[1] > 0 then paint(cyan; "⇣\($g.ab[1])") else empty end),
        (if $g.conflicts > 0 then paint(red; "✗\($g.conflicts)") else empty end),
        (if $g.staged > 0 then paint(green; "+\($g.staged)") else empty end),
        (if $g.unstaged > 0 then paint(yellow; "~\($g.unstaged)") else empty end),
        (if $g.untracked > 0 then paint(dim; "?\($g.untracked)") else empty end)
      ] | join(" ") else "" end) as $counts
  | (.pr | obj) as $pr
  | (if $pr.number then
       paint(teal; link($pr.url; i_pr + " #\($pr.number | clean)"))
       + ({approved: paint(green; " " + i_ok), changes_requested: paint(red; " " + i_changes),
           pending: paint(yellow; " " + i_pending), draft: paint(dim; " " + i_draft)}[$pr.review_state // "" | clean] // "")
     else "" end) as $prpart
  | def build($d; $w; $b; $c; $p):
      " " + paint(blue; i_dir + " " + $d)
      + (if $w != "" then "  " + paint(teal; i_tree + " " + $w) else "" end)
      + (if $g then "  " + paint(purple; i_branch + " " + $b) + (if $c != "" then " " + $c else "" end) else "" end)
      + (if $p != "" then "  " + $p else "" end);
    def variant($d; $w; $c; $p):
      if $g == null then build($d; $w; ""; $c; $p)
      else ($max - (build($d; $w; ""; $c; $p) | width)) as $room
        | if ($g.branch | width) <= $room or $room >= 12 then build($d; $w; $g.branch | clip($room); $c; $p)
          else empty end end;
    [variant($dir | fish; $wt; $counts; $prpart), variant($dir | fish; $wt; $counts; ""),
     variant($base; $wt; $counts; ""), variant($base; ""; $counts; ""), variant($base; ""; ""; ""),
     (" " + i_dir + " " + $base + (if $g then "  " + i_branch + " " + $g.branch else "" end) | clip($max) | paint(blue; .))]
    | fit($max);

# Line two. The variants, widest first: long gauges with the reset times, the
# cache's time left and the cost; short gauges; no cost; the cache as an icon
# alone; no reset times; one circle-slice icon per gauge; no model name. The
# last variant is the plain text cut to fit.
def line2($max):
  ((.context_window | obj).used_percentage | if type == "number" then round else null end) as $ctx
  | ((.rate_limits | obj) as $rl | [$rl.five_hour, $rl.seven_day]
     | map(if type == "object" and (.used_percentage | type) == "number"
           then {p: (.used_percentage | round), left: (if (.resets_at | type) == "number" then .resets_at - $now else null end)}
           else null end)) as [$h5, $d7]
  | (.prompt_cache | if type == "object" then . else null end) as $pc
  # Warm until its expiry; warm with no expiry, which Claude Code sends as
  # null when it does not know it, is warm with no time left drawn.
  | ($pc.expires_at | if type == "number" then . else null end) as $expiry
  | ($pc != null and $pc.warm == true and ($expiry == null or $expiry > $now)) as $warm
  | (if $pc == null then null
     elif $warm and $expiry != null then paint(cyan; i_cache + " " + ($expiry - $now | span))
     elif $warm then paint(cyan; i_cache)
     else paint(dim; i_cache + " cold") end) as $cache
  | (if $pc == null then null elif $warm then paint(cyan; i_cache) else paint(dim; i_cache) end) as $cache_icon
  | ((.cost | obj).total_cost_usd | if type == "number" then (. * 100 | round) as $c | paint(dim; "$\($c / 100 | floor).\($c % 100 | pad2)") else null end) as $cost
  | ((.model | obj) as $m | $m.display_name // $m.id // "?" | clean) as $name
  | ((.effort | obj).level as $e | if $e then " " + paint(orange; i_effort + " " + ($e | clean)) else "" end) as $effort
  | (if .fast_mode == true then " " + paint(yellow; i_fast) else "" end) as $fast
  | (" " + paint(dim; "│") + " ") as $sep
  | (if $ctx == null then null else {p: $ctx} end) as $ctxp
  | def seg($icon; $x; $w; $reset):
      if $x == null then empty
      else paint(text; $icon) + " " + bar($x.p; $w) + " " + paint(level($x.p); "\($x.p)%")
        + (if $reset and $x.left != null then " " + paint(dim; $x.left | span) else "" end) end;
    def full($a; $b; $c; $reset; $c_part; $withcost):
      [" " + paint(purple; i_model + " " + $name) + $effort + $fast,
       seg(i_ctx; $ctxp; $a; false), seg(i_5h; $h5; $b; $reset), seg(i_7d; $d7; $c; $reset),
       ($c_part // empty), (if $withcost then $cost // empty else empty end)] | join($sep);
    def pie($icon; $x): if $x == null then empty else paint(level($x.p); $icon + i_pie($x.p) + " \($x.p)%") end;
    def pies($model): [$model, pie(""; $ctxp), pie(i_5h; $h5), pie(i_7d; $d7), ($cache_icon // empty)] | join(" ");
    [full(10; 8; 8; true; $cache; true), full(6; 5; 5; true; $cache; true), full(6; 5; 5; true; $cache; false),
     full(6; 5; 5; true; $cache_icon; false), full(5; 4; 4; false; $cache; false), full(5; 4; 4; false; $cache_icon; false),
     pies(" " + paint(purple; i_model + " " + $name) + $fast), pies(" " + paint(purple; i_model)),
     (pies(" " + i_model) | plain | clip($max))]
    | fit($max);

obj | ($cols - 4) as $max | line1($max) + "\n" + line2($max)
