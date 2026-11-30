#!/usr/bin/env bash
# The excalidraw-diagram skill's renderer (docs/design.md "Diagram renderer").
# Checks:
# - the pure checks in its lib.mjs and render.mjs's handling of its arguments
#   and of a diagram that fails them, before any browser (guards.test.mjs);
# - given the built excalidraw-render: a diagram renders to a PNG at the width
#   asked for and to an SVG at its own size, with a background unless
#   --transparent; a diagram that asks for a remote image writes nothing; text
#   wider than its shape is reported from the real font;
# - and, isolation: Chrome launched with the renderer's CHROME_ARGS lets a page
#   reach no listener over HTTP, WebSocket or WebRTC's UDP, while the same
#   probe without them reaches every listener, so the probe can see a leak.
# Usage: tests/excalidraw.sh [excalidraw-render]
#        (without it, the checks that need the build and Chrome are skipped)
# Env: EXCALIDRAW_RENDERER_DIR, the renderer source the guards load (default:
#      nix/excalidraw-renderer); EXCALIDRAW_LIB_DIR and EXCALIDRAW_NODE, the
#      built renderer and the Node the isolation probe uses (default: read from
#      the wrapper). tests/mutate-excalidraw.sh sets them to a broken copy.
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
render=${1:-}
work_dir=$(mktemp -d)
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

expect() { # <name> <want> <got>
  if [[ $2 == "$3" ]]; then ok "$1"; else fail "$1" "want $2, got $3"; fi
}

if out=$(node --test "$repo_dir/tests/excalidraw/guards.test.mjs" 2>&1); then
  ok "guards"
else
  fail "guards" "$(grep -E '^(not ok|# fail)' <<<"$out" | head -5)"
fi

if [[ -z $render ]]; then
  echo "skip: render, isolation (no excalidraw-render given)"
else
  fixtures=$repo_dir/tests/fixtures/excalidraw
  lib_dir=${EXCALIDRAW_LIB_DIR:-$(dirname "$(grep -o '/nix/store/[^ ]*/render.mjs' "$render")")}
  node=${EXCALIDRAW_NODE:-$(grep -o '/nix/store/[^ ]*/bin/node' "$render")}
  png_width() { od -An -tu1 -j16 -N4 "$1" | awk 'NF { print $1 * 16777216 + $2 * 65536 + $3 * 256 + $4 }'; }
  png_color_type() { od -An -tu1 -j25 -N1 "$1" | tr -d ' '; }

  stdout=$("$render" "$fixtures/minimal.excalidraw" --output "$work_dir/sized.png" --png-width 640 --svg "$work_dir/sized.svg" 2>/dev/null)
  expect "render-prints-png" "$work_dir/sized.png" "$stdout"
  expect "render-png-width" 640 "$(png_width "$work_dir/sized.png")"
  expect "render-svg-own-size" no "$(grep -q 'width="640"' "$work_dir/sized.svg" && echo yes || echo no)"
  expect "render-background" 1 "$(grep -c '<rect x="0" y="0"' "$work_dir/sized.svg")"

  "$render" "$fixtures/minimal.excalidraw" --output "$work_dir/clear.png" --svg "$work_dir/clear.svg" --transparent >/dev/null 2>&1
  expect "render-transparent-svg" 0 "$(grep -c '<rect x="0" y="0"' "$work_dir/clear.svg")"
  expect "render-transparent-png" 6 "$(png_color_type "$work_dir/clear.png")"

  "$render" "$fixtures/outbound-request.excalidraw" --output "$work_dir/outbound.png" >/dev/null 2>"$work_dir/outbound.err"
  expect "render-outbound-exit" 1 $?
  expect "render-outbound-reported" 1 "$(grep -c 'https://example.invalid/pixel.png' "$work_dir/outbound.err")"
  expect "render-outbound-writes-nothing" no "$([[ -e $work_dir/outbound.png ]] && echo yes || echo no)"

  "$render" "$fixtures/overflow.excalidraw" --output "$work_dir/overflow.png" >/dev/null 2>"$work_dir/overflow.err"
  expect "render-overflow-exit" 0 $?
  expect "render-overflow-measured" 1 "$(grep -c 'narrow_label: needs [0-9]*px across but narrow_box leaves 150px' "$work_dir/overflow.err")"

  if out=$("$node" "$repo_dir/tests/excalidraw/isolation.mjs" "$lib_dir" open 2>&1); then
    ok "isolation-probe-sees-a-leak"
  else
    fail "isolation-probe-sees-a-leak" "$out"
  fi
  if out=$("$node" "$repo_dir/tests/excalidraw/isolation.mjs" "$lib_dir" isolated 2>&1); then
    ok "isolation"
  else
    fail "isolation" "$out"
  fi
fi

echo "summary: $checks checks, $failures failed"
((failures == 0))
