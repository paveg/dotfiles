---
name: print3d
description: >-
  Design a functional part for FDM 3D printing from a photo or a description, as a parametric OpenSCAD model that prints at the size asked for, then render and measure it before handing over STL and 3MF for Bambu Studio. Use for brackets, mounts, clips, car interior parts, desk storage and Gridfinity bins, and for the printer's calibration coupons ("3Dプリント", "3Dプリンタで作りたい", "モデリングして", "STLを作って", "Gridfinity", "A1 mini"). Not for figurines or organic shapes.
---

# print3d

Turn a photo or description of a functional part into a parametric OpenSCAD model that prints at the size asked for, on a Bambu Lab A1 mini. Accuracy is the point. It comes from three things, in this order: real measurements of what the part mates with, compensation calibrated on this printer and material, and measuring the model before handing it over. A good-looking render that is 0.3 mm off is a failed part.

Tools on PATH (built by the dotfiles, `nix/print3d.nix`):

- `openscad`: OpenSCAD development snapshot (Manifold backend), with `BOSL2`, `gridfinity-rebuilt-openscad` and `print3d` (this skill's `openscad/print3d.scad`) on its library path.
- `print3d-render MODEL.scad`: STL, 3MF, five PNG views (iso, front, top, right, bottom) and optional cut sections across z, x or y, then `print3d-check` on each. An OpenSCAD warning fails it. `--help` lists the options.
- `print3d-check FILE`: size, volume, closed mesh, fits the bed; `--expect X,Y,Z`; on a section SVG, every hole's narrowest width, `--hole A,B,D` to assert a hole's narrowest width (a round hole's diameter, a slot's or square's side, a nut trap's across-flats, whatever its turn) and its centre (of the largest circle that fits, so a teardrop's axis), and `--gap A,B,h|v,W` for the width of an open slot.

`print3d.scad` on the library path is the copy the last dotfiles switch installed; the one in this skill's directory is the source. Read the source for the functions; if the two differ, a switch is due.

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

Read `~/.local/share/print3d/calibration.json` (format in `references/calibration.md`) and pick the entry for the filament the person will print with; confirm the filament and the Bambu Studio process match the entry's, since a different brand or process can shift fits by a tenth. If there is none for this filament, use the defaults in `openscad/print3d.scad`, tell the person the first part may need a fit adjustment, and offer the calibration coupons (`references/calibration.md`): one print of under an hour that makes later parts fit first time.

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
- Every hole, slot and pocket comes from the library, by what goes into it. Never type one as its nominal size, and never wrap one function in another: each already holds the whole compensation.
  - Nothing goes in, the hole itself must be d (a cable hole, a vent): `p3d_hole_v(d, h)`, `p3d_hole(d)`; lying horizontal, `p3d_hhole(d)`, with a BOSL2 `teardrop()` from 5 mm up.
  - A screw: `p3d_screw_hole("M3", h, kind = "clearance" | "pilot" | "insert", head = "none" | "counterbore" | "nut")`.
  - A printed pin, key or tab of this design: draw the pin at d, plain (no `p3d_pin()`), and the hole at `p3d_socket(d, fit)` (`p3d_socket_v(d, h, fit)`); a slot for a printed tab w x t, `p3d_socket(w, fit)` x `p3d_socket(t, fit)`.
  - Something bought or measured: a shaft, magnet or bearing, the panel a clip goes over, the box or phone a holder holds by its outside: `p3d_hole_for(d, fit)` (`p3d_hole_for_v(d, h, fit)`) for each of its sizes. A clip over a 2.0 mm panel has a slot `p3d_hole_for(2.0, "snug")` wide.
  - fit is press, snug, slide or loose; its gap is the total across the part, half on each side, never added per side.
- Use BOSL2 for shape: `cuboid(..., rounding=, chamfer=, edges=)`, `attach()`, `teardrop()`; for `threaded_rod()` and `screw_hole()` also `include <BOSL2/threading.scad>` and `include <BOSL2/screws.scad>`. Use Gridfinity Rebuilt for Gridfinity bins and baseplates (`references/design-rules.md`).
- Chamfer the bed edges of anything that mates (`p3d_foot`), and keep walls in multiples of 0.4 mm.
- Call `p3d_assert_fits([x, y, z])` with the part's size.
- One file can hold several parts, chosen with `part = "a" | "b" | "all"`, laid out so "all" fits the bed. Render each with its own name, or the second overwrites the first: `print3d-render --name box-lid box.scad -- -D 'part="lid"'`.
- Calibrated values are assignments to the library's own `p3d_` names. The render fails on a `p3d_` name the library does not define, so a misspelt one cannot be dropped silently; do not invent new `p3d_` names for the model's own variables.

### 4. Render and check, every time

```sh
print3d-render --expect X,Y,Z --section Z1 --section Z2 <part>.scad
```

- `--expect`: the outside size the dimension table says.
- `--section Z`: one height through each critical vertical hole or slot; `--section-x X` or `--section-y Y` through a horizontal one (that section's coordinates are y, z or x, z). Then `print3d-check out/<part>-section-<axis><value>.svg --hole A,B,D ...` for each critical hole: D is the drawn size (what the library function returns; for a slot, its narrower side), A,B its centre. For a slot open on one side, such as a clip's, `--gap A,B,h|v,W`, with A,B a point in the slot and h or v the direction across it. A pass proves the model draws that size at that place, within 0.05 mm.
- Read the PNGs (iso, front, top, right, bottom, and each section). Look for missing or floating features, a wall too thin, a hole in the wrong place, support that would be needed, and, in the bottom view, the face that will sit on the bed (counterbores and nut traps that open there need the part turned over or supports).
- A warning from OpenSCAD fails the render, and leaves no files: it usually means a misspelt variable, which draws a wrong size with every other check green. Fix it; never work around it.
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
| Car cabin, out of direct sun (door pocket, console, under the seat) | PETG | Softens around 70 °C (heat deflection; check the filament's data sheet), tougher than PLA. Prints slightly less accurately: calibrate for it separately. |
| Dashboard top, near the windscreen, rear shelf | Not printable well on the A1 mini | Surfaces there pass 70 °C, and can pass 90 °C, in a Japanese summer. ASA or PC would do, but need an enclosure; Bambu Lab does not recommend ABS/ASA on the open-frame A1 series. Say so, and suggest moving the part out of the sun or a bought part. |
| Flexible (grommets, bumpers) | TPU | Prints on the A1 mini at low speed. Fits differ from PLA's; calibrate TPU separately, and until then use `loose`. |

Not printed at all, whatever is asked: anything on the brakes, steering, seat belts or seats, anything that sits in an airbag's path, and anything that a crash would turn into a projectile near the occupants. Say why, and stop.

## Scope

Functional, prismatic parts: brackets, holders, clips, adapters, boxes, organisers, Gridfinity. For organic shapes or figurines, say this skill does not cover them. For parts that need exact fillets or a STEP file for another CAD, say OpenSCAD exports only meshes and suggest a B-rep tool (build123d) as a separate job.
