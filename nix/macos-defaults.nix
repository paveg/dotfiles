{ config, lib, ... }:
let
  user = lib.escapeShellArg config.system.primaryUser;
  # The wrapper nix-darwin puts on its own user defaults (modules/system/
  # defaults-write.nix): `activate` runs as root, so an unwrapped write would
  # land in root's domain instead of the owner's.
  asUser = command: ''launchctl asuser "$(id -u -- ${user})" sudo --user=${user} -- ${command}'';
  # ⌃Space and ⌃⌥Space switch the input source, ⌘Space and ⌘⌥Space open
  # Spotlight; disabling all four leaves ⌘Space for Raycast's main window and
  # ⌃Space for its clipboard history, which is set in Raycast's own UI.
  freedHotkeys = [ 60 61 64 65 ];
  # -dict-add replaces the one entry it names. `defaults write <domain> <key>
  # <dict>`, which system.defaults.CustomUserPreferences would generate, sets
  # the whole AppleSymbolicHotKeys value instead and drops every hotkey this
  # list does not name.
  disableHotkey =
    id:
    asUser "defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add ${toString id} '<dict><key>enabled</key><false/></dict>'";
  activateSettings = "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings";
in
{
  # The switch owns these, on both Macs: a change made in System Settings is
  # overwritten at the next one.
  system.defaults = {
    NSGlobalDomain = {
      KeyRepeat = 2;
      InitialKeyRepeat = 15;
      # Full keyboard access: tab reaches every control. 2 is the Sonoma value.
      AppleKeyboardUIMode = 2;
      # The top row keeps its media functions; F1-F12 need fn.
      "com.apple.keyboard.fnState" = false;
      "com.apple.trackpad.scaling" = 3.0;
      AppleShowAllExtensions = true;
    };
    # fn alone does nothing: Karabiner maps the command keys to eisuu and kana.
    hitoolbox.AppleFnUsageType = "Do Nothing";
    dock = {
      autohide = true;
      tilesize = 64;
    };
    finder.ShowPathbar = true;
    # Raycast's main window on ⌘Space (49 is the space key code). Raycast reads
    # it at launch, so a running Raycast picks it up after a restart.
    CustomUserPreferences."com.raycast.macos".raycastGlobalHotkey = "Command-49";
  };

  # After nix-darwin's own `userDefaults`, so the flush below sees every write.
  system.activationScripts.postActivation.text = ''
    echo "freeing the global hotkeys Raycast takes..." >&2
    ${lib.concatMapStringsSep "\n" disableHotkey freedHotkeys}
    # Flushes the hotkey cache so the four take effect without a logout. Not
    # load-bearing for the settings themselves, so a failure does not stop the
    # switch, as nix-darwin's own `killall Dock` does not.
    ${asUser "${activateSettings} -u"} || true
  '';
}
