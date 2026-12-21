{ config, lib, pkgs, host, ... }:
let
  # Links point into the checkout, not the store, so edits apply without a switch.
  checkout = "${config.home.homeDirectory}/repos/github.com/paveg/dotfiles";
  link = path: config.lib.file.mkOutOfStoreSymlink "${checkout}/home/${path}";
  platform = if pkgs.stdenv.hostPlatform.isDarwin then "darwin" else "wsl";
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
in
{
  imports = [
    ./packages.nix
    ./agents-home.nix
    ./vaults.nix
  ];

  _module.args.linkHome = link;

  home.username = host.user;
  home.homeDirectory = if pkgs.stdenv.hostPlatform.isDarwin then "/Users/${host.user}" else "/home/${host.user}";
  home.stateVersion = "26.11";

  home.file.".zshenv".source = link ".zshenv";
  # .zshrc is linked, not generated, so it sources the plugin the module links
  # under XDG_DATA_HOME itself. A link into the checkout, so `abx add` edits
  # the tracked file.
  programs.abx = {
    enable = true;
    enableZshIntegration = false;
    configFile = link ".config/abx/config.toml";
  };
  # A store copy, not a link into the checkout, so editing the repository never edits the live ~/.ssh/config.
  # On wsl, git hands ssh to Windows (wsl.gitconfig).
  home.file.".ssh/config" = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin { source = ./ssh_config; };
  # The whole directory: Karabiner-Elements stops detecting changes when karabiner.json itself is a symlink.
  home.file.".config/karabiner" = lib.mkIf isDarwin { source = link ".config/karabiner"; };
  # Ghostty is a cask on the Macs alone, so wsl gets no entry.
  home.file.".config/ghostty/config" = lib.mkIf isDarwin { source = link ".config/ghostty/config"; };
  # One link per file, so ~/.local/bin stays a real directory.
  home.file.".local/bin/herdr-url-open".source = link ".local/bin/herdr-url-open";
  # The password helper for ssh ucg, which only macOS's ssh config names.
  home.file.".local/bin/ucg-askpass" = lib.mkIf isDarwin { source = link ".local/bin/ucg-askpass"; };
  # The signer agent.gitconfig names, on a host with an agent signing key (ADR 0005).
  home.file.".local/bin/agent-ssh-sign" = lib.mkIf (host ? agentSigningKey) {
    source = lib.getExe (import ./agent-signing.nix { inherit pkgs; fingerprint = host.agentSigningKey; }).signer;
  };
  # One link per file, so ~/.config/zsh stays a real directory and .zshrc.local stays out of the checkout.
  xdg.configFile =
    lib.genAttrs [
      "zsh/.zshenv"
      "zsh/.zprofile"
      "zsh/.zshrc"
      "zsh/.p10k.zsh"
      "mise/config.toml"
      "atuin/config.toml"
      "herdr/config.toml"
      "git/config"
      "git/ignore"
      "git/personal.gitconfig"
    ] (path: {
      source = link ".config/${path}";
    })
    // {
      # The 1Password signer, and on wsl the ssh command, under the one name the git config includes.
      "git/platform.gitconfig".source = link ".config/git/${platform}.gitconfig";
    }
    // lib.optionalAttrs (host ? agentSigningKey) {
      "git/agent.gitconfig".source = link ".config/git/agent.gitconfig";
    };
}
