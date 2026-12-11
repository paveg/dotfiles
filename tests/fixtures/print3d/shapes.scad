// tests/print3d.sh: holes that are not round, through an 80 x 20 x 6 block,
// on y = 10. Each is measured by its narrowest width:
//   x = 10  an oval 4.1 x 4.5 (narrowest 4.1)
//   x = 22  a square 3.81 (narrowest 3.81)
//   x = 34  a square socket for a printed 4 mm key, p3d_socket(4) (4.3)
//   x = 48  a slot for a printed 8 x 3 tab, turned 45 degrees (3.3 wide)
//   x = 64  a nut trap 5.7 across flats, turned 15 degrees (5.7)
include <print3d/print3d.scad>
$fa = p3d_fa;
$fs = p3d_fs;

difference() {
  cube([80, 20, 6]);
  translate([10, 10, -1]) scale([4.1 / 4.5, 1, 1]) cylinder(d = 4.5, h = 8);
  translate([22, 10, 3]) cube([3.81, 3.81, 8], center = true);
  translate([34, 10, 3]) cube([p3d_socket(4), p3d_socket(4), 8], center = true);
  translate([48, 10, 3]) rotate(45) cube([p3d_socket(8), p3d_socket(3), 8], center = true);
  translate([64, 10, -1]) rotate(15) cylinder(d = 5.7 / cos(30), h = 8, $fn = 6);
}
