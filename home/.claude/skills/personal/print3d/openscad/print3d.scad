// print3d.scad: dimensions for FDM parts that print at the size they are drawn.
//
//   include <print3d/print3d.scad>
//   p3d_hole_comp = 0.16;   // the calibrated values, after the include:
//   p3d_fit_slide = 0.25;   // OpenSCAD keeps the last assignment
//
// Every p3d_* number below is a default for a 0.4 mm nozzle on a Bambu Lab
// A1 mini with Bambu Studio's X-Y hole and contour compensation at 0. The
// print3d skill copies the calibrated values for the material over them
// (references/calibration.md). Lengths are in millimetres. A diameter is a
// diameter, never a radius.

// Printer and slicer.
p3d_nozzle = 0.4;
p3d_layer = 0.2;
p3d_bed = [180, 180, 180];

// Added to the drawn diameter of a vertical hole so that it prints at its
// nominal size (holes print small). Calibrated: nominal - measured, averaged.
p3d_hole_comp = 0.2;
// Added on top of p3d_hole_comp for a hole whose axis lies in XY: its top
// sags. Use a teardrop (BOSL2 teardrop()) as well from about 5 mm up.
p3d_hhole_extra = 0.1;
// Added to the drawn diameter of a pin or boss. Calibrated: nominal - measured.
p3d_pin_comp = 0;
// Scale for long XY lengths. Calibrated: drawn / measured plate length; leave
// at 1 unless it is off by more than 0.2 %.
p3d_xy_scale = 1;

// The total gap (across a diameter, or across both sides of a slot: half of
// it on each side) between two printed parts that mate, both drawn without
// compensation: the pin at its size, the hole at size + gap. Never wrap these
// in p3d_hole() or p3d_pin(); the fit coupon's readings already hold both
// errors. Calibrated on the fit coupon.
p3d_fit_press = 0.1;   // goes in with force, stays put
p3d_fit_snug = 0.2;    // goes in by hand, holds by friction
p3d_fit_slide = 0.3;   // slides and turns freely
p3d_fit_loose = 0.5;   // drops in, rattles

// Chamfer on edges that touch the bed, against elephant's foot.
p3d_foot = 0.4;

// Facets: fine enough that a 3 mm hole is round. Models set these too.
p3d_fa = 1;
p3d_fs = 0.2;

function p3d_fit(kind) =
  kind == "press" ? p3d_fit_press
  : kind == "snug" ? p3d_fit_snug
  : kind == "slide" ? p3d_fit_slide
  : kind == "loose" ? p3d_fit_loose
  : assert(false, str("p3d_fit: unknown kind '", kind, "', want press, snug, slide or loose"));

// Drawn diameter of a vertical hole that must print at d.
function p3d_hole(d) = d + p3d_hole_comp;
// Drawn diameter of a horizontal hole that must print at d.
function p3d_hhole(d) = d + p3d_hole_comp + p3d_hhole_extra;
// Drawn diameter of a pin or boss that must print at d.
function p3d_pin(d) = d + p3d_pin_comp;
// Drawn size of a hole or slot for a printed pin or key drawn at d, with a
// fit. The pin is drawn at d itself, with no p3d_pin().
function p3d_socket(d, fit = "slide") = d + p3d_fit(fit);
// Drawn size of a hole, slot or pocket for something bought or measured, of
// size d: a shaft, a magnet, a bearing, a 2.0 mm panel a clip goes over, a
// phone held by its outside. It is a pin with no printing error, so it needs
// the printed pin's error added back to the coupon's gap.
function p3d_hole_for(d, fit = "press") = d + p3d_fit(fit) + p3d_pin_comp;
// A long XY length, scaled.
function p3d_len(l) = l * p3d_xy_scale;

// Metric screws. Columns: name, clearance hole (ISO 273 medium), pilot hole
// for a machine screw cut straight into plastic, heat-set insert hole (as the
// common inserts' makers specify; check the maker of the ones at hand), hex
// nut across flats and thickness (ISO 4032), socket head diameter and height
// (ISO 4762). Every value is the size the part has; the functions add the
// compensation.
p3d_screws = [
  ["M2", 2.4, 1.7, 3.2, 4.0, 1.6, 3.8, 2.0],
  ["M2.5", 2.9, 2.2, 3.6, 5.0, 2.0, 4.5, 2.5],
  ["M3", 3.4, 2.6, 4.0, 5.5, 2.4, 5.5, 3.0],
  ["M4", 4.5, 3.4, 5.6, 7.0, 3.2, 7.0, 4.0],
  ["M5", 5.5, 4.3, 6.4, 8.0, 4.7, 8.5, 5.0],
  ["M6", 6.6, 5.1, 8.0, 10.0, 5.2, 10.0, 6.0],
];

function p3d_screw(name) =
  let (rows = [for (row = p3d_screws) if (row[0] == name) row])
  assert(len(rows) == 1, str("p3d_screw: unknown screw '", name, "', want one of M2, M2.5, M3, M4, M5, M6"))
  rows[0];

// Drawn diameters for a screw. kind: clearance, pilot or insert. An insert
// hole is drawn at the maker's size, which already allows for printing.
function p3d_screw_d(name, kind = "clearance") =
  let (row = p3d_screw(name))
  kind == "clearance" ? p3d_hole(row[1])
  : kind == "pilot" ? p3d_hole(row[2])
  : kind == "insert" ? row[3]
  : assert(false, str("p3d_screw_d: unknown kind '", kind, "', want clearance, pilot or insert"));
// Drawn across-flats and depth of a nut trap, and diameter and depth of a
// counterbore for a socket head.
function p3d_nut_af(name) = p3d_screw(name)[4] + p3d_hole_comp + 0.1;
function p3d_nut_depth(name) = p3d_screw(name)[5] + 0.2;
function p3d_head_d(name) = p3d_hole(p3d_screw(name)[6] + 0.4);
function p3d_head_depth(name) = p3d_screw(name)[7] + 0.2;

// A cylinder whose polygon has its flats, not its corners, on diameter d, so
// a hole cut with it is at least d wide in every direction. center as
// cylinder().
module p3d_cylinder_out(d, h, center = false) {
  n = max(12, ceil(360 / p3d_fa), ceil(PI * d / p3d_fs));
  rotate(180 / n) cylinder(d = d / cos(180 / n), h = h, center = center, $fn = n);
}

// A vertical hole that prints at d, from z = -0.01 to h + 0.01; subtract it.
module p3d_hole_v(d, h) {
  translate([0, 0, -0.01]) p3d_cylinder_out(p3d_hole(d), h + 0.02);
}

// A vertical hole for a printed pin drawn at d, with a fit; subtract it.
module p3d_socket_v(d, h, fit = "slide") {
  translate([0, 0, -0.01]) p3d_cylinder_out(p3d_socket(d, fit), h + 0.02);
}

// A vertical hole for a bought or measured round part of diameter d, with a
// fit; subtract it.
module p3d_hole_for_v(d, h, fit = "press") {
  translate([0, 0, -0.01]) p3d_cylinder_out(p3d_hole_for(d, fit), h + 0.02);
}

// A vertical screw hole of the given kind, through h, from z = 0 up; with
// head = "counterbore" or "nut", the recess opens at z = 0 (print that face
// down only with supports, or turn the part over).
module p3d_screw_hole(name, h, kind = "clearance", head = "none") {
  translate([0, 0, -0.01]) p3d_cylinder_out(p3d_screw_d(name, kind), h + 0.02);
  if (head == "counterbore")
    translate([0, 0, -0.01]) p3d_cylinder_out(p3d_head_d(name), p3d_head_depth(name) + 0.01);
  else if (head == "nut")
    translate([0, 0, -0.01]) cylinder(d = p3d_nut_af(name) / cos(30), h = p3d_nut_depth(name) + 0.01, $fn = 6);
  else
    assert(head == "none", str("p3d_screw_hole: unknown head '", head, "', want none, counterbore or nut"));
}

// Fails the render when a part of this size does not fit the bed.
module p3d_assert_fits(size) {
  assert(size[0] <= p3d_bed[0] && size[1] <= p3d_bed[1] && size[2] <= p3d_bed[2],
    str("p3d_assert_fits: ", size, " does not fit the bed ", p3d_bed, "; split the part"));
}
