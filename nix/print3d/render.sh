# print3d-render: render an OpenSCAD model the way the print3d skill checks it.
# Writes <name>.stl and <name>.3mf, four orthographic views as PNG (iso,
# front, top, right), and for each --section Z an SVG and a PNG of the cut at
# that height; then runs print3d-check on the STL, the 3MF and each section.
# Exits 1 when a check fails, 2 on bad arguments or a model that does not
# render. Runs under writeShellApplication (set -euo pipefail).

usage() {
  cat <<'EOF'
Usage: print3d-render [-o DIR] [--expect X,Y,Z] [--tol MM] [--section Z]...
                      [--no-png] MODEL.scad [-- OPENSCAD-ARGS...]
  -o DIR          where to write (default: ./out next to the model)
  --expect X,Y,Z  the size the part must have, checked on the STL and 3MF
  --tol MM        allowed difference for --expect (default 0.05)
  --section Z     also cut the part at height Z (repeatable)
  --no-png        skip the PNG views (a host without OpenGL)
  OPENSCAD-ARGS   passed to the model's evaluation, e.g. -D 'part="lid"'
EOF
}

out=
expect=
tol=0.05
png=1
sections=()
model=
extra=()
while (($# > 0)); do
  case $1 in
  -o) out=${2:?-o needs a directory}; shift 2 ;;
  --expect) expect=${2:?--expect needs X,Y,Z}; shift 2 ;;
  --tol) tol=${2:?--tol needs a number}; shift 2 ;;
  --section) sections+=("${2:?--section needs a height}"); shift 2 ;;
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
for z in "${sections[@]}"; do
  if ! [[ $z =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; then echo "print3d-render: --section wants a number, got $z" >&2; exit 2; fi
done

model_dir=$(cd "$(dirname "$model")" && pwd -P)
name=$(basename "$model" .scad)
out=${out:-$model_dir/out}
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# One evaluation of the model; the views, the 3MF and the sections import
# its STL, so they show exactly what was exported.
if ! openscad --export-format binstl -o "$out/$name.stl" "${extra[@]}" "$model" 2>"$work/model.log"; then
  cat "$work/model.log" >&2
  echo "print3d-render: $model did not render" >&2
  exit 2
fi
grep -E '^(WARNING|ERROR|ECHO|TRACE)' "$work/model.log" || true

printf 'import("%s");\n' "$out/$name.stl" >"$work/import.scad"
openscad -o "$out/$name.3mf" "$work/import.scad" 2>"$work/3mf.log" || { cat "$work/3mf.log" >&2; exit 2; }

if ((png)); then
  # Rotations of the camera, as OpenSCAD's --camera takes them.
  for view in iso:55,0,25 front:90,0,0 top:0,0,0 right:90,0,90; do
    openscad --render --projection=o --viewall --autocenter --imgsize=1024,768 \
      --camera="0,0,0,${view#*:},0" -o "$out/$name-${view%%:*}.png" "$work/import.scad" 2>"$work/png.log" ||
      { cat "$work/png.log" >&2; echo "print3d-render: no PNG; on a host without OpenGL, pass --no-png" >&2; exit 2; }
  done
fi

for z in "${sections[@]}"; do
  section=$out/$name-section-z$z
  printf 'projection(cut = true) translate([0, 0, -(%s)]) import("%s");\n' "$z" "$out/$name.stl" >"$work/section.scad"
  openscad -o "$section.svg" "$work/section.scad" 2>"$work/section.log" || { cat "$work/section.log" >&2; exit 2; }
  if ((png)); then
    openscad --render --projection=o --viewall --autocenter --imgsize=1024,768 \
      --camera=0,0,0,0,0,0,0 -o "$section.png" "$work/section.scad" 2>"$work/section.log" || { cat "$work/section.log" >&2; exit 2; }
  fi
done

status=0
print3d-check ${expect:+--expect "$expect"} --tol "$tol" "$out/$name.stl" || status=1
print3d-check ${expect:+--expect "$expect"} --tol "$tol" "$out/$name.3mf" || status=1
for z in "${sections[@]}"; do
  print3d-check "$out/$name-section-z$z.svg" || status=1
done
echo "wrote: $out"
exit "$status"
