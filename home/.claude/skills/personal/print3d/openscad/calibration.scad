// The print3d calibration coupons (references/calibration.md). Everything is
// drawn at its nominal size, with no compensation, so what prints shows the
// printer's and the material's error. Print with the settings real parts use.
//
//   part = "all"    all three, side by side (fits the A1 mini bed)
//   part = "holes"  plate 74 x 34 x 3: holes 3 4 5 6 8 10 in the row nearer
//                   the corner notch, pins 3 4 5 6 8 10 (8 tall) in the other
//   part = "fit"    plate 97 x 40 x 5: round holes 8.0 + gap, slots
//                   10.0 x 4.0 + gap, gaps 0.0 to 0.6 by 0.1 from the notch
//                   end; their bed edges chamfered 0.4, as real parts' are
//   part = "key"    the 8.0 pin and the 10.0 x 4.0 key that test the fit plate
//
// The notch (a 45 degree cut on one corner) marks the end with the smallest
// size or gap. No text, so it renders without fonts.

part = "all";

$fa = 1;
$fs = 0.2;

sizes = [3, 4, 5, 6, 8, 10];
gaps = [0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6];
foot = 0.4;
pitch = 12;

module notch(h) {
  // Cuts the corner at the origin.
  translate([0, 0, -1]) linear_extrude(h + 2) polygon([[-1, -1], [4, -1], [-1, 4]]);
}

// A cylinder with its flats on d, so a hole is d wide in every direction.
module round_out(d, h) {
  n = max(12, ceil(360 / $fa), ceil(PI * d / $fs));
  rotate(180 / n) cylinder(d = d / cos(180 / n), h = h, $fn = n);
}

module holes_plate() {
  difference() {
    cube([74, 34, 3]);
    notch(3);
    for (i = [0 : len(sizes) - 1])
      translate([7 + i * pitch, 9, -1]) round_out(sizes[i], 5);
  }
  for (i = [0 : len(sizes) - 1])
    translate([7 + i * pitch, 25, 3]) cylinder(d = sizes[i], h = 8);
}

module fit_plate() {
  difference() {
    cube([97, 40, 5]);
    notch(5);
    for (i = [0 : len(gaps) - 1]) {
      translate([9 + i * 13, 11, -1]) round_out(8 + gaps[i], 7);
      // The bed edge's chamfer, as p3d_foot gives real parts.
      translate([9 + i * 13, 11, -0.01]) cylinder(d1 = 8 + gaps[i] + 2 * foot, d2 = 8 + gaps[i], h = foot + 0.01);
      translate([9 + i * 13, 29, 2]) cube([10 + gaps[i], 4 + gaps[i], 7], center = true);
      translate([9 + i * 13, 29, -0.01])
        linear_extrude(foot + 0.01, scale = [(10 + gaps[i]) / (10 + gaps[i] + 2 * foot), (4 + gaps[i]) / (4 + gaps[i] + 2 * foot)])
          square([10 + gaps[i] + 2 * foot, 4 + gaps[i] + 2 * foot], center = true);
    }
  }
}

module key() {
  // A base to hold, the 8.0 pin on one end and the 10 x 4 key on the other.
  cube([34, 14, 2]);
  translate([8, 7, 2]) cylinder(d = 8, h = 12);
  translate([26 - 5, 7 - 2, 2]) cube([10, 4, 12]);
}

if (part == "holes" || part == "all") holes_plate();
if (part == "fit") fit_plate();
if (part == "all") translate([0, 40, 0]) fit_plate();
if (part == "key") key();
if (part == "all") translate([80, 0, 0]) key();
