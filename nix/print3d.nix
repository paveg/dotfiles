# The tools behind the personal print3d skill (docs/design.md "3D print
# modelling"): openscad, print3d-render and print3d-check in one package.
#
# openscad is nixpkgs' development snapshot, which has the Manifold backend,
# wrapped with BOSL2, Gridfinity Rebuilt and the skill's own print3d.scad on
# its library path. Only bin/ reaches the output: on macOS the package keeps
# OpenSCAD.app under Applications/, which home-manager would copy into
# ~/Applications/Home Manager Apps against ADR 0014, so the wrapper runs the
# binary inside the store's bundle instead. On Linux the wrapper defaults to
# Mesa's software renderer, so PNG export needs no GPU or display.
{ pkgs }:
let
  inherit (pkgs) lib;
  openscad = pkgs.openscad-unstable;
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
  # On macOS the package names its binary openscad-unstable (its postInstall).
  bin = if isDarwin then "openscad-unstable" else "openscad";

  # Gridfinity Rebuilt: the community's parametric Gridfinity bins and
  # baseplates, MIT.
  gridfinity = pkgs.openscadPackages.buildOpenSCADPackage {
    pname = "gridfinity-rebuilt-openscad";
    version = "2.0.0";
    src = pkgs.fetchgit {
      url = "https://github.com/kennetek/gridfinity-rebuilt-openscad";
      rev = "refs/tags/2.0.0";
      hash = "sha256-BOy22w5Lgk75t8g8DROTUpDI4bcxFdLIJH0x5KxZFcI=";
    };
    installTargets = [
      "*.scad"
      "src"
    ];
    meta.license = lib.licenses.mit;
  };

  # The skill's library, from the checkout, as include <print3d/print3d.scad>.
  print3dScad = pkgs.openscadPackages.buildOpenSCADPackage {
    pname = "print3d";
    version = "1";
    src = ../home/.claude/skills/personal/print3d/openscad;
    installTargets = [ "*.scad" ];
  };

  # The two from outside this repository, whose licences the package carries.
  thirdParty = [
    pkgs.openscadPackages.bosl2
    gridfinity
  ];
  libraries = thirdParty ++ [ print3dScad ];

  mesa = pkgs.mesa;
  softwareGl = lib.optionalString (!isDarwin) ''
    --set-default LIBGL_ALWAYS_SOFTWARE true \
    --set-default LIBGL_DRIVERS_PATH ${mesa}/lib/dri \
    --set-default __GLX_VENDOR_LIBRARY_NAME mesa \
    --set-default __EGL_VENDOR_LIBRARY_FILENAMES ${mesa}/share/glvnd/egl_vendor.d/50_mesa.json \
    --prefix LD_LIBRARY_PATH : ${mesa}/lib \
  '';

  openscadWrapped = pkgs.runCommand "openscad-print3d-wrapper" { nativeBuildInputs = [ pkgs.makeWrapper ]; } ''
    makeWrapper ${openscad}/bin/${bin} $out/bin/openscad \
      ${softwareGl} --set OPENSCADPATH ${lib.makeSearchPath "share/openscad/libraries" libraries}
  '';

  check = pkgs.writers.writePython3Bin "print3d-check" { flakeIgnore = [ "E501" ]; } (builtins.readFile ./print3d/check.py);

  render = pkgs.writeShellApplication {
    name = "print3d-render";
    runtimeInputs = [
      openscadWrapped
      check
      pkgs.coreutils
      pkgs.gnugrep
    ];
    text = builtins.readFile ./print3d/render.sh;
  };
in
pkgs.symlinkJoin {
  name = "print3d-tools-${openscad.version}";
  paths = [
    openscadWrapped
    check
    render
  ];
  passthru = { inherit openscad libraries; };
  meta = {
    description = "OpenSCAD with BOSL2, Gridfinity Rebuilt and print3d.scad, plus the print3d render and check tools";
    # OpenSCAD's, then BOSL2's and Gridfinity Rebuilt's; the rest is this
    # repository's own.
    license = [ openscad.meta.license ] ++ map (library: library.meta.license) thirdParty;
    mainProgram = "print3d-render";
    platforms = lib.platforms.linux ++ lib.platforms.darwin;
  };
}
