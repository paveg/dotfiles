{
  description = "Agent-first dotfiles for macOS and WSL2";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Its only input is the brew source, so it follows nothing.
    nix-homebrew.url = "github:zhaofengli/nix-homebrew";
    # A release tag, not a branch: tests/fetch-abx.sh reads it from flake.lock
    # to fetch the same release for the checks that run without Nix.
    abx = {
      url = "github:paveg/abx/v0.4.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The diagram command and its Claude Code skill (docs/design.md "Diagrams").
    renmen = {
      url = "github:paveg/renmen";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Claude Code's and agy's package definitions from nixpkgs master, pinned
    # by commit so that Renovate moves this input on its own (ADR 0019). The
    # overlay below reads only the two package files; everything they build
    # with comes from nixpkgs above.
    nixpkgs-agents = {
      url = "github:NixOS/nixpkgs/246440792dcbfd13a6421a16af1e74cf35c6b4e4";
      flake = false;
    };
  };

  outputs =
    { nixpkgs, nixpkgs-agents, nix-darwin, home-manager, nix-homebrew, abx, renmen, ... }:
    let
      # Unfree by name, never wholesale. It lives here rather than in
      # nix/packages.nix because the macOS modules bring unfree packages of
      # their own.
      nixpkgsConfig = {
        allowUnfreePredicate = pkg: builtins.elem (nixpkgs.lib.getName pkg) [ "claude-code" "1password-cli" "antigravity-cli" ];
      };
      agentClis = final: _: {
        claude-code = final.callPackage "${nixpkgs-agents}/pkgs/by-name/cl/claude-code/package.nix" { };
        antigravity-cli = final.callPackage "${nixpkgs-agents}/pkgs/by-name/an/antigravity-cli/package.nix" { };
      };
      # powerlevel10k's gitstatus builds a libgit2 fork that nixpkgs' clang 23
      # rejects on macOS. Delete once NixOS/nixpkgs#608442 is fixed.
      gitstatusClang23 = _: prev: {
        gitstatus = prev.gitstatus.override {
          callPackage =
            path: args:
            (prev.callPackage path args).overrideAttrs {
              env.NIX_CFLAGS_COMPILE = "-Wno-error=incompatible-pointer-types";
            };
        };
      };
      darwinHost =
        name:
        let
          host = import ./hosts/${name}.nix;
        in
        nix-darwin.lib.darwinSystem {
          specialArgs = { inherit host; };
          modules = [
            {
              nixpkgs.config = nixpkgsConfig;
              nixpkgs.overlays = [ agentClis gitstatusClang23 renmen.overlays.default ];
            }
            ./nix/darwin.nix
            home-manager.darwinModules.home-manager
            { home-manager.sharedModules = [ abx.homeModules.default ]; }
            # nix-darwin's homebrew module runs `brew bundle` but installs no
            # Homebrew, and its check aborts activation when none is there.
            nix-homebrew.darwinModules.nix-homebrew
            {
              nix-homebrew = {
                enable = true;
                user = host.user;
                # Without it, a Mac that already has /opt/homebrew stops the first switch.
                autoMigrate = true;
              };
            }
          ];
        };
      wsl = import ./hosts/wsl.nix;
    in
    {
      # The agent hook builds, the gh wrapper, the personal render and
      # restore steps, and the print3d skill's tools, exposed so that CI can
      # build and test them.
      packages = nixpkgs.lib.genAttrs [ "aarch64-darwin" "x86_64-linux" ] (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        import ./nix/agents.nix { inherit pkgs; }
        // import ./nix/ghtkn.nix { inherit pkgs; }
        // import ./nix/op-documents.nix { inherit pkgs; }
        // { print3d = import ./nix/print3d.nix { inherit pkgs; }; }
      );

      darwinConfigurations = nixpkgs.lib.genAttrs [ "personal-mac" "work-mac" ] darwinHost;

      homeConfigurations."${wsl.user}@wsl" = home-manager.lib.homeManagerConfiguration {
        # Not legacyPackages: a standalone home-manager takes its nixpkgs
        # configuration from the pkgs it is handed.
        pkgs = import nixpkgs {
          system = wsl.system;
          config = nixpkgsConfig;
          overlays = [ agentClis renmen.overlays.default ];
        };
        # No managed-settings drop-in: on WSL /etc/claude-code is user-writable,
        # so it would not keep the agent out (docs/design.md).
        extraSpecialArgs = {
          host = wsl;
          managedSettings = null;
        };
        modules = [
          ./nix/home.nix
          abx.homeModules.default
          # The Macs' home-manager.backupFileExtension for the standalone
          # switch: a real directory where a link goes, such as a ~/.claude/rules
          # that /setup-pstack wrote by hand, is renamed instead of stopping
          # the switch in home-manager's collision check.
          { home.backupFileExtension = "before-dotfiles"; }
        ];
      };
    };
}
