{
  system = "aarch64-darwin";
  user = "ikezawa-ryota";
  profile = "work";
  packages = pkgs: [
    pkgs.peco
    pkgs.eksctl
    pkgs.aws-sso-util
    # Docker without Docker Desktop: the CLI, and colima for the engine's Linux VM.
    pkgs.colima
    pkgs.docker-client
    # Throwaway local Kubernetes clusters in Docker.
    pkgs.kind
  ];
  # Homebrew casks for this Mac alone, on top of those in nix/darwin.nix.
  casks = [ "slack" ];
  brews = [
    "openssl@3"
    "saml2aws"
  ];
}
