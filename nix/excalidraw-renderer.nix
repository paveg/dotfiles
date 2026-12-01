# The offline renderer behind the excalidraw-diagram skill (docs/design.md
# "Diagram renderer"). pnpm installs the locked packages into the build from a
# fixed-output fetch with no lifecycle scripts, esbuild bundles Excalidraw's
# exportToSvg with its fonts, and only the bundle, the page, the scripts and
# playwright-core reach the output. Excalidraw's code runs only inside Chrome,
# which render.mjs cuts off from every network.
{ pkgs }:
let
  inherit (pkgs) lib;
  # The skill's palette is the default the wrapper hands the renderer.
  palette = ../home/.claude/skills/common/excalidraw-diagram/references/color-palette.md;
  pnpm = pkgs.pnpm_10;

  renderer = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "excalidraw-renderer";
    # The @excalidraw/excalidraw release in pnpm-lock.yaml.
    version = "0.18.1";
    src = ./excalidraw-renderer;

    pnpmDeps = pkgs.fetchPnpmDeps {
      inherit (finalAttrs) pname version src;
      inherit pnpm;
      fetcherVersion = 5;
      hash = "sha256-v3PRINokMo7LkBWeVQxdHCkzEkT8a8WpUSr/vBVGQPw=";
      # fetchPnpmDeps trusts only nixpkgs' cacert, so behind TLS interception
      # node fails with SELF_SIGNED_CERT_IN_CHAIN and the fetch stalls with no
      # error (both measured). Determinate Nixd exports the Keychain, interception CA
      # included, to this file; the output hash still pins the content.
      prePnpmInstall = ''
        if [ -r /etc/nix/macos-keychain.crt ]; then
          export NODE_EXTRA_CA_CERTS=/etc/nix/macos-keychain.crt
        fi
      '';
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
      mkdir -p "$dir/node_modules"
      cp -r dist page.html render.mjs lib.mjs package.json "$dir/"
      cp -rL node_modules/playwright-core "$dir/node_modules/"
      runHook postInstall
    '';
  });
in
pkgs.writeShellApplication {
  name = "excalidraw-render";
  inheritPath = false;
  text = ''
    export EXCALIDRAW_PALETTE=''${EXCALIDRAW_PALETTE-${palette}}
    exec ${lib.getExe pkgs.nodejs} ${renderer}/lib/excalidraw-renderer/render.mjs "$@"
  '';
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
