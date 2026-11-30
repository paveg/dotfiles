# The offline renderer behind the excalidraw-diagram skill (docs/design.md
# "Diagram renderer"). pnpm installs the locked packages into the build from a
# fixed-output fetch with no lifecycle scripts, esbuild bundles Excalidraw's
# exportToSvg with its fonts, and only the bundle, the page, the scripts and
# playwright-core reach the output. Excalidraw's code runs only inside Chrome,
# which render.mjs cuts off from every network.
{ pkgs }:
let
  inherit (pkgs) lib;
  skillDir = ../home/.claude/skills/personal/excalidraw-diagram;
  pnpm = pkgs.pnpm_10;

  renderer = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "excalidraw-renderer";
    # The @excalidraw/excalidraw release in pnpm-lock.yaml.
    version = "0.18.0";
    src = skillDir + "/renderer";

    pnpmDeps = pkgs.fetchPnpmDeps {
      inherit (finalAttrs) pname version src;
      inherit pnpm;
      fetcherVersion = 5;
      hash = "sha256-Dc9rL/EcYEopy2+Wylqz9mNgo8i8rT1IG29s3uW96Ec=";
    };

    nativeBuildInputs = [
      pkgs.nodejs
      pnpm
      pkgs.pnpmConfigHook
    ];

    buildPhase = ''
      runHook preBuild
      node build.mjs
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      dir=$out/lib/excalidraw-renderer
      mkdir -p "$dir/node_modules" "$dir/references"
      cp -r dist page.html render.mjs lib.mjs package.json "$dir/"
      cp -rL node_modules/playwright-core "$dir/node_modules/"
      cp ${skillDir + "/references/color-palette.md"} "$dir/references/color-palette.md"
      runHook postInstall
    '';
  });
in
pkgs.writeShellApplication {
  name = "excalidraw-render";
  inheritPath = false;
  text = ''exec ${lib.getExe pkgs.nodejs} ${renderer}/lib/excalidraw-renderer/render.mjs "$@"'';
  passthru = { inherit renderer; };
  meta = {
    description = "Render an Excalidraw file to PNG and SVG offline, in Chrome cut off from every network";
    # Excalidraw and React are MIT, playwright-core Apache-2.0; the bundled
    # fonts are under the SIL Open Font License.
    license = with lib.licenses; [
      mit
      asl20
      ofl
    ];
    platforms = lib.platforms.darwin;
  };
}
