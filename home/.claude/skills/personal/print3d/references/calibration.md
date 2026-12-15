# Calibration

The defaults in `openscad/print3d.scad` are typical for a 0.4 mm nozzle; a given printer, filament and slicer profile differ by a tenth of a millimetre or two, which is the difference between a part that fits and one that does not. The coupons measure that difference once per material, and every later model starts from it.

## Print the coupons

```sh
mkdir -p ~/print3d/calibration && cd ~/print3d/calibration
cp ~/.claude/skills/print3d/openscad/calibration.scad .
print3d-render --expect 114,80,14 calibration.scad      # part = "all", one plate
```

Hand over `out/calibration.3mf`. Ask the person to print it with the filament and the Bambu Studio process they use for real parts (0.2 mm layers, 4 walls), flat on the bed as it comes, no supports, with X-Y hole and contour compensation at 0. About 26 cm3 of plastic; Bambu Studio shows the time, likely 40-60 minutes.

What prints (the corner notch marks the end with the smallest size or gap):

- Holes plate, 74 x 34 x 3: a row of through holes, 3 4 5 6 8 10 mm, and a row of pins, the same sizes, 8 mm tall.
- Fit plate, 97 x 40 x 5: round holes for an 8.0 pin and slots for a 10.0 x 4.0 key, each drawn with a gap of 0.0 to 0.6 mm in steps of 0.1, their bed edges chamfered 0.4 as real parts' are.
- Key: the 8.0 pin and the 10.0 x 4.0 key on a handle.

## What to ask the person to measure

Ask for these with calipers, in one message:

1. Each pin's diameter, 3 to 10 (measure across two directions, give the smaller), and the key's pin and the key, 8.0 and 10.0 x 4.0.
2. Each hole's diameter, 5 to 10, with the calipers' inner jaws, from the top face (the bed side has the elephant's foot). The 3 and 4 mm holes are too small for the jaws: skip them. A drill bit is a gauge only from a set in 0.1 mm steps, with the shank measured.
3. The holes plate's length (nominal 74.0) and thickness (nominal 3.0).
4. For each round hole on the fit plate, 0.0 to 0.6, pushing the key's pin in from the top face, how it goes in: does not go in / goes in with force / goes in by hand and stays / turns and slides freely / rattles. The same for each slot with the key.

## Compute the values

- `hole_comp` = mean over the 5 to 10 mm holes of (nominal - measured).
- `pin_comp` = mean over the pins of (nominal - measured); often 0 to 0.05.
- `xy_scale` = 74.0 / measured length; keep 1 unless it differs by more than 0.2 % (0.15 mm).
- Fits, from the round holes (gap is the drawn gap):
  - `fit_press`: the smallest gap that goes in with force.
  - `fit_snug`: the smallest gap that goes in by hand and stays.
  - `fit_slide`: the smallest gap that turns and slides freely.
  - `fit_loose`: the smallest gap that rattles.
  If the slots needed a larger gap than the holes for the same feel, keep the larger value and note it; slots and lids use the same fit values.
- When a reading falls between two coupon steps, take the larger gap.
- When no step gives a feel (even 0.6 does not slide, or 0.0 already rattles), the material or process is far from the defaults: say so, and print `calibration.scad` again with `gaps` shifted by 0.3 the right way (`-D 'gaps=[0.3,0.4,0.5,0.6,0.7,0.8,0.9]'` after `--`).
- These fits are between printed parts. A bought part uses the same values through `p3d_hole_for()`, which adds the printed pin's error back (`pin_comp`), since a metal pin has none.

## Record them

Write `~/.local/share/print3d/calibration.json` (create the directory), one entry per material, keeping the raw readings so a value can be recomputed:

```json
{
  "Bambu PLA Basic": {
    "date": "2026-12-01",
    "filament": "Bambu PLA Basic, black",
    "process": "0.20mm Standard @BBL A1M, 4 walls, X-Y hole/contour compensation 0",
    "hole_comp": 0.17,
    "pin_comp": 0.02,
    "xy_scale": 1.0,
    "fit_press": 0.1,
    "fit_snug": 0.2,
    "fit_slide": 0.3,
    "fit_loose": 0.5,
    "readings": {
      "holes": {"5": 4.84, "6": 5.83, "8": 7.84, "10": 9.82},
      "pins": {"3": 2.98, "4": 3.98, "5": 4.97, "6": 5.98, "8": 7.98, "10": 9.98},
      "key": {"pin": 7.98, "width": 9.99, "thickness": 3.98},
      "length": 74.02,
      "thickness": 3.0,
      "round_fit": {"0.0": "no", "0.1": "force", "0.2": "hand", "0.3": "slide", "0.4": "slide", "0.5": "rattle", "0.6": "rattle"},
      "slot_fit": {"0.0": "no", "0.1": "force", "0.2": "hand", "0.3": "slide", "0.4": "slide", "0.5": "rattle", "0.6": "rattle"}
    },
    "notes": []
  }
}
```

Key the file by filament (brand, type, colour where it matters), not just the type: a second PLA gets an entry of its own. In a model, each value becomes the `p3d_` variable of the same name after the include (`p3d_hole_comp = 0.17;`), with the material and date in a comment.

The file lives outside the dotfiles: it describes one printer, and losing it costs one coupon print. Re-run the coupons after a nozzle change, a new filament brand, or a change of process, and when parts start fitting differently.
