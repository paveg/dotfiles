# Design rules for FDM parts on the A1 mini

Defaults for a 0.4 mm nozzle and 0.2 mm layers. The numbers that depend on the printer and material come from the calibration (`calibration.md`); these are the ones that do not.

## Accuracy

- Holes print small, pins print about right: every hole, slot and pocket comes from the library, by what goes into it (SKILL.md, step 3): `p3d_hole()` when nothing does, `p3d_socket()` for a printed pin, `p3d_hole_for()` for a bought or measured part. Horizontal holes also sag at the top (`p3d_hhole()`, and a BOSL2 `teardrop()` from about 5 mm up, which also prints without support).
- OpenSCAD draws a circle as a polygon with its corners on the circle, so a coarse hole is smaller than drawn. `$fa = p3d_fa; $fs = p3d_fs;` in every model (`print3d.scad` sets 1 degree and 0.2 mm), so circles have hundreds of sides; the library's holes also put the polygon's flats on the diameter (`p3d_cylinder_out()`).
- Heights land on layers: features that must be exact in Z (a ledge, a slot's floor) sit on multiples of 0.2 mm from the bed.
- The first layers squash outwards (elephant's foot). Chamfer every edge on the bed that mates with something by `p3d_foot` (0.4 mm), e.g. BOSL2 `cuboid(..., chamfer = p3d_foot, edges = BOT)`.
- Long parts: scale lengths over 100 mm with `p3d_len()` once `p3d_xy_scale` is calibrated.
- Do not stack tolerances by hand. A part that mates on two faces gets the fit gap once per interface, from the variables.
- For a fit that matters, print a 3-5 mm slice of the mating region first.

## Strength

- Layers are the weak direction: a printed part is roughly half as strong pulling layers apart as along them. Orient so the main load runs along the layers. A hook or clip prints lying on its side, so it bends along the layers, not across them. A bracket's screw holes print vertical where possible (round, and the screw clamps the layers together).
- Walls are what carry load, not infill: 4 walls (1.6-1.8 mm) for functional parts; minimum 2 walls (0.8 mm) anywhere. Keep wall thicknesses multiples of 0.4.
- Bosses for screws: outside diameter at least 2.5 x the screw size; a machine screw cut into a pilot hole holds for a few assemblies; for anything taken apart repeatedly use heat-set inserts (`kind = "insert"`) or a captured nut (`head = "nut"`).
- Thread engagement into plastic: at least 2 x the screw diameter.
- Inside corners under load get a radius (1-2 mm); a sharp inside corner starts the crack.
- Snap fits and clips: deflection along the layers, a root radius, and a length at least 5 x the thickness; PETG takes repeated flexing better than PLA.

## Printability

- Overhangs up to 45 degrees print without support; beyond that, change the shape (chamfer instead of fillet on a downward face, a teardrop instead of a round hole) before adding support.
- Bridges up to about 10 mm print clean; longer ones sag.
- The face on the bed is the flattest and most accurate. Choose it first, then shape the part so it needs no support.
- Minimum feature: 0.8 mm wide (two lines), 0.4 mm high (two layers).
- Text: embossed or engraved 0.6 mm or more, 5 mm high or more, and only when the person asks for it.

## Screws (what `print3d.scad` knows)

| | Clearance | Pilot (machine screw into plastic) | Heat-set insert hole | Nut AF x thickness | Socket head d x h |
|---|---|---|---|---|---|
| M2 | 2.4 | 1.7 | 3.2 | 4.0 x 1.6 | 3.8 x 2.0 |
| M2.5 | 2.9 | 2.2 | 3.6 | 5.0 x 2.0 | 4.5 x 2.5 |
| M3 | 3.4 | 2.6 | 4.0 | 5.5 x 2.4 | 5.5 x 3.0 |
| M4 | 4.5 | 3.4 | 5.6 | 7.0 x 3.2 | 7.0 x 4.0 |
| M5 | 5.5 | 4.3 | 6.4 | 8.0 x 4.7 | 8.5 x 5.0 |
| M6 | 6.6 | 5.1 | 8.0 | 10.0 x 5.2 | 10.0 x 6.0 |

Sizes are of the hole or the part; the library adds the compensation, except for insert holes, which are drawn at the size the insert's maker gives (the values above are common ones; ask which inserts the person has). Tapping screws (タッピングビス) into plastic: pilot about 0.8 x the screw's diameter, through `p3d_hole()`.

## Gridfinity (desk storage)

Gridfinity is a modular storage standard: a 42 x 42 mm grid, heights in 7 mm units, bins that sit on a baseplate and stack. Use it for drawer and desk organisers unless the person wants a box of an exact outside size.

```openscad
include <gridfinity-rebuilt-openscad/gridfinity-rebuilt-bins.scad>
gridx = 2;       // grid units in x (42 mm each, the bin is 0.5 mm smaller)
gridy = 1;
gridz = 3;       // 7 mm units, without the stacking lip
divx = 2;        // compartments
divy = 1;
```

Assign the library's customizer variables after the include, as above; its own file lists them all (`gridfinity-rebuilt-bins.scad`, `gridfinity-rebuilt-baseplate.scad`). The library centres the bin on the origin; that is expected. A 4 x 4 baseplate (168 mm) is the largest that fits the A1 mini; larger drawers take several, side by side.

## Sources

- BOSL2 (BelfrySCAD): the OpenSCAD library for rounding, chamfers, attachments, threads and teardrops.
- Gridfinity, by Zack Freedman, and Gridfinity Rebuilt (kennetek) for the parametric bins.
- Calibration practice: hole and pin gauges and fit-test coupons are the common FDM method (CNC Kitchen's and Prusa's tolerance tests are the usual references); this skill's coupons follow it.
- Screw sizes: ISO 273 (clearance), ISO 4032 (nuts), ISO 4762 (socket heads); insert holes as CNC Kitchen and ruthex specify for their M2-M6 inserts.
- Bambu Lab's A1 mini specifications (180 mm cube) and its filament guide (ABS/ASA not recommended on the A1 series).
