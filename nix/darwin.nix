{ pkgs, host, ... }:
let
  agents = import ./agents.nix { inherit pkgs; };
  # Claude Code skips a managed file it cannot read, so this is world-readable;
  # root owns it, so the agent cannot change it without sudo.
  managedSettings = "/Library/Application Support/ClaudeCode/managed-settings.d/50-dotfiles.json";
in
{
  imports = [ ./macos-defaults.nix ];

  nixpkgs.hostPlatform = host.system;

  # Determinate Nix manages Nix itself; nix-darwin aborts activation otherwise.
  nix.enable = false;

  system.primaryUser = host.user;
  # For GUI apps, which launchd starts without a shell.
  launchd.user.envVariables = {
    ORCA_TELEMETRY_DISABLED = "1";
    HOMEBREW_NO_ANALYTICS = "1";
  };
  # The ghtkn agent that holds every gh and git token (ADR 0004), the same
  # build as the ghtkn on PATH. It starts locked, so each start needs
  # `ghtkn agent unlock --enable-refresh`. Restarted only after a failure:
  # `ghtkn agent stop` exits 0.
  launchd.user.agents.ghtkn-agent.serviceConfig = {
    ProgramArguments = [
      (pkgs.lib.getExe pkgs.ghtkn)
      "agent"
      "start"
    ];
    RunAtLoad = true;
    KeepAlive.SuccessfulExit = false;
  };
  users.users.${host.user}.home = "/Users/${host.user}";
  system.stateVersion = 6;

  # extraActivation runs as root under `set -e`, before postActivation, where
  # home-manager writes settings.json: the drop-in is written first, and a
  # failure stops the switch before settings.json (spec/settings_writers.tla).
  system.activationScripts.extraActivation.text = ''
    echo "writing the Claude Code managed-settings drop-in" >&2
    ${pkgs.lib.getExe agents.claude-settings} managed ${host.profile} /Users/${host.user} ${pkgs.lib.escapeShellArg managedSettings}
  '';

  # The open-source tailscaled as a launchd daemon, on the unattended host alone
  # (ADR 0010): only it, not the GUI app, can be a Tailscale SSH server. The
  # node joins the tailnet through scripts/unattended-setup.sh (`tailscale up --ssh`).
  services.tailscale.enable = host.tailscale or false;
  # The same host stays awake, or the phone cannot reach it (ADR 0010).
  # nix-darwin runs `systemsetup -setComputerSleep` on each switch; null leaves
  # other hosts' sleep setting alone.
  power.sleep.computer = if host.tailscale or false then "never" else null;

  # sudo, which every switch runs, asks for Touch ID before the password, on a
  # host that has a Touch ID sensor to reach (hosts/<host>.nix); work-mac has
  # none in reach, so it keeps the password alone. reattach gives Touch ID to
  # sudo inside tmux too.
  security.pam.services.sudo_local = {
    touchIdAuth = host.touchId or false;
    reattach = host.touchId or false;
  };

  # Installs op at /usr/local/bin/op, the path nix/vaults.nix gives the render and restore steps.
  programs._1password.enable = true;

  # The font home/.config/ghostty/config names.
  fonts.packages = [ pkgs.udev-gothic-nf ];

  # The macOS GUI apps (ADR 0014). Homebrew itself comes from nix-homebrew in
  # flake.nix.
  homebrew.enable = true;
  # Homebrew 6.0.0 refuses casks from an untrusted non-official tap.
  homebrew.taps = [
    {
      name = "stablyai/orca";
      trusted = true;
    }
  ];
  # The apps both Macs share, then the host's own (hosts/<host>.nix).
  homebrew.casks = [
    "1password"
    "figma"
    "ghostty"
    "google-chrome"
    "google-japanese-ime"
    "karabiner-elements"
    "obsidian"
    "raycast"
    "stablyai/orca/orca"
  ]
  ++ host.casks;
  homebrew.brews = host.brews or [ ];
  homebrew.masApps = host.masApps or { };

  # $ZDOTDIR/.zshrc runs the one compinit, after it has put each profile's
  # completions on fpath, and sets its own prompt.
  programs.zsh = {
    enableCompletion = false;
    enableBashCompletion = false;
    promptInit = "";
  };

  # The per-user profile links only environment.pathsToLink, and .zshrc sources
  # the plugins and the prompt theme from these directories in it.
  environment.pathsToLink = [
    "/share/zsh-autosuggestions"
    "/share/zsh-syntax-highlighting"
    "/share/zsh-powerlevel10k"
  ];

  home-manager = {
    useGlobalPkgs = true;
    # An app or an earlier setup can own a target the switch is about to link:
    # the Karabiner-Elements cask that the `brew bundle` above installs starts
    # Karabiner, which creates a real ~/.config/karabiner before home-manager
    # runs. Renaming it keeps the first switch on a wiped Mac going.
    backupFileExtension = "before-dotfiles";
    # Packages land in /etc/profiles/per-user/<user>/bin, which $ZDOTDIR/.zshenv
    # puts on PATH.
    useUserPackages = true;
    extraSpecialArgs = { inherit host managedSettings; };
    users.${host.user} = ./home.nix;
  };
}
