# The claude wrapper (nix/claude.sh) under claude-code's name and licence, in
# place of the real package, where the two would collide.
{ pkgs }:
let
  wrapper = pkgs.writeShellApplication {
    name = "claude";
    text = ''
      claude=${pkgs.lib.getExe pkgs.claude-code}
    ''
    + builtins.readFile ./claude.sh;
  };
in
pkgs.runCommand "claude-code-${pkgs.claude-code.version}"
  {
    meta = {
      inherit (pkgs.claude-code.meta) license;
      mainProgram = "claude";
    };
  }
  ''
    mkdir -p $out/bin
    ln -s ${pkgs.lib.getExe wrapper} $out/bin/claude
  ''
