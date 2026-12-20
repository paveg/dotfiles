// tests/print3d.sh: a part larger than the A1 mini's bed must stop the render.
include <print3d/print3d.scad>
size = [200, 20, 10];
p3d_assert_fits(size);
cube(size);
