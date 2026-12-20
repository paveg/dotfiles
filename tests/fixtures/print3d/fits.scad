include <print3d/print3d.scad>
p3d_fit_slide = 0.25;
p3d_pin_comp = 0.03;

$fa = p3d_fa;
$fs = p3d_fs;

function near(a, b) = abs(a - b) < 1e-9;
assert(near(p3d_socket(8, "snug"), 8.2));
assert(near(p3d_socket(8, "loose"), 8.5));
assert(near(p3d_fit("slide"), 0.25));
assert(near(p3d_socket(8, "slide"), 8.25));
assert(near(p3d_hole_for(6, "press"), 6 + 0.1 + 0.03));
assert(near(p3d_hhole(5), 5.3));
assert(near(p3d_pin(5), 5.03));
assert(near(p3d_len(100), 100));
assert(near(p3d_head_d("M4"), 7.6));
assert(near(p3d_head_depth("M4"), 4.2));
assert(near(p3d_nut_depth("M3"), 2.6));

difference() {
  cube([40, 30, 12]);
  translate([10, 8, 0]) p3d_socket_v(8, 12, "slide");
  translate([30, 8, 0]) p3d_hole_for_v(6, 12, "press");
  translate([-1, 22, 6]) rotate([0, 90, 0]) cylinder(d = p3d_hhole(5), h = 42);
}
