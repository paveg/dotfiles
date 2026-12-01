"""print3d-check: measure a model before it is printed.

An STL or 3MF: its size, its volume, whether the mesh is closed and
consistently oriented, and whether it fits the bed. An SVG section that
OpenSCAD exported (print3d-render --section, --section-x, --section-y): each
closed outline with its centre and size, so holes can be checked, size and
position, against the dimensions asked for.
Exits 1 when a check fails, 2 on a file it cannot read.
"""

import argparse
import math
import re
import struct
import sys
import xml.etree.ElementTree as ET
import zipfile
from collections import Counter

UNITS = {
    "micron": 0.001,
    "millimeter": 1.0,
    "centimeter": 10.0,
    "inch": 25.4,
    "foot": 304.8,
    "meter": 1000.0,
}


class Report:
    def __init__(self):
        self.checks = 0
        self.failures = 0

    def ok(self, name, detail=""):
        self.checks += 1
        print(f"ok: {name}" + (f": {detail}" if detail else ""))

    def fail(self, name, detail):
        self.checks += 1
        self.failures += 1
        print(f"FAIL: {name}: {detail}")

    def check(self, name, passed, detail):
        if passed:
            self.ok(name, detail)
        else:
            self.fail(name, detail)


def read_stl(path):
    with open(path, "rb") as f:
        data = f.read()
    if len(data) >= 84:
        (count,) = struct.unpack_from("<I", data, 80)
        if 84 + 50 * count == len(data):
            tris = []
            for i in range(count):
                v = struct.unpack_from("<12f", data, 84 + 50 * i)
                tris.append((v[3:6], v[6:9], v[9:12]))
            return tris
    text = data.decode("ascii", errors="replace")
    found = re.findall(r"vertex\s+(\S+)\s+(\S+)\s+(\S+)", text)
    if not found or len(found) % 3:
        raise ValueError("not a binary or ASCII STL")
    points = [tuple(float(c) for c in v) for v in found]
    return [tuple(points[i:i + 3]) for i in range(0, len(points), 3)]


def local(tag):
    return tag.rsplit("}", 1)[-1]


def read_3mf(path):
    with zipfile.ZipFile(path) as z:
        names = [n for n in z.namelist() if n.lower().endswith(".model")]
        if not names:
            raise ValueError("no .model part in the 3MF")
        tris = []
        for name in names:
            root = ET.fromstring(z.read(name))
            scale = UNITS.get(root.get("unit", "millimeter"))
            if scale is None:
                raise ValueError(f"unknown unit {root.get('unit')}")
            meshes = {}
            for obj in root.iter():
                if local(obj.tag) != "object":
                    continue
                if any(local(e.tag) == "components" for e in obj):
                    raise ValueError("objects made of components are not supported")
                for mesh in obj:
                    if local(mesh.tag) != "mesh":
                        continue
                    verts = [
                        tuple(float(v.get(a)) * scale for a in "xyz")
                        for v in mesh.iter()
                        if local(v.tag) == "vertex"
                    ]
                    meshes[obj.get("id")] = [
                        tuple(verts[int(t.get(k))] for k in ("v1", "v2", "v3"))
                        for t in mesh.iter()
                        if local(t.tag) == "triangle"
                    ]
            items = [e for e in root.iter() if local(e.tag) == "item"]
            for item in items or [None]:
                ids = [item.get("objectid")] if item is not None else list(meshes)
                matrix = item.get("transform") if item is not None else None
                for oid in ids:
                    for tri in meshes.get(oid, []):
                        tris.append(tuple(transform(p, matrix) for p in tri))
        return tris


def transform(p, matrix):
    if not matrix:
        return p
    m = [float(x) for x in matrix.split()]
    x, y, z = p
    return (
        x * m[0] + y * m[3] + z * m[6] + m[9],
        x * m[1] + y * m[4] + z * m[7] + m[10],
        x * m[2] + y * m[5] + z * m[8] + m[11],
    )


def check_mesh(path, tris, args, report):
    print(f"file: {path}")
    print(f"triangles: {len(tris)}")
    if not tris:
        report.fail("mesh", "no triangles")
        return
    xs = [p[0] for t in tris for p in t]
    ys = [p[1] for t in tris for p in t]
    zs = [p[2] for t in tris for p in t]
    lo = (min(xs), min(ys), min(zs))
    hi = (max(xs), max(ys), max(zs))
    size = tuple(h - low for h, low in zip(hi, lo))
    print("size: %.3f x %.3f x %.3f mm (x y z)" % size)
    print("min: %.3f %.3f %.3f  max: %.3f %.3f %.3f" % (lo + hi))

    volume = 0.0
    directed = Counter()
    degenerate = 0
    for a, b, c in tris:
        volume += a[0] * (b[1] * c[2] - b[2] * c[1]) - a[1] * (b[0] * c[2] - b[2] * c[0]) + a[2] * (b[0] * c[1] - b[1] * c[0])
        # A triangle with two corners on one point (float32 rounding in an
        # STL) has no area and closes nothing; leave it out of the edges.
        if a == b or b == c or c == a:
            degenerate += 1
            continue
        for u, v in ((a, b), (b, c), (c, a)):
            directed[(u, v)] += 1
    volume /= 6.0
    print("volume: %.2f cm3" % (volume / 1000.0))

    bad = sum(1 for (u, v), n in directed.items() if n != 1 or directed.get((v, u), 0) != 1)
    report.check("closed", bad == 0, "every edge joins two faces the same way round" if bad == 0 else f"{bad} edges open, repeated or flipped")
    report.check("volume", volume > 0, "positive" if volume > 0 else "%.3f mm3: inside out or empty" % volume)
    if degenerate:
        print(f"note: {degenerate} triangles with two corners on one point, left out")

    bed = args.bed
    fits = all(s <= b + 1e-6 for s, b in zip(size, bed))
    report.check("fits-bed", fits, "%.1f x %.1f x %.1f within %g x %g x %g" % (size + tuple(bed)))
    if abs(lo[2]) > 0.01:
        print("note: lowest point at z = %.3f; the slicer drops the part to the bed" % lo[2])

    if args.expect:
        want = args.expect
        off = [abs(s - w) for s, w in zip(size, want)]
        report.check(
            "size",
            all(o <= args.tol for o in off),
            "want %.3f x %.3f x %.3f +-%g, got %.3f x %.3f x %.3f" % (tuple(want) + (args.tol,) + size),
        )


def read_svg_loops(path):
    root = ET.parse(path).getroot()
    loops = []
    for el in root.iter():
        if local(el.tag) != "path":
            continue
        for sub_path in re.split(r"[Mm]", el.get("d", ""))[1:]:
            nums = [float(n) for n in re.findall(r"-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?", sub_path)]
            # OpenSCAD writes y negated.
            pts = [(nums[i], -nums[i + 1]) for i in range(0, len(nums) - 1, 2)]
            if len(pts) >= 3:
                loops.append(pts)
    return loops


def inside(point, loop):
    """Even-odd ray cast: whether point lies inside the closed loop."""
    x, y = point
    result = False
    for (ax, ay), (bx, by) in zip(loop, loop[1:] + loop[:1]):
        if (ay > y) != (by > y) and x < ax + (y - ay) * (bx - ax) / (by - ay):
            result = not result
    return result


def check_section(path, args, report):
    print(f"file: {path}")
    loops = read_svg_loops(path)
    if not loops:
        report.fail("section", "no closed outline")
        return
    boxes = []
    for pts in loops:
        xs = [p[0] for p in pts]
        ys = [p[1] for p in pts]
        area = 0.5 * abs(sum(pts[i][0] * pts[i - 1][1] - pts[i - 1][0] * pts[i][1] for i in range(len(pts))))
        boxes.append((min(xs), min(ys), max(xs), max(ys), area))
    found = []
    for i, (x0, y0, x1, y1, area) in enumerate(boxes):
        # A hole lies inside an odd number of larger outlines. Outlines from
        # a cut do not cross, so one corner of the loop decides.
        depth = sum(1 for j, b in enumerate(boxes) if j != i and b[4] > area and inside(loops[i][0], loops[j]))
        kind = "hole" if depth % 2 else "outline"
        cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
        w, h = x1 - x0, y1 - y0
        d = 2 * math.sqrt(area / math.pi)
        found.append((kind, cx, cy, w, h, d))
        print("%s: centre %.3f %.3f  size %.3f x %.3f  round-equivalent d %.3f" % (kind, cx, cy, w, h, d))
    for want in args.hole or []:
        x, y, d = want
        near = [f for f in found if f[0] == "hole" and math.hypot(f[1] - x, f[2] - y) <= max(0.5, d / 4)]
        if not near:
            report.fail("hole", f"no hole near {x:g} {y:g}")
            continue
        got = min(near, key=lambda f: math.hypot(f[1] - x, f[2] - y))
        # A round hole by its area, a slot by its narrower side.
        w, h = got[3], got[4]
        size = got[5] if abs(w - h) <= 0.1 * max(w, h) else min(w, h)
        report.check("hole", abs(size - d) <= args.tol, "at %g %g want d %.3f +-%g, got %.3f" % (x, y, d, args.tol, size))
        off = math.hypot(got[1] - x, got[2] - y)
        report.check("hole-position", off <= args.pos_tol, "want centre %g %g +-%g, got %.3f %.3f" % (x, y, args.pos_tol, got[1], got[2]))


def triple(text):
    parts = [float(p) for p in text.split(",")]
    if len(parts) != 3:
        raise argparse.ArgumentTypeError("want three numbers, comma-separated")
    return parts


def main():
    parser = argparse.ArgumentParser(prog="print3d-check", description=__doc__.split("\n")[0])
    parser.add_argument("file", help="an .stl, .3mf, or an OpenSCAD section .svg")
    parser.add_argument("--expect", type=triple, metavar="X,Y,Z", help="the size the model must have, in mm")
    parser.add_argument("--hole", type=triple, action="append", metavar="X,Y,D", help="section: a hole of diameter (a slot: narrower width) D centred at X,Y (repeatable)")
    parser.add_argument("--tol", type=float, default=0.05, help="allowed difference for --expect and --hole (default 0.05 mm)")
    parser.add_argument("--pos-tol", type=float, default=0.05, help="allowed distance of a --hole's centre from X,Y (default 0.05 mm)")
    parser.add_argument("--bed", type=triple, default=[180.0, 180.0, 180.0], metavar="X,Y,Z", help="build volume (default the A1 mini's 180,180,180)")
    args = parser.parse_args()

    report = Report()
    lower = args.file.lower()
    try:
        if lower.endswith(".svg"):
            check_section(args.file, args, report)
        elif lower.endswith(".3mf"):
            check_mesh(args.file, read_3mf(args.file), args, report)
        elif lower.endswith(".stl"):
            check_mesh(args.file, read_stl(args.file), args, report)
        else:
            print(f"print3d-check: {args.file}: want .stl, .3mf or .svg", file=sys.stderr)
            return 2
    except (OSError, ValueError, ET.ParseError, zipfile.BadZipFile) as err:
        print(f"print3d-check: {args.file}: {err}", file=sys.stderr)
        return 2
    print(f"summary: {report.checks} checks, {report.failures} failed")
    return 1 if report.failures else 0


if __name__ == "__main__":
    sys.exit(main())
