# print3d-render: render an OpenSCAD model the way the print3d skill checks it.
# Writes <name>.stl and <name>.3mf, five orthographic views as PNG (iso,
# front, top, right, and bottom: the face on the bed), and for each section an
# SVG and a PNG of the cut; then runs print3d-check on the STL, the 3MF and
# each section. A warning from OpenSCAD (an undefined variable, a failed
# assert) fails the render, and so does an assignment to a p3d_ name that
# print3d.scad does not define (a misspelt calibration value), since either
# means a dimension is not what was meant; a failed render leaves no file.
# Exits 1 when a check fails, 2 on bad arguments or a model that does not
# render cleanly. Runs under writeShellApplication (set -euo pipefail).

usage() {
  cat <<'EOF'
Usage: print3d-render [-o DIR] [--expect X,Y,Z] [--tol MM]
                      [--section Z]... [--section-x X]... [--section-y Y]...
                      [--name NAME] [--no-png] MODEL.scad [-- OPENSCAD-ARGS...]
  -o DIR          where to write (default: ./out next to the model)
  --name NAME     base name of the files (default: the model's); give each
                  part of a multi-part file its own, e.g. --name box-lid
  --expect X,Y,Z  the size the part must have, checked on the STL and 3MF
  --tol MM        allowed difference for --expect (default 0.05)
  --section Z     cut the part at height Z; the section's coordinates are x, y
  --section-x X   cut it at x = X; the section's coordinates are y, z
  --section-y Y   cut it at y = Y; the section's coordinates are x, z
  --no-png        skip the PNG views (a host without OpenGL)
  OPENSCAD-ARGS   passed to the model's evaluation, e.g. -D 'part="lid"'
Each section is <name>-section-<axis><value>.svg; check its holes with
print3d-check FILE.svg --hole A,B,D (a hole's narrowest width and centre) or
--gap A,B,h|v,W (an open slot's width), A and B in the section's coordinates.
EOF
}

out=
expect=
tol=0.05
png=1
sections=()
model=
name=
extra=()
while (($# > 0)); do
  case $1 in
  -o) out=${2:?-o needs a directory}; shift 2 ;;
  --expect) expect=${2:?--expect needs X,Y,Z}; shift 2 ;;
  --tol) tol=${2:?--tol needs a number}; shift 2 ;;
  --section) sections+=("z:${2:?--section needs a height}"); shift 2 ;;
  --section-x) sections+=("x:${2:?--section-x needs a value}"); shift 2 ;;
  --section-y) sections+=("y:${2:?--section-y needs a value}"); shift 2 ;;
  --name) name=${2:?--name needs a name}; shift 2 ;;
  --no-png) png=0; shift ;;
  -h | --help) usage; exit 0 ;;
  --) shift; extra=("$@"); break ;;
  -*) echo "print3d-render: unknown option $1" >&2; usage >&2; exit 2 ;;
  *)
    if [[ -n $model ]]; then echo "print3d-render: one model at a time" >&2; exit 2; fi
    model=$1; shift
    ;;
  esac
done
if [[ -z $model || ! -f $model ]]; then
  echo "print3d-render: no model file${model:+ at $model}" >&2
  usage >&2
  exit 2
fi
number='-?[0-9]+(\.[0-9]+)?'
if ! [[ $tol =~ ^$number$ ]]; then echo "print3d-render: --tol wants a number, got $tol" >&2; exit 2; fi
if [[ -n $expect && ! $expect =~ ^$number,$number,$number$ ]]; then
  echo "print3d-render: --expect wants X,Y,Z, got $expect" >&2
  exit 2
fi
for section in "${sections[@]}"; do
  if ! [[ ${section#*:} =~ ^$number$ ]]; then
    echo "print3d-render: a section wants a number, got ${section#*:}" >&2
    exit 2
  fi
done

model_dir=$(cd "$(dirname "$model")" && pwd -P)
name=${name:-$(basename "$model" .scad)}
if [[ $name == */* ]]; then echo "print3d-render: --name takes a name, not a path" >&2; exit 2; fi
out=${out:-$model_dir/out}
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Every p3d_ name the model or a -D assigns must be one print3d.scad
# defines: echoing each from a file that includes only the library makes
# OpenSCAD warn about one it does not know.
names=$(grep -oE '^[[:space:]]*p3d_[A-Za-z0-9_]+[[:space:]]*=' "$model" | tr -d ' \t=' || true)
for arg in "${extra[@]}"; do
  if [[ $arg =~ ^(p3d_[A-Za-z0-9_]+)[[:space:]]*= ]]; then names+=$'\n'${BASH_REMATCH[1]}; fi
done
names=$(sort -u <<<"$names" | grep . || true)
if [[ -n $names ]]; then
  { echo 'include <print3d/print3d.scad>'; echo "echo([$(paste -sd, <<<"$names")]);"; } >"$work/names.scad"
  openscad -o "$work/names.echo" "$work/names.scad" 2>"$work/names.log" || true
  # The echo export writes OpenSCAD's warnings into the .echo file.
  if unknown=$(cat "$work/names.log" "$work/names.echo" 2>/dev/null | grep -oE 'unknown variable "p3d_[A-Za-z0-9_]+"'); then
    echo "print3d-render: $model assigns a p3d_ name print3d.scad does not define, so its value is not used:" >&2
    echo "  ${unknown//$'\n'/$'\n'  }" >&2
    exit 2
  fi
fi

# One evaluation of the model, into the work directory until it is clean;
# the views, the 3MF and the sections import its STL, so they show exactly
# what was exported.
if ! openscad --export-format binstl -o "$work/model.stl" "${extra[@]}" "$model" 2>"$work/model.log"; then
  cat "$work/model.log" >&2
  echo "print3d-render: $model did not render" >&2
  exit 2
fi
grep -E '^(WARNING|ERROR|ECHO|TRACE)' "$work/model.log" || true
if grep -Eq '^(WARNING|ERROR)' "$work/model.log"; then
  echo "print3d-render: $model rendered with warnings; fix them, a warning means a dimension is not what was meant" >&2
  exit 2
fi

# The generated files name the STL by its place in the work directory, so no
# path reaches OpenSCAD's source text.
cp "$work/model.stl" "$out/$name.stl"
echo 'import("model.stl");' >"$work/import.scad"
openscad -o "$out/$name.3mf" "$work/import.scad" 2>"$work/3mf.log" || { cat "$work/3mf.log" >&2; exit 2; }

if ((png)); then
  # Rotations of the camera, as OpenSCAD's --camera takes them.
  for view in iso:55,0,25 front:90,0,0 top:0,0,0 right:90,0,90 bottom:180,0,0; do
    openscad --render --projection=o --viewall --autocenter --imgsize=1024,768 \
      --camera="0,0,0,${view#*:},0" -o "$out/$name-${view%%:*}.png" "$work/import.scad" 2>"$work/png.log" ||
      { cat "$work/png.log" >&2; echo "print3d-render: no PNG; on a host without OpenGL, pass --no-png" >&2; exit 2; }
  done
fi

svgs=()
for section in "${sections[@]}"; do
  axis=${section%%:*} at=${section#*:}
  # Turn the part so the cut plane is z = 0 and the section keeps the
  # coordinates the usage names: x -> (y, z), y -> (x, z).
  case $axis in
  z) place="translate([0, 0, -($at)])" ;;
  x) place="translate([0, 0, -($at)]) multmatrix([[0, 1, 0, 0], [0, 0, 1, 0], [1, 0, 0, 0]])" ;;
  y) place="translate([0, 0, $at]) multmatrix([[1, 0, 0, 0], [0, 0, 1, 0], [0, -1, 0, 0]])" ;;
  esac
  file=$out/$name-section-$axis$at
  printf 'projection(cut = true) %s import("model.stl");\n' "$place" >"$work/section.scad"
  openscad -o "$file.svg" "$work/section.scad" 2>"$work/section.log" || { cat "$work/section.log" >&2; exit 2; }
  if ((png)); then
    openscad --render --projection=o --viewall --autocenter --imgsize=1024,768 \
      --camera=0,0,0,0,0,0,0 -o "$file.png" "$work/section.scad" 2>"$work/section.log" || { cat "$work/section.log" >&2; exit 2; }
  fi
  svgs+=("$file.svg")
done

status=0
print3d-check ${expect:+--expect "$expect"} --tol "$tol" "$out/$name.stl" || status=1
print3d-check ${expect:+--expect "$expect"} --tol "$tol" "$out/$name.3mf" || status=1
for svg in "${svgs[@]}"; do
  print3d-check "$svg" || status=1
done
echo "wrote: $out"
exit "$status"
