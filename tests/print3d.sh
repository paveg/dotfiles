#!/usr/bin/env bash
# The print3d skill's tools (docs/design.md "3D print modelling"), given the
# built package's bin directory. Checks:
# - print3d-check measures a closed mesh, and fails one that is open, inside
#   out, larger than the bed, or not the size --expect asks for; it reads a 3MF
#   and applies its build transform; it exits 2 on a file it cannot read;
# - print3d-render renders the calibration coupons at their drawn size, with
#   every hole in the section at its nominal diameter, to STL, 3MF and PNG;
# - print3d.scad draws each kind of hole at its size plus the compensation,
#   and each fit at its gap, with calibrated values assigned after the include
#   taking effect, and stops a part larger than the bed or a screw it does
#   not know; a hole in the wrong place fails the section check;
# - a model that renders with an OpenSCAD warning, or assigns a p3d_ name the
#   library does not define, fails the render and leaves no file;
# - a section measures a hole by its narrowest width whatever its shape or
#   turn (an undersized oval or square fails, a square socket, a turned slot
#   and a turned nut trap pass), places it by the largest circle that fits (a
#   teardrop's axis), and measures an open slot with --gap;
# - two parts of one file keep their own files with --name;
# - BOSL2 and Gridfinity Rebuilt are on the library path.
# Usage: tests/print3d.sh <bin-dir>   (nix build .#print3d, then its bin/)
# Env: PRINT3D_CHECK, the checker command (default: <bin-dir>/print3d-check);
#      PRINT3D_RENDER, the render command (default: <bin-dir>/print3d-render);
#      PRINT3D_FIXTURES, the fixture directory (default:
#      tests/fixtures/print3d). A model there finds print3d/print3d.scad next
#      to it before the library path, which is how tests/mutate-print3d.sh
#      breaks the library.
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
bin=${1:?usage: tests/print3d.sh <bin-dir>}
bin=$(cd "$bin" && pwd)
read -r -a check <<<"${PRINT3D_CHECK:-$bin/print3d-check}"
read -r -a render <<<"${PRINT3D_RENDER:-$bin/print3d-render}"
fixtures=${PRINT3D_FIXTURES:-$repo_dir/tests/fixtures/print3d}
calibration=$repo_dir/home/.claude/skills/personal/print3d/openscad/calibration.scad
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

# <name> <want-exit> <want-line-regex> <command>...: the command exits as
# wanted and prints a line matching the regex.
expect_run() {
  local name=$1 want=$2 pattern=$3 out status
  shift 3
  out=$("$@" 2>&1)
  status=$?
  if [[ $status != "$want" ]]; then
    fail "$name" "exit $status, want $want: $(tail -3 <<<"$out" | tr '\n' ' ')"
  elif ! grep -Eq -- "$pattern" <<<"$out"; then
    fail "$name" "no line matching '$pattern': $(tail -3 <<<"$out" | tr '\n' ' ')"
  else
    ok "$name"
  fi
}

# The checker on hand-written meshes: a 10 mm tetrahedron, the same with a face
# missing, and the same with every face turned over.
expect_run check-closed 0 '^ok: closed' "${check[@]}" "$fixtures/tetra.stl"
expect_run check-size 0 '^size: 10\.000 x 10\.000 x 10\.000' "${check[@]}" "$fixtures/tetra.stl"
expect_run check-volume 0 '^volume: 0\.17 cm3' "${check[@]}" "$fixtures/tetra.stl"
expect_run check-open 1 '^FAIL: closed' "${check[@]}" "$fixtures/open.stl"
expect_run check-inside-out 1 '^FAIL: volume' "${check[@]}" "$fixtures/inside-out.stl"
expect_run check-bed 1 '^FAIL: fits-bed' "${check[@]}" --bed 9,9,9 "$fixtures/tetra.stl"
expect_run check-expect 1 '^FAIL: size' "${check[@]}" --expect 10,10,10.2 "$fixtures/tetra.stl"
expect_run check-expect-tol 0 '^ok: size' "${check[@]}" --expect 10,10,10.2 --tol 0.25 "$fixtures/tetra.stl"
printf 'solid x\nendsolid x\n' >"$work_dir/empty.stl"
expect_run check-unreadable 2 'not a binary or ASCII STL' "${check[@]}" "$work_dir/empty.stl"
expect_run check-kind 2 'want \.stl, \.3mf or \.svg' "${check[@]}" "$fixtures/parts.scad"

# A 3MF whose build item moves the tetrahedron up by 5 mm.
mkdir -p "$work_dir/3mf/3D"
{
  echo '<?xml version="1.0" encoding="UTF-8"?>'
  echo '<model unit="millimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"><resources><object id="1" type="model"><mesh><vertices>'
  echo '<vertex x="0" y="0" z="0"/><vertex x="10" y="0" z="0"/><vertex x="0" y="10" z="0"/><vertex x="0" y="0" z="10"/></vertices><triangles>'
  echo '<triangle v1="0" v2="2" v3="1"/><triangle v1="0" v2="1" v3="3"/><triangle v1="0" v2="3" v3="2"/><triangle v1="1" v2="2" v3="3"/>'
  echo '</triangles></mesh></object></resources><build><item objectid="1" transform="1 0 0 0 1 0 0 0 1 0 0 5"/></build></model>'
} >"$work_dir/3mf/3D/3dmodel.model"
(cd "$work_dir/3mf" && python3 -c 'import zipfile; z = zipfile.ZipFile("../t.3mf", "w"); z.write("3D/3dmodel.model")')
expect_run check-3mf 0 '^min: 0\.000 0\.000 5\.000' "${check[@]}" "$work_dir/t.3mf"

# The coupons, through the renderer: drawn size, and each hole of the holes
# plate and the fit plate at its diameter in the section at z = 1.5.
cp "$calibration" "$work_dir/calibration.scad"
out=$("${render[@]}" -o "$work_dir/cal" --expect 114,80,14 --section 1.5 "$work_dir/calibration.scad" 2>&1)
status=$?
if [[ $status == 0 ]]; then ok render-calibration; else fail render-calibration "exit $status: $(tail -5 <<<"$out" | tr '\n' ' ')"; fi
for file in calibration.stl calibration.3mf calibration-iso.png calibration-front.png calibration-top.png calibration-right.png calibration-bottom.png calibration-section-z1.5.svg calibration-section-z1.5.png; do
  if [[ -s $work_dir/cal/$file ]]; then ok "wrote-$file"; else fail "wrote-$file" "missing or empty"; fi
done
if [[ $(head -c 4 "$work_dir/cal/calibration-iso.png" | od -An -tx1 | tr -d ' \n') == 89504e47 ]]; then ok png-is-png; else fail png-is-png "not a PNG"; fi
# A blank image decodes to a handful of distinct byte values; a shaded part to many.
if python3 -c '
import sys, zlib
data = open(sys.argv[1], "rb").read()
i, idat = 8, b""
while i < len(data):
    n = int.from_bytes(data[i:i + 4], "big")
    if data[i + 4:i + 8] == b"IDAT":
        idat += data[i + 8:i + 8 + n]
    i += 12 + n
sys.exit(0 if len(set(zlib.decompress(idat))) > 16 else 1)
' "$work_dir/cal/calibration-iso.png"; then ok png-has-part; else fail png-has-part "the iso view is blank"; fi
holes=()
for i in 0 1 2 3 4 5; do
  sizes=(3 4 5 6 8 10)
  holes+=(--hole "$((7 + i * 12)),9,${sizes[i]}")
done
for i in 0 1 2 3 4 5 6; do
  holes+=(--hole "$((9 + i * 13)),51,8.$i")
  holes+=(--hole "$((9 + i * 13)),69,4.$i")
done
expect_run calibration-holes 0 '^summary: 40 checks, 0 failed' "${check[@]}" --tol 0.02 "${holes[@]}" "$work_dir/cal/calibration-section-z1.5.svg"
expect_run check-hole-position 1 '^FAIL: hole-position' "${check[@]}" --hole 7.3,9,3 "$work_dir/cal/calibration-section-z1.5.svg"

# The library. parts.scad assigns p3d_hole_comp = 0.1 after the include.
cp "$fixtures"/*.scad "$work_dir/"
[[ -d $fixtures/print3d ]] && cp -R "$fixtures/print3d" "$work_dir/"
expect_run render-parts 0 '^ok: size' "${render[@]}" --no-png -o "$work_dir/parts" --expect 60,20,10 --section 1 --section 6 "$work_dir/parts.scad"
# z = 1: the plain holes, the counterbore (M4 head 7.0 + 0.4 + 0.1) and the
# nut trap (M3 across flats 5.5 + 0.1 + 0.1).
expect_run library-holes-low 0 '^summary: 12 checks, 0 failed' "${check[@]}" --tol 0.02 \
  --hole 5,10,5.1 --hole 15,10,3.5 --hole 25,10,2.7 --hole 35,10,4.0 --hole 45,10,7.5 --hole 55,10,5.7 \
  "$work_dir/parts/parts-section-z1.svg"
# z = 6, past the counterbore (4.2) and the nut (2.6): the screws' clearance holes.
expect_run library-holes-high 0 '^summary: 4 checks, 0 failed' "${check[@]}" --tol 0.02 \
  --hole 45,10,4.6 --hole 55,10,3.5 "$work_dir/parts/parts-section-z6.svg"
# fits.scad: a slide socket for 8 mm (fit 0.25), a press hole for a bought
# 6 mm part (0.1 + pin_comp 0.03), and a horizontal 5 mm hole (0.2 + 0.1),
# seen in a cut across x.
expect_run render-fits 0 '^ok: size' "${render[@]}" --no-png -o "$work_dir/fits" --expect 40,30,12 --section 2 --section-x 20 "$work_dir/fits.scad"
expect_run library-fits 0 '^summary: 4 checks, 0 failed' "${check[@]}" --tol 0.02 \
  --hole 10,8,8.25 --hole 30,8,6.13 "$work_dir/fits/fits-section-z2.svg"
expect_run library-hhole 0 '^summary: 2 checks, 0 failed' "${check[@]}" --tol 0.02 \
  --hole 22,6,5.3 "$work_dir/fits/fits-section-x20.svg"
expect_run render-island 0 '^ok: size' "${render[@]}" --no-png -o "$work_dir/island" --expect 30,20,5 --section 2 "$work_dir/island.scad"
expect_run check-island 1 '^FAIL: hole: no hole around 15 16' "${check[@]}" --hole 15,16,4 "$work_dir/island/island-section-z2.svg"
expect_run render-bad-expect 2 '--expect wants X,Y,Z' "${render[@]}" --expect 10,10 "$work_dir/island.scad"
printf 'include <print3d/print3d.scad>\ncube([10, 10, p3d_hight]);\n' >"$work_dir/typo.scad"
expect_run render-warning 2 'rendered with warnings' "${render[@]}" --no-png -o "$work_dir/typo" "$work_dir/typo.scad"
expect_run library-too-big 2 'does not fit the bed' "${render[@]}" --no-png -o "$work_dir/big" "$work_dir/too-big.scad"
printf 'include <print3d/print3d.scad>\ndifference() { cube(10); p3d_screw_hole("M7", 10); }\n' >"$work_dir/unknown.scad"
expect_run library-unknown-screw 2 "unknown screw 'M7'" "${render[@]}" --no-png -o "$work_dir/unknown" "$work_dir/unknown.scad"

# The two libraries from outside.
expect_run bosl2 0 '^ok: size' "${render[@]}" --no-png -o "$work_dir/bosl2" --expect 30,20,10 "$work_dir/bosl2.scad"
# A Gridfinity unit is 42 mm, less 0.5 between bins.
expect_run gridfinity 0 '^size: 83\.500 x 41\.500 x ' "${render[@]}" --no-png -o "$work_dir/bin" "$work_dir/bin.scad"

# A directory name with a quote and a backslash reaches no generated source:
# the 3MF is the STL's part.
mkdir -p "$work_dir/a \"b\" c\\d"
cp "$fixtures/bosl2.scad" "$work_dir/a \"b\" c\\d/"
expect_run render-odd-path 0 '^summary: 4 checks, 0 failed' "${render[@]}" --no-png --expect 30,20,10 "$work_dir/a \"b\" c\\d/bosl2.scad"
# Shapes: each hole by its narrowest width.
expect_run render-shapes 0 '^ok: size' "${render[@]}" --no-png -o "$work_dir/shapes" --expect 80,20,6 --section 3 "$work_dir/shapes.scad"
shapes=$work_dir/shapes/shapes-section-z3.svg
expect_run hole-oval 1 '^FAIL: hole: at 10 10 want narrowest 4\.500' "${check[@]}" --hole 10,10,4.5 "$shapes"
expect_run hole-small-square 1 '^FAIL: hole: at 22 10 want narrowest 4\.300' "${check[@]}" --hole 22,10,4.3 "$shapes"
expect_run hole-shapes 0 '^summary: 10 checks, 0 failed' "${check[@]}" --tol 0.02 \
  --hole 10,10,4.1 --hole 22,10,3.81 --hole 34,10,4.3 --hole 48,10,3.3 --hole 64,10,5.7 "$shapes"
expect_run hole-mesh 2 'apply to a section' "${check[@]}" --hole 10,10,4.1 "$work_dir/shapes/shapes.stl"

# Side: a teardrop placed by its axis, and an open slot by --gap.
expect_run render-side 0 '^ok: size' "${render[@]}" --no-png -o "$work_dir/side" --expect 30,20,12 --section-y 10 "$work_dir/side.scad"
side=$work_dir/side/side-section-y10.svg
expect_run hole-teardrop 0 '^summary: 2 checks, 0 failed' "${check[@]}" --tol 0.02 --hole 10,6,5.3 "$side"
expect_run gap-open-slot 0 '^summary: 1 checks, 0 failed' "${check[@]}" --tol 0.02 --gap 21.1,8,h,2.2 "$side"
expect_run gap-wrong 1 '^FAIL: gap: at 21.1 8 across h want 2\.000' "${check[@]}" --gap 21.1,8,h,2.0 "$side"
expect_run gap-in-material 1 '^FAIL: gap: 5 2 is in material' "${check[@]}" --gap 5,2,h,2.2 "$side"

# A misspelt calibration value, in the model or in a -D, and a failed
# render's files.
printf 'include <print3d/print3d.scad>\np3d_hole_cmop = 0.4;\ndifference() { cube(10); translate([5, 5, 0]) p3d_hole_v(5, 10); }\n' >"$work_dir/cal-typo.scad"
expect_run render-calibration-typo 2 'p3d_hole_cmop' "${render[@]}" --no-png -o "$work_dir/cal-typo" "$work_dir/cal-typo.scad"
expect_run render-calibration-typo-d 2 'p3d_fit_slid' "${render[@]}" --no-png -o "$work_dir/cal-typo-d" "$work_dir/bosl2.scad" -- -D p3d_fit_slid=0.2
if [[ -z $(ls -A "$work_dir/typo" 2>/dev/null) ]]; then ok failed-render-no-files; else fail failed-render-no-files "left $(ls "$work_dir/typo" | tr '\n' ' ')"; fi

# Two parts of one file, each under its own name.
"${render[@]}" --no-png -o "$work_dir/two" --name two-base "$work_dir/parts-two.scad" >/dev/null 2>&1
"${render[@]}" --no-png -o "$work_dir/two" --name two-lid "$work_dir/parts-two.scad" -- -D 'part="lid"' >/dev/null 2>&1
expect_run name-base 0 '^size: 40\.000 x 30\.000 x 20\.000' "${check[@]}" "$work_dir/two/two-base.stl"
expect_run name-lid 0 '^size: 40\.000 x 30\.000 x 3\.000' "${check[@]}" "$work_dir/two/two-lid.stl"

expect_run render-no-model 2 'no model file' "${render[@]}" "$work_dir/missing.scad"

echo "summary: $checks checks, $failures failed"
((failures == 0))
