{
  system = "aarch64-darwin";
  user = "ryota";
  profile = "personal";
  packages = pkgs: [ ];
  # Homebrew casks for this Mac alone, on top of those in nix/darwin.nix.
  casks = [
    "claude"
    "discord"
    "google-drive"
    "hhkb"
    "logi-options+"
    "spotify"
    "todoist-app"
  ];
  # The unattended host, reached over Tailscale (ADR 0010).
  tailscale = true;
  # sudo asks for Touch ID first (nix/darwin.nix).
  touchId = true;
}
