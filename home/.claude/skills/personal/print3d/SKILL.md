---
name: print3d
description: >-
  Design a functional part for FDM 3D printing from a photo or a description, as a parametric OpenSCAD model that prints at the size asked for, then render and measure it before handing over STL and 3MF for Bambu Studio. Use for brackets, mounts, clips, car interior parts, desk storage and Gridfinity bins, and for the printer's calibration coupons ("3Dプリント", "3Dプリンタで作りたい", "モデリングして", "STLを作って", "Gridfinity", "A1 mini"). Not for figurines or organic shapes.
---

# print3d

Turn a photo or description of a functional part into a parametric OpenSCAD model that prints at the size asked for, on a Bambu Lab A1 mini. Accuracy is the point. It comes from three things, in this order: real measurements of what the part mates with, compensation calibrated on this printer and material, and measuring the model before handing it over. A good-looking render that is 0.3 mm off is a failed part.

Tools on PATH (built by the dotfiles, `nix/print3d.nix`):

- `openscad`: OpenSCAD development snapshot (Manifold backend), with `BOSL2`, `gridfinity-rebuilt-openscad` and `print3d` (this skill's `openscad/print3d.scad`) on its library path.
- `print3d-render MODEL.scad`: STL, 3MF, four PNG views and optional cut sections, then `print3d-check` on each. `--help` lists the options.
- `print3d-check FILE`: size, volume, closed mesh, fits the bed; `--expect X,Y,Z`; on a section SVG, every hole's centre and diameter, and `--hole X,Y,D` to assert one.

If they are missing, say so and stop: the dotfiles' switch installs them on the personal hosts.

## Printer facts

- Bambu Lab A1 mini: 180 x 180 x 180 mm build volume, open frame, one 0.4 mm nozzle (assume it unless told otherwise), one filament at a time (no AMS). A part that does not fit is split, with alignment pins or a dovetail and a screw, never scaled.
- Bambu Studio is the slicer. Model compensation and slicer compensation must not both apply: the model compensates, so Bambu Studio's X-Y hole compensation and X-Y contour compensation stay at 0. Elephant foot compensation can stay at its default; the model still chamfers bed edges that mate.

## Workflow

### 1. Understand the part

Read the photos. Then ask, in one message, only what decides the shape:

- What the part does, what it mates with or holds, and the load (weight, a pull, vibration, a hinge).
- The dimensions that must be right, measured with calipers: mounting hole spacing and diameter, thickness of the panel or edge it clips to, the outside of the thing it holds, the screws or inserts to be used (M3 x 10, a 3 x 10 tapping screw, M3 heat-set inserts). For a photo, ask for one taken square-on with calipers or a ruler in the same plane.
- Where it lives. In a car: in the cabin out of the sun, on the dashboard, near the windscreen? (Material, below.)
- Limits: the space it must fit in, what it must not cover.

Estimate from a photo only what does not mate with anything (a cosmetic radius, a label recess), and say that it is estimated. Never take a mating dimension from a photo alone; ask. If the person does not have calipers, design with generous fits (`loose`) and say the first print is a test.

Write a dimension table before modelling: name, value, source (measured / given / estimated from photo / derived), and whether it is critical. Show it to the person when anything critical is estimated.

### 2. Load the calibration

Read `~/.local/share/print3d/calibration.json` (format in `references/calibration.md`) and pick the entry for the material. If there is none for this material, use the defaults in `openscad/print3d.scad`, tell the person the first part may need a fit adjustment, and offer the calibration coupons (`references/calibration.md`): one 15-minute print that makes every later part fit first time.

### 3. Model

Work in a directory per part, `~/print3d/<part-name>/` unless the person names another, with `<part-name>.scad` in it. Read `references/design-rules.md` before the first model in a session.

The file's shape:

```openscad
// <What the part is>, for <what it mates with>. Bambu Lab A1 mini, <material>.
// Print: <orientation>, <supports or none>. Measured: <date and source of the critical dimensions>.
include <BOSL2/std.scad>
include <print3d/print3d.scad>

// Calibration, <material>, <date> (~/.local/share/print3d/calibration.json).
p3d_hole_comp = 0.16;
p3d_fit_slide = 0.25;
// ...every calibrated value, or "defaults, not calibrated".

/* [Measured] */
panel_thickness = 2.0;      // measured, calipers
hole_spacing = 48.0;        // measured, centre to centre
/* [Design] */
wall = 2.4;                 // 6 lines of 0.4
// ...

$fa = p3d_fa;
$fs = p3d_fs;
```

Rules:

- Every dimension that matters is a named variable at the top, in mm, with where it came from. Derived values are computed from them, never typed in again.
- Holes go through the library: `p3d_hole_v(d, h)`, `p3d_screw_hole("M3", h, kind = "clearance" | "pilot" | "insert", head = "none" | "counterbore" | "nut")`, `p3d_hole(d)`, `p3d_hhole(d)` for a horizontal hole (with a BOSL2 `teardrop()` from 5 mm up), `p3d_hole_for(d, fit)` for a bought part (magnet, bearing, shaft). Two printed parts that mate: `p3d_socket(d, fit)` or a gap of `p3d_fit(fit)`. Never type a hole as its nominal size.
- Use BOSL2 for shape: `cuboid(..., rounding=, chamfer=, edges=)`, `attach()`, `teardrop()`, `threaded_rod()`, `screw_hole()`. Use Gridfinity Rebuilt for Gridfinity bins and baseplates (`references/design-rules.md`).
- Chamfer the bed edges of anything that mates (`p3d_foot`), and keep walls in multiples of 0.4 mm.
- Call `p3d_assert_fits([x, y, z])` with the part's size.
- One file can hold several parts, chosen with `part = "a" | "b" | "all"`, laid out so "all" fits the bed.

### 4. Render and check, every time

```sh
print3d-render --expect X,Y,Z --section Z1 --section Z2 <part>.scad
```

- `--expect`: the outside size the dimension table says.
- `--section`: one height through each critical hole or slot. Then `print3d-check out/<part>-section-z<Z>.svg --hole X,Y,D ...` for each critical hole: D is the drawn diameter (nominal plus compensation), so a pass proves the model draws what the table says.
- Read the PNGs (iso, front, top, right, and each section). Look for missing or floating features, a wall too thin, a hole in the wrong place, support that would be needed, and the face that will sit on the bed.
- Fix and render again until every check passes and the views look right. Do not hand over a model with a failing check.

### 5. Hand over

Give the person, briefly:

- The files: `out/<part>.3mf` (open in Bambu Studio) and `out/<part>.stl`, and the `.scad` with the variables to change.
- Orientation on the bed and why (`references/design-rules.md`: layer lines across the load), supports if any, and settings: material, walls (4 for a functional part), infill (25-40 % gyroid), layer height.
- What to check on the first print, and, for a critical fit, a fit test first: a 3-5 mm slice of just the mating region (`intersection()` with a slab, `part = "fit-test"`), which prints in minutes.

### 6. After the print

Ask how it fitted. Change the model's variables, not the compensation, for a one-off (the person's measurement was off). When fits are off in the same direction across parts, the calibration is: re-run the coupons or adjust the entry, and record what changed and why in `calibration.json`'s `notes`.

## Material

| Use | Material | Why |
|---|---|---|
| Desk storage, indoor parts | PLA | Prints easiest and most accurately. Softens from about 55-60 °C. |
| Car cabin, out of direct sun (door pocket, console, under the seat) | PETG | Holds to about 75-80 °C, tougher. Prints slightly less accurately: calibrate for it separately. |
| Dashboard top, near the windscreen, rear shelf | Not printable well on the A1 mini | Surfaces there exceed 80 °C in a Japanese summer. ASA or PC would do, but need an enclosure; Bambu Lab does not recommend ABS/ASA on the open-frame A1 series. Say so, and suggest moving the part out of the sun or a bought part. |
| Flexible (grommets, bumpers) | TPU | Prints on the A1 mini at low speed; fits need larger gaps. |

Not printed at all, whatever is asked: anything on the brakes, steering, seat belts or seats, anything that sits in an airbag's path, and anything that a crash would turn into a projectile near the occupants. Say why, and stop.

## Scope

Functional, prismatic parts: brackets, holders, clips, adapters, boxes, organisers, Gridfinity. For organic shapes or figurines, say this skill does not cover them. For parts that need exact fillets or a STEP file for another CAD, say OpenSCAD exports only meshes and suggest a B-rep tool (build123d) as a separate job.
