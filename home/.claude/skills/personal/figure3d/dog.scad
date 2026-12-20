$fn = 48;
coupon = false;
span = 50;
bore = 4;
rim = 2;
wall = 2 * 0.45;
outer = bore / 2 + rim;
loop_y = span - outer;
ear_x = 11;
head_rx = 14;
root_rx = 4;
body_scale = (loop_y - 2) / 44;
assert(outer * cos(180 / $fn) - bore / 2 / cos(180 / $fn) >= wall && bore > 0);
assert(body_scale * (head_rx * sqrt(1 - pow(6 / 12, 2)) + root_rx - ear_x) >= wall);

module oval(x, y, rx, ry, rz, z = 0) {
    translate([x, y, z]) scale([rx, ry, rz]) sphere(1);
}

module pup() {
    oval(0, 14, 10, 12, 7);
    oval(0, 31, head_rx, 12, 8);
    for (side = [-1, 1]) scale([side, 1, 1]) {
        hull() {
            oval(ear_x, 37, root_rx, 4, 5);
            oval(ear_x + 5, 26, 4, 6, 4);
        }
        oval(6, 4, 5, 4, 5);
        oval(4, 12, 3, 7, 3, 4);
        oval(5.5, 32, 1.55, 1.9, 1.6, 7);
    }
    oval(0, 26, 6, 4.5, 3, 7);
    hull() {
        for (x = [-1, 1]) oval(x, 28, 1.4, 1.2, 1.2, 9.8);
        oval(0, 26.7, 1, 1, 1, 10);
    }
    hull() {
        oval(8, 8, 3, 3, 3);
        oval(14, 11, 3, 3, 3);
    }
    hull() {
        oval(14, 11, 3, 3, 3);
        oval(16, 16, 2.5, 3, 3);
    }
}

difference() {
    union() {
        if (!coupon) intersection() {
            scale([body_scale, body_scale, 1]) pup();
            translate([-span, -span, 0]) cube([2 * span, 2 * span, 20]);
        }
        hull() {
            translate([0, loop_y, 0]) cylinder(h = 3, r = outer);
            translate([0, loop_y - outer - 2, 0]) cylinder(h = 3, r = 3);
        }
    }
    translate([0, loop_y, -1]) cylinder(h = 22, r = bore / 2 / cos(180 / $fn));
}
