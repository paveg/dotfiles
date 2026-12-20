#!/usr/bin/env bash
# Break one condition of the print3d tools at a time; tests/print3d.sh must
# fail the checks named for it. A surviving mutant means those checks prove
# nothing. Checker mutants run a broken copy of nix/print3d/check.py through
# PRINT3D_CHECK; render mutants run a broken copy of nix/print3d/render.sh
# through PRINT3D_RENDER, with the built tools on PATH; library mutants put a
# broken copy of print3d.scad next to a copy of the fixtures
# (PRINT3D_FIXTURES), where OpenSCAD finds it before the library path.
# Usage: tests/mutate-print3d.sh <bin-dir>   (needs python3 on PATH)
set -euo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
bin=${1-}
if [[ -z $bin && -z ${MUTATE_LIST-} ]]; then
  echo "usage: tests/mutate-print3d.sh <bin-dir>" >&2
  exit 2
fi
# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

lib=$repo_dir/home/.claude/skills/personal/print3d/openscad/print3d.scad

run_check() { # <dir> <check>... <old> <new>
  local dir=$1 checks=$2 out
  cp "$repo_dir/nix/print3d/check.py" "$dir/check.py"
  mutate_apply "$dir/check.py" "$3" "$4" || return
  out=$(PRINT3D_CHECK="python3 $dir/check.py" "$repo_dir/tests/print3d.sh" "$bin" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

run_library() { # <dir> <check>... <old> <new>
  local dir=$1 checks=$2 out
  cp -R "$repo_dir/tests/fixtures/print3d/." "$dir/"
  mkdir -p "$dir/print3d"
  cp "$lib" "$dir/print3d/print3d.scad"
  mutate_apply "$dir/print3d/print3d.scad" "$3" "$4" || return
  out=$(PRINT3D_FIXTURES=$dir "$repo_dir/tests/print3d.sh" "$bin" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

run_render() { # <dir> <check>... <old> <new>
  local dir=$1 checks=$2 out
  cp "$repo_dir/nix/print3d/render.sh" "$dir/render.sh"
  mutate_apply "$dir/render.sh" "$3" "$4" || return
  out=$(PATH=$bin:$PATH PRINT3D_RENDER="bash -euo pipefail $dir/render.sh" "$repo_dir/tests/print3d.sh" "$bin" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

render_caught() { # <check>... <description> <old> <new>
  mutant "$2" run_render "$1" "$3" "$4"
}

check_caught() { # <check>... <description> <old> <new>
  mutant "$2" run_check "$1" "$3" "$4"
}

library_caught() { # <check>... <description> <old> <new>
  mutant "$2" run_library "$1" "$3" "$4"
}

run_dog() {
  local dir=$1 out
  cp "$repo_dir/home/.claude/skills/personal/figure3d/dog.scad" "$dir/"
  mutate_apply "$dir/dog.scad" "$3" "$4" || return
  out=$(FIGURE3D_MODEL=$dir/dog.scad "$repo_dir/tests/print3d.sh" "$bin" 2>&1) || true
  mutate_has_summary "$out" || return
  mutate_checks_failed "$out" "dog-$2-stl" "dog-$2-3mf"
}

mutate_inputs home/.claude/skills/personal/figure3d nix/print3d nix/print3d.nix home/.claude/skills/personal/print3d/openscad tests/print3d.sh tests/fixtures/print3d tests/mutate-print3d.sh tests/lib/
mutate_baseline 'the tools as committed' "$repo_dir/tests/print3d.sh" "$bin"

check_caught check-open 'an open mesh passes' \
  'report.check("closed", bad == 0,' 'report.check("closed", True,'
check_caught check-inside-out 'an inside-out mesh passes' \
  'report.check("volume", volume > 0,' 'report.check("volume", True,'
check_caught check-bed 'a part larger than the bed passes' \
  'fits = all(s <= b + 1e-6 for s, b in zip(size, bed))' 'fits = True'
check_caught check-expect 'a part of the wrong size passes' \
  'all(o <= args.tol for o in off),' 'True,'
check_caught check-3mf 'a 3MF build transform is ignored' \
  'tris.append(tuple(transform(p, matrix) for p in tri))' 'tris.append(tri)'
check_caught calibration-holes 'a section is read with y as written' \
  'pts = [(nums[i], -nums[i + 1])' 'pts = [(nums[i], nums[i + 1])'
check_caught check-hole-position 'a hole in the wrong place passes' \
  'report.check("hole-position", off <= args.pos_tol,' 'report.check("hole-position", True,'
check_caught check-island 'an island in a concave outline is a hole' \
  'areas[j] > areas[i] and inside(pts[0], loops[j]))' 'areas[j] > areas[i] and min(p[0] for p in loops[j]) <= min(p[0] for p in pts) and max(p[0] for p in loops[j]) >= max(p[0] for p in pts) and min(p[1] for p in loops[j]) <= min(p[1] for p in pts) and max(p[1] for p in loops[j]) >= max(p[1] for p in pts))'
check_caught 'hole-small-square hole-shapes' 'a near-square hole is measured by its area' \
  '        size = narrowest(loop)' '        size = 2 * math.sqrt(0.5 * abs(sum(loop[i][0] * loop[i - 1][1] - loop[i - 1][0] * loop[i][1] for i in range(len(loop)))) / math.pi)'
check_caught hole-shapes 'a hole is measured along x and y only' \
  '        size = narrowest(loop)' '        size = min(max(p[0] for p in loop) - min(p[0] for p in loop), max(p[1] for p in loop) - min(p[1] for p in loop))'
check_caught hole-teardrop 'a hole is placed by its bounding box' \
  '        cx, cy = inner_centre(loop)' '        cx, cy = (min(p[0] for p in loop) + max(p[0] for p in loop)) / 2, (min(p[1] for p in loop) + max(p[1] for p in loop)) / 2'
check_caught gap-wrong 'a gap of the wrong width passes' \
  'report.check("gap", abs(size - w) <= args.tol,' 'report.check("gap", True,'
check_caught gap-in-material 'a gap measured inside material passes' \
  '        if sum(1 for loop in loops if inside((a, b), loop)) % 2:' '        if False:'
check_caught hole-mesh 'a hole asked of a mesh is ignored' \
  '        elif args.hole or args.gap:' '        elif False:'
check_caught check-unreadable 'an STL with no triangles reads as empty' \
  'if not found or len(found) % 3:' 'if len(found) % 3:'

library_caught library-holes-low 'holes are not compensated' \
  'function p3d_hole(d) = d + p3d_hole_comp;' 'function p3d_hole(d) = d;'
library_caught 'library-holes-low library-holes-high' 'the clearance hole is the pilot hole' \
  'kind == "clearance" ? p3d_hole(row[1])' 'kind == "clearance" ? p3d_hole(row[2])'
library_caught library-holes-low 'the insert hole is compensated on top of the maker'"'"'s size' \
  ': kind == "insert" ? row[3]' ': kind == "insert" ? p3d_hole(row[3])'
library_caught library-holes-low 'the nut trap is the nut'"'"'s own size' \
  'function p3d_nut_af(name) = p3d_screw(name)[4] + p3d_hole_comp + 0.1;' 'function p3d_nut_af(name) = p3d_screw(name)[4];'
library_caught library-holes-high 'the nut trap goes deeper than the nut' \
  'function p3d_nut_depth(name) = p3d_screw(name)[5] + 0.2;' 'function p3d_nut_depth(name) = 8;'
library_caught library-too-big 'a part larger than the bed renders' \
  'assert(size[0] <= p3d_bed[0] && size[1] <= p3d_bed[1] && size[2] <= p3d_bed[2],' 'assert(true,'
library_caught library-unknown-fit 'an unknown fit silently uses a loose gap' \
  ': assert(false, str("p3d_fit:' ': true ? p3d_fit_loose : assert(false, str("p3d_fit:'
library_caught library-unknown-screw 'an unknown screw renders' \
  'assert(len(rows) == 1,' 'assert(true,'

library_caught 'render-fits library-fits' 'a socket is compensated as a hole' \
  'function p3d_socket(d, fit = "slide") = d + p3d_fit(fit);' 'function p3d_socket(d, fit = "slide") = p3d_hole(d + p3d_fit(fit));'
library_caught 'render-fits library-fits' 'a bought part'"'"'s hole leaves out the pin error' \
  'function p3d_hole_for(d, fit = "press") = d + p3d_fit(fit) + p3d_pin_comp;' 'function p3d_hole_for(d, fit = "press") = d + p3d_fit(fit);'
library_caught 'render-fits library-fits' 'a calibrated fit is ignored' \
  ': kind == "slide" ? p3d_fit_slide' ': kind == "slide" ? 0.3'
library_caught 'render-fits library-hhole' 'a horizontal hole gets no extra' \
  'function p3d_hhole(d) = d + p3d_hole_comp + p3d_hhole_extra;' 'function p3d_hhole(d) = d + p3d_hole_comp;'
library_caught render-fits 'pins are not compensated' \
  'function p3d_pin(d) = d + p3d_pin_comp;' 'function p3d_pin(d) = d;'
library_caught render-fits 'lengths are scaled twice' \
  'function p3d_len(l) = l * p3d_xy_scale;' 'function p3d_len(l) = l * p3d_xy_scale * 1.01;'
library_caught 'render-fits library-holes-low' 'the counterbore has no room round the head' \
  'function p3d_head_d(name) = p3d_hole(p3d_screw(name)[6] + 0.4);' 'function p3d_head_d(name) = p3d_hole(p3d_screw(name)[6]);'
library_caught library-fits 'the socket module draws the hole size' \
  'p3d_cylinder_out(p3d_socket(d, fit), h + 0.02);' 'p3d_cylinder_out(p3d_hole(d), h + 0.02);'
library_caught library-fits 'the bought-part module draws a socket' \
  'p3d_cylinder_out(p3d_hole_for(d, fit), h + 0.02);' 'p3d_cylinder_out(p3d_socket(d, fit), h + 0.02);'

render_caught render-warning 'a model with warnings renders' \
  "if grep -Eq '^(WARNING|ERROR)' \"\$work/model.log\"; then" 'if false; then'
render_caught library-hhole 'a cut across x keeps x' \
  'x) place="translate([0, 0, -($at)]) multmatrix([[0, 1, 0, 0], [0, 0, 1, 0], [1, 0, 0, 0]])" ;;' 'x) place="translate([0, 0, -($at)])" ;;'
render_caught render-bad-expect 'a malformed --expect is taken' \
  'if [[ -n $expect && ! $expect =~ ^$number,$number,$number$ ]]; then' 'if false; then'
render_caught render-odd-path 'the STL path is written into the generated source' \
  "echo 'import(\"model.stl\");' >\"\$work/import.scad\"" "printf 'import(\"%s\");\\n' \"\$out/\$name.stl\" >\"\$work/import.scad\""
render_caught 'render-calibration-typo render-calibration-typo-d' 'a misspelt calibration value is used silently' \
  'if [[ -n $names ]]; then' 'if false; then'
render_caught render-calibration-typo-d 'a calibration value given with -D is not checked' \
  'if [[ $arg =~ ^(p3d_[A-Za-z0-9_]+)[[:space:]]*= ]]; then names+=' 'if false; then names+='
render_caught failed-render-no-files 'a render with warnings leaves its STL' \
  'openscad --export-format binstl -o "$work/model.stl"' 'openscad --export-format binstl -o "$out/$name.stl"'
render_caught name-base '--name is ignored' \
  'name=${name:-$(basename "$model" .scad)}' 'name=$(basename "$model" .scad)'
render_caught wrote-calibration-bottom.png 'no view of the bed face' \
  ' right:90,0,90 bottom:180,0,0; do' ' right:90,0,90; do'

mutant 'detached ear' run_dog solid '        hull() {
            oval(ear_x' '        translate([side == 1 ? 12 : 0, 0, 0]) hull() {
            oval(ear_x'
mutant 'blocked bore above the section' run_dog bore 'h = 22' 'h = 3'
mutant 'wrong span' run_dog span 'span = 50;' 'span = 52;'

mutate_finish
