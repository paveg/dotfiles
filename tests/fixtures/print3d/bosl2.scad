// tests/print3d.sh: BOSL2 on the library path; a 30 x 20 x 10 block,
// rounded on its vertical edges.
include <BOSL2/std.scad>
cuboid([30, 20, 10], rounding = 3, edges = "Z", anchor = BOT, $fn = 48);
