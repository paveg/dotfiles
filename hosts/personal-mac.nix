{
  system = "aarch64-darwin";
  user = "ryota";
  profile = "personal";
  # The homelab's Talos node: talosctl, and the yq that talos/pin-cilium-patch.sh needs.
  packages = pkgs: [
    pkgs.talosctl
    pkgs.yq
    # Generates Xcode projects from YAML, for the Xcode masApps installs.
    pkgs.xcodegen
    # Docker without Docker Desktop: the CLI, and colima for the engine's Linux VM.
    pkgs.colima
    pkgs.docker-client
    # Coding agents besides Claude Code: OpenAI's codex and Google's agy.
    pkgs.codex
    pkgs.antigravity-cli
    # Trims and captions app demo videos.
    pkgs.ffmpeg
  ];
  # Homebrew casks for this Mac alone, on top of those in nix/darwin.nix.
  casks = [
    # Slices and sends prints to the A1 mini over LAN.
    "bambu-studio"
    "claude"
    "discord"
    "google-drive"
    "hhkb"
    "logi-options+"
    "spotify"
    "todoist-app"
  ];
  # Mac App Store apps for this Mac alone, by name and App Store id.
  masApps = {
    Xcode = 497799835;
  };
  # The unattended host, reached over Tailscale (ADR 0010).
  tailscale = true;
  # Agents sign commits with this Secure Enclave key; people keep 1Password (ADR 0005).
  agentSigningKey = "SHA256:tdNGJHLKAVYjwhLQdj+y6QFlvj0xPz19hxp4LkIiu+k";
  # sudo asks for Touch ID first (nix/darwin.nix).
  touchId = true;
}
