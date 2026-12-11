// tests/print3d.sh: one hole of each kind print3d.scad draws, in a 60 x 20 x 10
// block, at x = 5, 15, 25, 35, 45, 55 on y = 10.
include <print3d/print3d.scad>
// The calibrated value for this test; the last assignment wins.
p3d_hole_comp = 0.1;

$fa = p3d_fa;
$fs = p3d_fs;

difference() {
  cube([60, 20, 10]);
  translate([5, 10, 0]) p3d_hole_v(5, 10);
  translate([15, 10, 0]) p3d_screw_hole("M3", 10);
  translate([25, 10, 0]) p3d_screw_hole("M3", 10, kind = "pilot");
  translate([35, 10, 0]) p3d_screw_hole("M3", 10, kind = "insert");
  translate([45, 10, 0]) p3d_screw_hole("M4", 10, head = "counterbore");
  translate([55, 10, 0]) p3d_screw_hole("M3", 10, head = "nut");
}
p3d_assert_fits([60, 20, 10]);
