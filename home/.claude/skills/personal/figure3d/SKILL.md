---
name: figure3d
description: Make an original single-color, flat-backed dog charm for the Bambu Lab A1 mini (犬のフィギュア, キーホルダー, 3Dプリント).
---

# Dog charm

Copy [dog.scad](dog.scad) into the project. Print the loop coupon first and try the ring. Adjust `bore` for clearance, `rim` for stock, `span` for length including the loop and `pup()` for pose. Update the expected dimensions and bore coordinates after edits.

```sh
print3d-render -o out --name loop dog.scad -- -D coupon=true
print3d-render -o out --section 1.5 --expect 40,50,11 dog.scad
print3d-check --hole 0,46,4 out/dog-section-z1.5.svg
for mesh in out/dog.stl out/dog.3mf; do
  print3d-check --single --flat --bore 0,46,4 --expect 40,50,11 "$mesh" || exit 1
done
```

Inspect the views and section. Fix failures in the source. Never silently fill, decimate or crop. Deliver the source, STL and geometry-only millimeter 3MF without printer settings or G-code.

In Bambu Studio, place the back on the bed, face up. Start with A1 mini, 0.4 mm nozzle, 0.12 mm High Quality, supports off and the seam away from the face. Preview layers. Add tree supports only where needed. Try 0.08 mm only for visible stair-stepping.

For a fallback, manually choose a ready-to-print STL on MakerWorld or Printables. Record the creator, URL, license and permitted changes. Skip unclear rights and copied characters.
