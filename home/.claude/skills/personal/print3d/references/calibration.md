# Calibration

The defaults in `openscad/print3d.scad` are typical for a 0.4 mm nozzle; a given printer, filament and slicer profile differ by a tenth of a millimetre or two, which is the difference between a part that fits and one that does not. The coupons measure that difference once per material, and every later model starts from it.

## Print the coupons

```sh
mkdir -p ~/print3d/calibration && cd ~/print3d/calibration
cp ~/.claude/skills/print3d/openscad/calibration.scad .
print3d-render --expect 114,80,14 calibration.scad      # part = "all", one plate
```

Hand over `out/calibration.3mf`. Ask the person to print it with the filament and the Bambu Studio process they use for real parts (0.2 mm layers, 4 walls), flat on the bed as it comes, no supports, with X-Y hole and contour compensation at 0. About 15-20 minutes.

What prints (the corner notch marks the end with the smallest size or gap):

- Holes plate, 74 x 34 x 3: a row of through holes, 3 4 5 6 8 10 mm, and a row of pins, the same sizes, 8 mm tall.
- Fit plate, 70 x 40 x 5: round holes for an 8.0 pin and slots for a 10.0 x 4.0 key, each drawn with a gap of 0.0 0.1 0.2 0.3 0.4 mm.
- Key: the 8.0 pin and the 10.0 x 4.0 key on a handle.

## What to ask the person to measure

Ask for these with calipers, in one message:

1. Each pin's diameter, 3 to 10 (measure across two directions, give the smaller).
2. Each hole's diameter, 3 to 10. Caliper inner jaws read small holes poorly; a drill bit's shank that just slides through is a better gauge, so ask for "the largest drill bit that goes through" where they have a set.
3. The holes plate's length (nominal 74.0) and thickness (nominal 3.0).
4. For each round hole on the fit plate, 0.0 to 0.4, how the pin goes in: does not go in / goes in with force / goes in by hand and stays / turns and slides freely / rattles. The same for each slot with the key.

## Compute the values

- `hole_comp` = mean over the holes of (nominal - measured). Ignore 3 mm if it is far off the rest and say so; it is the hardest to measure.
- `pin_comp` = mean over the pins of (nominal - measured); often 0 to 0.05.
- `xy_scale` = 74.0 / measured length; keep 1 unless it differs by more than 0.2 % (0.15 mm).
- Fits, from the round holes (gap is the drawn gap):
  - `fit_press`: the smallest gap that goes in with force.
  - `fit_snug`: the smallest gap that goes in by hand and stays.
  - `fit_slide`: the smallest gap that turns and slides freely.
  - `fit_loose`: `fit_slide` + 0.15.
  If the slots needed a larger gap than the holes for the same feel, keep the larger value and note it; slots and lids use the same fit values.
- When a reading falls between two coupon steps, take the larger gap.

## Record them

Write `~/.local/share/print3d/calibration.json` (create the directory), one entry per material, keeping the raw readings so a value can be recomputed:

```json
{
  "PLA": {
    "date": "2026-12-01",
    "filament": "Bambu PLA Basic, black",
    "process": "0.20mm Standard @BBL A1M, 4 walls, X-Y hole/contour compensation 0",
    "hole_comp": 0.17,
    "pin_comp": 0.02,
    "xy_scale": 1.0,
    "fit_press": 0.1,
    "fit_snug": 0.2,
    "fit_slide": 0.3,
    "fit_loose": 0.45,
    "readings": {
      "holes": {"3": 2.80, "4": 3.82, "5": 4.84, "6": 5.83, "8": 7.84, "10": 9.82},
      "pins": {"3": 2.98, "4": 3.98, "5": 4.97, "6": 5.98, "8": 7.98, "10": 9.98},
      "length": 74.02,
      "thickness": 3.0,
      "round_fit": {"0.0": "no", "0.1": "force", "0.2": "hand", "0.3": "slide", "0.4": "rattle"},
      "slot_fit": {"0.0": "no", "0.1": "force", "0.2": "hand", "0.3": "slide", "0.4": "rattle"}
    },
    "notes": []
  }
}
```

In a model, each value becomes the `p3d_` variable of the same name after the include (`p3d_hole_comp = 0.17;`), with the material and date in a comment.

The file lives outside the dotfiles: it describes one printer, and losing it costs one coupon print. Re-run the coupons after a nozzle change, a new filament brand, or a change of process, and when parts start fitting differently.
