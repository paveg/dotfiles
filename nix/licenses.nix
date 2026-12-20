# The licences nixpkgs cannot give tests/licenses.sh: derivations that the
# modules generate without a meta.license, and what a host gets from outside
# Nix, keyed by the name its install takes.
{ lib }:
with lib.licenses;
let
  # MoonBit's official installer, on personal-mac and wsl (ADR 0012): the compiler's
  # licence, then that of moon and core.
  moonbit = [
    {
      shortName = "moonbit-psl-1";
      fullName = "MoonBit Public Source License, Version 1";
      url = "https://www.moonbitlang.com/licenses/moonbit-public-source-license-v1";
      free = false;
      redistributable = true;
    }
    asl20
  ];
  # The Homebrew casks both Macs install (ADR 0014). A cask carries no licence
  # field, so each is nixpkgs' meta.license for the same app, Orca's its tap's,
  # and a proprietary app's is unfree.
  casks = {
    "1password" = unfree;
    figma = unfree;
    ghostty = mit;
    google-chrome = unfree;
    google-japanese-ime = unfree;
    karabiner-elements = unlicense;
    obsidian = unfree;
    raycast = unfree;
    "stablyai/orca/orca" = mit;
  };
in
{
  generated = {
    # home-manager's own, under its MIT licence.
    "home-configuration-reference-manpage" = mit;
    "hm-session-vars.sh" = mit;
    "dummy-xdg-mime-dirs1" = mit;
    "dummy-xdg-mime-dirs2" = mit;
    # nix-darwin's own, under its MIT licence.
    "darwin-help" = mit;
    "darwin-manpages" = mit;
    "darwin-manual-html" = mit;
    "darwin-option" = mit;
    "darwin-rebuild" = mit;
    "darwin-uninstaller" = mit;
    "darwin-version" = mit;
    # nix-homebrew's own, under its MIT licence: the launcher script that execs
    # the brew of the running architecture's prefix.
    brew = mit;
  };

  outsideNix = {
    # The casks hosts/personal-mac.nix adds.
    personal-mac = casks // {
      inherit moonbit;
      bambu-studio = [
        agpl3Plus
        unfree
      ];
      claude = unfree;
      discord = unfree;
      google-drive = unfree;
      hhkb = unfree;
      "logi-options+" = unfree;
      spotify = unfree;
      todoist-app = unfree;
      # The Mac App Store app hosts/personal-mac.nix adds; nixpkgs' darwin.xcode is unfree.
      Xcode = unfree;
    };
    # Formula licences are nixpkgs' meta.license for the same package.
    work-mac = casks // {
      slack = unfree;
      "openssl@3" = asl20;
      saml2aws = mit;
    };
    # MoonBit inside WSL; the Windows side, by winget id, and the font, installed by hand.
    wsl = {
      inherit moonbit;
      "StablyAI.Orca" = mit;
      "Microsoft.WindowsTerminal" = mit;
      "AgileBits.1Password" = unfree;
      "AgileBits.1Password.CLI" = unfree;
      raycast = unfree;
      udev-gothic-nf = ofl;
    };
  };
}
