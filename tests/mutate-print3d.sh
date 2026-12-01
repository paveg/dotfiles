#!/usr/bin/env bash
# Break one condition of the print3d tools at a time; tests/print3d.sh must
# fail the checks named for it. A surviving mutant means those checks prove
# nothing. Checker mutants run a broken copy of nix/print3d/check.py through
# PRINT3D_CHECK; library mutants put a broken copy of print3d.scad next to a
# copy of the fixtures (PRINT3D_FIXTURES), where OpenSCAD finds it before the
# library path.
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

check_caught() { # <check>... <description> <old> <new>
  mutant "$2" run_check "$1" "$3" "$4"
}

library_caught() { # <check>... <description> <old> <new>
  mutant "$2" run_library "$1" "$3" "$4"
}

mutate_inputs nix/print3d nix/print3d.nix home/.claude/skills/personal/print3d/openscad tests/print3d.sh tests/fixtures/print3d tests/mutate-print3d.sh tests/lib/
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
check_caught calibration-holes 'a round hole is measured across its corners' \
  'size = got[5] if abs(w - h) <= 0.1 * max(w, h) else min(w, h)' 'size = max(w, h)'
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
library_caught library-unknown-screw 'an unknown screw renders' \
  'assert(len(rows) == 1,' 'assert(true,'

mutate_finish
