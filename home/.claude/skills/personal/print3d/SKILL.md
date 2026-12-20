---
name: print3d
description: >-
  Model functional FDM parts from photos or descriptions for the Bambu Lab A1 mini. Use for brackets, mounts, clips, adapters, car interiors, desk storage, Gridfinity bins and calibration coupons ("3Dプリント", "3Dプリンタで作りたい", "モデリングして", "STLを作って", "Gridfinity", "A1 mini"). Excludes figurines and organic shapes.
---

# print3d

Deliver parametric OpenSCAD, STL and 3MF for Bambu Studio. For exact fillets or STEP, suggest a separate build123d job.

Stop and explain the risk for brakes, steering, seats, seat belts, airbag paths or anything that could become a projectile near occupants in a crash.

Assume an open-frame A1 mini, one 0.4 mm nozzle and one filament without AMS. Split parts larger than 180 x 180 x 180 mm with alignment pins or a dovetail and screw. Preserve scale.

If `openscad`, `print3d-render` or `print3d-check` is missing, stop and report it. A personal dotfiles switch installs them and refreshes the library from `openscad/print3d.scad`. Read that source and `references/design-rules.md` before modelling.

## Measure

Review photos, then ask once for missing details that affect the design.

- What does it hold or mate with? Ask about weight, pull, vibration and hinges.
- Get caliper readings for hole spacing and diameters, panel thickness and outside dimensions. Identify screws and inserts, including thread type and length.
- Check available space, obstructions, mounting location and sun exposure. Request a square-on photo with a ruler or calipers in the same plane.

Estimate only cosmetic features from photos. Record each dimension, value in mm, source (measured, given, estimated or derived) and criticality. Show any critical estimates before modelling. Without calipers, use `loose` and treat the first print as a test.

## Calibrate

Match filament brand and Bambu Studio process to `~/.local/share/print3d/calibration.json`. Either can shift fits by 0.1 mm. Without a match, offer the coupons in `references/calibration.md` or use library defaults and flag possible fit adjustments.

Set Bambu Studio X-Y hole and contour compensation to 0 because the model compensates. Keep default elephant foot compensation and chamfer mating bed edges with `p3d_foot`.

## Model

Default to `~/print3d/<part>/<part>.scad`. Record purpose, mating part, material, orientation, supports, measurement sources and dates. After the includes, set each calibrated value with its material and date or mark the defaults uncalibrated. Reserve `p3d_` for library names.

```openscad
include <BOSL2/std.scad>
include <print3d/print3d.scad>

p3d_hole_comp = 0.16;
p3d_fit_slide = 0.25;
$fa = p3d_fa;
$fs = p3d_fs;
```

Name measured and design dimensions at the top. Derive dependent values from them. Use multiples of 0.4 mm for walls and call `p3d_assert_fits([x,y,z])`.

Choose one compensation per hole, slot or pocket. Fits (`press`, `snug`, `slide`, `loose`) specify the total gap across both sides.

| Mating feature | Model |
|---|---|
| Vent or cable opening | `p3d_hole_v(d,h)` or `p3d_hole(d)`. For horizontal holes use `p3d_hhole(d)` and a BOSL2 teardrop from 5 mm up. |
| Screw | `p3d_screw_hole("M3", h, kind="clearance", head="none")`. Other kinds are `pilot` and `insert`. Heads include `counterbore` and `nut`. |
| Printed pin or tab | Draw the pin at nominal size. Use `p3d_socket_v(d,h,fit)` or `p3d_socket(d,fit)` for each opening dimension, including tab width and thickness. |
| Measured panel, shaft, magnet, bearing or device | Use `p3d_hole_for_v(d,h,fit)` or `p3d_hole_for(d,fit)` per dimension. A clip slot over a 2 mm panel takes `p3d_hole_for(2,"snug")`. |

Use BOSL2 `cuboid` with rounding, chamfers and selected edges, `attach` and `teardrop`. Include `BOSL2/threading.scad` for `threaded_rod` and `BOSL2/screws.scad` for `screw_hole`. Use Gridfinity Rebuilt for bins and baseplates.

## Verify and deliver

Render against the outside dimensions in the table. For several parts, fit the `part="all"` layout on the bed and name each export separately.

```sh
print3d-render --expect X,Y,Z --section Z1 --section Z2 model.scad
print3d-render --name box-lid box.scad -- -D 'part="lid"'
```

Cut through every critical opening. Use `--section` for XY, `--section-x` for YZ or `--section-y` for XZ. Run `print3d-check out/<part>-section-<axis><value>.svg` with these measurements within 0.05 mm.

- `--hole A,B,D` checks the largest inscribed circle's centre (the axis for a teardrop) and the drawn narrowest width after compensation, including rotated slots and nut flats.
- `--gap A,B,h|v,W` checks an open slot horizontally or vertically across an interior point.

Inspect iso, front, top, right, bottom and section PNGs for missing or floating geometry, thin walls, misplaced holes and unsupported spans. Flip the part or add supports for downward-facing counterbores or nut traps. Fix warnings and failed checks, then render again before delivery.

Share the editable source, variables to adjust, `out/<part>.3mf` for Bambu Studio and `out/<part>.stl`. Explain orientation relative to load, supports, material, layer height, four walls, 25-40% gyroid infill and first-print checks. For critical fits, first print a 3-5 mm mating slice using `intersection()` with a slab and `part="fit-test"`.

Ask how it fitted. Correct isolated measurement errors in the model. For repeated errors in one direction, rerun coupons or adjust calibration and record the reason in `notes`.

## Material

| Use | Material | Why |
|---|---|---|
| Desk storage, indoor parts | PLA | Prints easiest and most accurately. Softens from about 55-60 °C. |
| Car cabin, out of direct sun (door pocket, console, under the seat) | PETG | Softens around 70 °C (heat deflection; check the filament's data sheet), tougher than PLA. Prints slightly less accurately: calibrate for it separately. |
| Dashboard top, near the windscreen, rear shelf | Not printable well on the A1 mini | Surfaces there pass 70 °C, and can pass 90 °C, in a Japanese summer. ASA or PC would do, but need an enclosure; Bambu Lab does not recommend ABS/ASA on the open-frame A1 series. Say so, and suggest moving the part out of the sun or a bought part. |
| Flexible (grommets, bumpers) | TPU | Prints on the A1 mini at low speed. Fits differ from PLA's; calibrate TPU separately, and until then use `loose`. |
