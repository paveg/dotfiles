// tests/print3d.sh: what a cut across y shows, in x, z. A 30 x 20 x 12 block
// with a BOSL2 teardrop for a 5 mm horizontal hole along y, its axis at
// x = 10, z = 6, and a clip's slot for a 2.0 mm panel, open at the top,
// from x = 20, z = 4 up.
include <BOSL2/std.scad>
include <print3d/print3d.scad>
$fa = p3d_fa;
$fs = p3d_fs;

difference() {
  cube([30, 20, 12]);
  translate([10, 10, 6]) teardrop(d = p3d_hhole(5), l = 22);
  translate([20, -1, 4]) cube([p3d_hole_for(2.0, "snug"), 22, 9]);
}
