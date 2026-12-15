// tests/print3d.sh: a U-shaped block, open towards +y, with a solid 4 mm pin
// standing in its mouth at 15,16. The pin is inside the U's bounding box but
// not inside the U, so it is an outline, not a hole.
$fn = 64;
difference() {
  cube([30, 20, 5]);
  translate([10, 8, -1]) cube([10, 13, 7]);
}
translate([15, 16, 0]) cylinder(d = 4, h = 5);
