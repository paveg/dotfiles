#!/usr/bin/env bash
# Break one condition of the diagram renderer at a time; tests/excalidraw.sh
# must fail the checks named for it. A surviving mutant means those checks
# prove nothing. The Linux mutants break the checks that need no browser
# (lib.mjs, render.mjs's arguments) and run against the source; the macOS
# mutants break rendering and isolation, and run against a copy of the built
# renderer, so they need it as the argument and Chrome.
# Usage: tests/mutate-excalidraw.sh [excalidraw-render]   (needs node on PATH)
set -euo pipefail
repo_dir=$(cd "$(dirname "$0")/.." && pwd)
render=${1:-}
# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

# A copy of the renderer source, broken by <old> <new> in <file>; the guards
# must fail.
run_source() { # <dir> <file> <old> <new>
  local dir=$1 out
  cp -R "$repo_dir/nix/excalidraw-renderer/." "$dir/"
  mutate_apply "$dir/$2" "$3" "$4" || return
  out=$(EXCALIDRAW_RENDERER_DIR=$dir "$repo_dir/tests/excalidraw.sh" 2>&1) || true
  mutate_has_summary "$out" || return
  mutate_checks_failed "$out" guards
}

# A writable copy of the built renderer, broken by <old> <new> in <file>, run
# through a wrapper of its own; every <check> must fail.
run_built() { # <dir> <check>... <file> <old> <new>
  local dir=$1 checks=$2 lib node out
  lib=$(dirname "$(grep -o '/nix/store/[^ ]*/render.mjs' "$render")")
  node=$(grep -o '/nix/store/[^ ]*/bin/node' "$render")
  cp -R "$lib/." "$dir/lib/"
  chmod -R u+w "$dir/lib"
  mutate_apply "$dir/lib/$3" "$4" "$5" || return
  printf '#!/usr/bin/env bash\nexec %q %q "$@"\n' "$node" "$dir/lib/render.mjs" >"$dir/render"
  chmod +x "$dir/render"
  out=$(EXCALIDRAW_LIB_DIR=$dir/lib EXCALIDRAW_NODE=$node "$repo_dir/tests/excalidraw.sh" "$dir/render" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

source_caught() { # <description> <file> <old> <new>
  mutant "$1" run_source "$2" "$3" "$4"
}

built_caught() { # <check>... <description> <file> <old> <new>
  mutant "$2" run_built "$1" "$3" "$4" "$5"
}

mutate_inputs nix/excalidraw-renderer tests/excalidraw.sh tests/excalidraw tests/fixtures/excalidraw \
  home/.claude/skills/personal/excalidraw-diagram/references/color-palette.md tests/mutate-excalidraw.sh tests/lib/
mutate_baseline 'the renderer as committed' "$repo_dir/tests/excalidraw.sh" ${render:+"$render"}

source_caught 'a duplicate id passes' lib.mjs \
  'if (byId.has(element.id)) errors.push(`${element.id}: duplicate id`);' ''
source_caught 'a text whose container is missing passes' lib.mjs \
  'if (!container) errors.push(`${id}: containerId points at missing ${element.containerId}`);' 'if (!container) {}'
source_caught 'a binding to a missing element passes' lib.mjs \
  'if (!byId.has(target)) errors.push(`${id}: ${end} points at missing ${target}`);' 'if (!byId.has(target)) {}'
source_caught 'a colour outside the palette passes' lib.mjs \
  'if (color && color !== "transparent" && !palette.has(color.toLowerCase())) {' 'if (false) {'
source_caught 'the palette keeps its case' lib.mjs \
  '.map((color) => color.toLowerCase())' '.map((color) => color)'
source_caught 'a binding on one side only goes unreported' lib.mjs \
  'if (!pointsBack) warnings.push(' 'if (false) warnings.push('
source_caught 'CJK outside Excalifont goes unreported' lib.mjs \
  'if (CJK.test(text) && element.fontFamily !== EXCALIFONT) {' 'if (false) {'
source_caught 'an ellipse gives text the room of a rectangle' lib.mjs \
  'if (container.type === "ellipse") {' 'if (false) {'
source_caught 'text that overflows its container passes' lib.mjs \
  'if (width > room.width + 1) {' 'if (width > room.width + 1000) {'
source_caught 'free text wider than its width passes' lib.mjs \
  '} else if (width > (text.width ?? 0) + 1) {' '} else if (false) {'
source_caught 'lint errors no longer stop the render' render.mjs \
  'if (lint.errors.length > 0) fail(' 'if (false) fail('
source_caught 'the palette ignores EXCALIDRAW_PALETTE' render.mjs \
  'const paletteSource = values.palette ?? process.env.EXCALIDRAW_PALETTE;' 'const paletteSource = values.palette;'
source_caught '--scale and --png-width are taken together' render.mjs \
  'if (values.scale !== undefined && values["png-width"] !== undefined) fail(' 'if (false) fail('
source_caught '--help leaves out --check' render.mjs \
  '  --check            run the checks before rendering, then stop, without a browser' ''

mutate_runs_on=macos
if [[ -z $render ]]; then
  mutate_host_lacks='no built excalidraw-render was given'
elif [[ $(uname -s) != Darwin ]]; then
  mutate_host_lacks='the renderer drives Google Chrome, which only the Macs have'
fi
built_caught isolation 'Chrome starts without the network flags' lib.mjs \
  'headless: true, args: CHROME_ARGS });' 'headless: true });'
built_caught isolation 'WebRTC may send UDP' lib.mjs \
  '  "--webrtc-ip-handling-policy=disable_non_proxied_udp",' ''
built_caught 'render-outbound-exit render-outbound-writes-nothing' 'a blocked request still writes the PNG' render.mjs \
  'if (blockedUrls.size > 0) {' 'if (false) {'
built_caught 'render-transparent-svg render-transparent-png' '--transparent keeps the background' page.html \
  'appState: { ...appState, exportBackground: !options.transparent },' 'appState: { ...appState, exportBackground: true },'
built_caught render-png-width '--png-width is ignored' render.mjs \
  '      if (targetWidth) {' '      if (false) {'
built_caught render-overflow-measured 'measured overflow goes unreported' render.mjs \
  'warn(textFitWarnings(diagram.elements, measurements));' ''

mutate_finish
