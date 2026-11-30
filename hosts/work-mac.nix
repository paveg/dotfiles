{
  system = "aarch64-darwin";
  user = "ikezawa-ryota";
  profile = "work";
  packages = pkgs: [
    pkgs.peco
    pkgs.eksctl
    pkgs.aws-sso-util
  ];
  # Homebrew casks for this Mac alone, on top of those in nix/darwin.nix.
  casks = [ "slack" ];
  # Homebrew formulae for this Mac alone.
  brews = [
    "openssl@3"
    "saml2aws"
  ];
}
