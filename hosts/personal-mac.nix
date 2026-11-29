{
  system = "aarch64-darwin";
  user = "ryota";
  profile = "personal";
  packages = pkgs: [ ];
  # The unattended host, reached over Tailscale (ADR 0010).
  tailscale = true;
}
