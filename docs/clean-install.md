# Clean install of personal-mac

This runbook takes `personal-mac` from a wiped Mac to a switched host, with nothing carried over except what the steps below put back. `work-mac` is not wiped (it migrates in place), and a clean `wsl` has [its own section](#wsl) at the end. The commands and step numbers come from [`scripts/bootstrap.sh`](../scripts/bootstrap.sh) and [design: Bootstrap](design.md#bootstrap); where this page and the script disagree, the script is right and this page is stale.

Nobody has run this end to end yet. Steps marked **Unverified** are what the design expects, not what was seen.

## Is it ready?

Check this table before the wipe. Each row is something the current `main` does not do yet, and what it costs you on the new Mac if you wipe anyway.

| Gap | Where it is tracked | If you wipe now |
|---|---|---|
| The switch installs only the apps listed as Homebrew casks: nine both Macs share in `homebrew.casks` in `nix/darwin.nix` (1Password, Figma, Ghostty, Google Chrome, Google Japanese Input, Karabiner-Elements, Obsidian, Raycast, and Orca), and each host's own in `casks` in `hosts/<host>.nix` (Claude, Discord, Google Drive, HHKB Keymap Tool, Logi Options+, Spotify, and Todoist on `personal-mac`; Slack on `work-mac`), and Xcode from the Mac App Store on `personal-mac` (`masApps` in `hosts/personal-mac.nix`). | PAV-80 | Install the other apps you use by hand after the bootstrap. |
| Credential locations not yet classified (agent-only, 1Password document, or re-login). | PAV-67 | Anything left unclassified is lost with the disk. |
| The personal ghtkn GitHub App and its 1Password item `op://Dotfiles/ghtkn/client_id` (Rollout step 1). | — | Bootstrap step 8 renders no `ghtkn.yaml` and step 9 cannot finish, so `gh` has no token. |

## Before the wipe

Do these on the old Mac, from the checkout at `~/repos/github.com/paveg/dotfiles`.

1. Write the inventory outside the checkout, since it names private paths:

   ```bash
   scripts/pre-wipe-inventory.sh >"$TMPDIR/inventory.md"
   ```

   Read it and settle every item it marks: push or discard each dirty or unpushed repository, note each app to reinstall, and decide where each credential location goes (PAV-67). Copy the report off the Mac (it is in `$TMPDIR`, which the wipe deletes).

2. Back up Claude Code memory and the agent notes, and copy the archive off the Mac:

   ```bash
   scripts/pre-wipe-inventory.sh --backup-paths | tar --null -czf "$TMPDIR/backup.tgz" -T -
   ```

   This archive holds only those two trees. The report lists the rest to copy by hand. The Karabiner-Elements configuration (`home/.config/karabiner/`) and the macOS settings (`nix/macos-defaults.nix`) are in this repository, so the switch puts them back. Copy these off the Mac too, since nothing else keeps them:

   - Chrome: check that sync is on for bookmarks (`chrome://settings/syncSetup`), and export the bookmarks to an HTML file as a spare copy (Bookmark manager > ⋮ > Export bookmarks).
   - The login items (System Settings > General > Login Items & Extensions), to know which apps to reinstall and let start at login.
   - Raycast: Export Settings & Data to an encrypted `.rayconfig`, and store it in 1Password with its passphrase (design.md, Packages); step 10's checklist imports it.

   Off the Mac means, for example, a folder in Google Drive. Drive is not a full backup like Time Machine: it keeps only what you put there. Put no credential files there (`~/.ssh`, `~/.kube`, cloud CLI logins); PAV-67 sends each to 1Password or to a fresh login. Before the wipe, open each file in Drive's web page: the desktop app keeps uploading in the background, and a file it has not uploaded yet is lost with the disk.

3. Store the hand-made files of `home/.config/dots/op-documents.personal.tsv` as 1Password documents, with 1Password signed in:

   ```bash
   scripts/op-documents-store.sh
   ```

   Every line must print `stored:` or `skip:`; the script exits non-zero on `missing:`, `refused:`, or `failed:`. `skip:` means only that a document with that title is already in the vault: the script neither compares nor updates it (`scripts/op-documents-store.sh` checks the title before it reads the file). If you changed a file since it was stored, delete that document in 1Password and run the script again, or the new Mac gets the old copy.

4. Check that the ghtkn item exists. This prints item titles only:

   ```bash
   op item list --vault Dotfiles --format json | jq -r '.[].title'
   ```

   The list must contain `ghtkn` (the template reads `op://Dotfiles/ghtkn/client_id`).

5. Make sure you can sign in to 1Password on a new device without this Mac: the account password and the Secret Key (Emergency Kit), or another signed-in device.

6. Push this repository. The bootstrap clones `main` from GitHub, so anything not on `main` is not on the new Mac.

## Erase

System Settings > General > Transfer or Reset > Erase All Content and Settings. Enter the administrator password in Erase Assistant, review the list, and click Continue.

Per Apple's Mac User Guide ("Erase your Mac") and support article 102664:

- It needs macOS Monterey 12 or later on a Mac with Apple silicon or the T2 chip.
- It erases all volumes and all user accounts.
- It signs you out of Apple services such as iCloud, and turns off Find My and Activation Lock.
- During the erase, ignore any prompt to sign back in to your Apple Account.

Sources: <https://support.apple.com/guide/mac-help/erase-your-mac-mchl7676b710/mac>, <https://support.apple.com/en-us/102664> (read by a fetch agent on 2026-11-29).

## Setup Assistant

- Create the account with the account name `ryota`. `hosts/personal-mac.nix` sets `user = "ryota"`, and `nix/darwin.nix` sets that user's home to `/Users/ryota`; another name does not match the configuration.
- Turn FileVault on (the old Mac had it on, and the unattended-host design assumes it; see [design: Unattended host](design.md#unattended-host-orca-mobile)).
- Install pending macOS updates before the bootstrap.

## 1Password

Nothing to install by hand. The first switch (bootstrap step 5) installs the app from the `1password` cask through nix-homebrew, and the CLI at `/usr/local/bin/op` (`programs._1password` in `nix/darwin.nix`); you sign in at step 6. No switch has installed a cask yet (**Unverified**): if step 5 ends without `/Applications/1Password.app`, download the app from 1Password's site, then go on.

## Run the bootstrap

In Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/paveg/dotfiles/main/scripts/bootstrap.sh | bash -s -- personal-mac
```

At a step that needs you (6 and 9), the script prints what to do followed by `then press Enter`, and asks again after each Enter until its check passes. It exits with status 75 instead only when it has no terminal, or at step 2 when the installed Nix does not fit; then do what its last line says and run the same command again. Every step is safe to rerun, and Ctrl-C at a prompt stops the run without harm. Exit status 2 means the host name does not fit the machine and nothing changed.

Commands you type yourself after step 5 (step 9's `ghtkn`, and everything in [After the bootstrap](#after-the-bootstrap)) need a new Terminal window: the first switch puts the Nix tools on the PATH of new login shells, and of the script itself, but not of windows that were already open. After step 4 you can also run it from the checkout: `~/repos/github.com/paveg/dotfiles/scripts/bootstrap.sh personal-mac`.

| Step | What the script does | What you do |
|---|---|---|
| 1 | Checks that `personal-mac` fits this Mac | — |
| 2 | Installs Determinate Nix with its installer | Enter your password when the installer asks |
| 3 | Records the host in `~/.config/dotfiles/host` | — |
| 4 | Clones this repository over HTTPS into `~/repos/github.com/paveg/dotfiles` | — |
| 5 | First switch: `sudo nix run --inputs-from . nix-darwin -- switch --flake .#personal-mac` (the locked nix-darwin from `flake.lock`, with no GitHub API lookup), which also sets up Homebrew and installs the casks and Xcode | Before it, sign in to the App Store app; then enter your password for `sudo` |
| 6 | Waits for the 1Password SSH agent socket | Sign in to the 1Password app; in its settings turn on the SSH agent and "Integrate with 1Password CLI" |
| 7 | Nothing (work-mac only) | — |
| 8 | Second switch, which renders `~/.config/ghtkn/ghtkn.yaml` and puts back the 1Password documents; then `mise install` | Approve 1Password's prompt for `op` |
| 9 | Waits until `ghtkn exec -- true` succeeds | `ghtkn agent unlock --enable-refresh` (sets the passphrase on the first run), then `ghtkn auth` once per app, which opens the device flow in the browser |
| 10 | `lefthook install`, which installs the pre-commit hook of `lefthook.yml`: gitleaks over the staged changes and `git diff --cached --check`. Then prints a checklist | Do the checklist: approve Karabiner-Elements in System Settings, add Raycast's script directory, import the `.rayconfig` from 1Password |

Things that may go wrong (**Unverified**):

- Step 5: the switch runs `brew bundle` under `set -e`, before home-manager, so one cask that fails to install (a cut download, a pkg installer's password prompt answered wrong) stops the whole switch, and the bootstrap with it. Five casks run a macOS installer that asks for your password: `google-japanese-ime` and `karabiner-elements` on both Macs, and `google-drive`, `hhkb`, and `logi-options+` on `personal-mac` alone. Xcode stops it the same way when the App Store app is not signed in, because `mas` cannot sign in: sign in there and rerun. Run the bootstrap again first: `brew bundle` installs only what is still missing. If the same cask keeps failing, delete its line in the checkout: a cask both Macs share is in `homebrew.casks` in `nix/darwin.nix`, and a host's own cask is in `casks` in `hosts/personal-mac.nix`. Run `~/repos/github.com/paveg/dotfiles/scripts/bootstrap.sh personal-mac` again (step 4 never moves an existing checkout, so the edit stays), install that app by hand, and afterwards undo the edit with `git -C ~/repos/github.com/paveg/dotfiles restore nix/darwin.nix hosts/`.
- Step 5, and any later switch that adds a cask: an app you already installed by hand does not stop the switch. `brew bundle` installs a cask with `--adopt`, so Homebrew takes the app over where it is, and the app's data in `~/Library` is untouched. Only a plain `brew install --cask` without `--adopt` stops with `It seems there is already an App at …`.
- Step 5: nix-darwin manages `/etc/bashrc`, `/etc/zprofile`, `/etc/zshenv`, and `/etc/zshrc` (the built configuration's `environment.etc`), and Determinate's installer has already edited some of them (`/etc/bashrc` on the old Mac). If the switch stops with "Unexpected files in /etc", read the files it names, rename each by adding `.before-nix-darwin` as the message says, and rerun.
- Step 8: whether `op whoami` answers inside the switch without a prompt is not known. If the switch warns that `op` is not signed in and skips the render, step 9 cannot pass, because `ghtkn auth` needs `ghtkn.yaml`. Press Ctrl-C at step 9's prompt, run any `op` command in that terminal to authorize it (for example `op whoami`), then run the bootstrap again.
- Step 10's checklist names Karabiner-Elements and Raycast, which the first switch installs. Install by hand the apps from the login items you wrote down (superwhisper is the one voice-input app; VoiceOS is no longer used), and Paco from its site, which has no cask or App Store listing.

## After the bootstrap

1. Check the result:

   ```bash
   command -v op                      # /usr/local/bin/op
   ls -l ~/.config/ghtkn/ghtkn.yaml   # -rw------- regular file
   gh api user --jq .login            # your GitHub login, through ghtkn
   ssh -T git@github.com              # answer yes to github.com's host key, then approve the key in 1Password
   ```

   No known host keys are configured (`programs.ssh.knownHosts` is empty, and `ssh -G github.com` prints `stricthostkeychecking ask`), so the first connection asks you to confirm GitHub's fingerprint. Compare it with the ones GitHub publishes.

   Each file listed in `home/.config/dots/op-documents.personal.tsv` should exist under `$HOME`.

2. Restore the backup archive from where you copied it: `tar -xzf backup.tgz -C /`. `--backup-paths` prints absolute paths, and macOS's bsdtar stores them without the leading `/` (measured with bsdtar 3.5.3: `tar: Removing leading '/' from member names`), so `-C /` puts each file back at its old path. The account name must be the same as before for that path to be your home.

3. Check that the switch put the settings back: Caps Lock acts as Control and a lone left or right Command switches to 英数 or かな once Karabiner-Elements is approved, and ⌘Space opens Raycast. The shortcut changes may need a logout (**Unverified**). Where Karabiner created a `~/.config/karabiner` of its own during step 5, the switch renamed it to `~/.config/karabiner.before-dotfiles`, so that directory may exist; delete it once the remaps work.

4. Make Chrome the default browser (System Settings > Desktop & Dock > Default web browser; macOS asks you to confirm, so no switch can do it), and sign in to Chrome to sync its bookmarks and extensions.

5. Sign back in to what the inventory lists as re-login: Claude Code (`claude`), cloud and cluster CLIs. Then run `herdr integration install claude` once, which installs the script the generated `SessionStart` entry runs; until then that entry names a script that is not there.

6. Later switches, from any directory in a new terminal: `dsw` (Space or Enter expands it to `dots-switch`). For the host the bootstrap recorded it runs the command below, with any arguments passed on, such as `--show-trace`:

   ```bash
   sudo darwin-rebuild switch --flake ~/repos/github.com/paveg/dotfiles#personal-mac
   ```

   From the checkout, `just switch` runs the same switch, without passing arguments on: it reads the host that step 3 recorded in `~/.config/dotfiles/host`, so the host is never typed again ([design: Bootstrap](design.md#bootstrap)).

   After a reboot or a switch that restarts the ghtkn agent, run `ghtkn agent unlock --enable-refresh` again; the agent starts locked.

7. Unattended host. The switch already runs the open-source `tailscaled` and keeps the Mac awake (`power.sleep.computer`); the rest is [design: Unattended host](design.md#unattended-host-orca-mobile):

   ```bash
   scripts/unattended-setup.sh
   ```

   While Tailscale is not up yet, it asks for the `sudo` password and a sign-in in the browser. It installs the Orca service, and prints what is left: disabling key expiry for this device in Tailscale's admin console, Tailscale on the phone, and the `orca pair --mobile` command whose QR code Orca Mobile scans.

8. Remove the old Mac's entry from the Tailscale admin console, if it had one; the new install gets a new node.

## wsl

`scripts/bootstrap.sh wsl` sets up a clean WSL2 Ubuntu by itself: Determinate Nix, the home-manager switch, and zsh from apt as the login shell. CI runs that bootstrap for real on a Linux runner after every merge and nightly (`.github/workflows/bootstrap-real.yml`, [design: CI](design.md#ci)); it is not WSL2, so the Windows side is first checked on the real machine.

### Is it ready?

| Gap | If you set up now |
|---|---|
| No run on WSL2 itself: CI stubs `ssh-add.exe`, `op.exe`, and `ghtkn`, and has no Windows PATH or interop. | Step 6 and step 8's render use the real Windows tools for the first time here. |
| zsh is apt's, not the profile's, so its version follows Ubuntu's. | Nothing to do; `apt upgrade` updates it. |

### Before the bootstrap

1. Turn on systemd: put `[boot] systemd=true` in `/etc/wsl.conf`, then run `wsl --shutdown` from Windows. Step 2 waits for this.
2. Use the account name `ryota` (`hosts/wsl.nix` sets `user = "ryota"`, and the configuration's home is `/home/ryota`).
3. On Windows, install 1Password and turn on its SSH agent, and install the 1Password CLI, so `ssh-add.exe` and `op.exe` are on the Windows PATH that WSL passes on.

### Run the bootstrap

```bash
curl -fsSL https://raw.githubusercontent.com/paveg/dotfiles/main/scripts/bootstrap.sh | bash -s -- wsl
```

The steps are the ones in the table above, with these differences:

- Step 2 installs Determinate Nix and asks for your `sudo` password.
- Step 5 runs `nix run --inputs-from . home-manager -- switch --flake .#ryota@wsl`, then installs zsh with `sudo apt-get install` when `/usr/bin/zsh` is missing, adds it to `/etc/shells` (with `add-shell`) when that lacks it, and runs `sudo chsh -s /usr/bin/zsh ryota`. A rerun skips each part that is already done. zsh is your shell from the next WSL window on.
- Step 6 waits until `ssh-add.exe -l` lists a key from the 1Password agent.
- Step 8 renders `ghtkn.yaml` and puts back the 1Password documents with `op.exe`.
- Step 10 prints the Windows-side installs: `winget install --id Microsoft.WindowsTerminal -e`, `winget install --id StablyAI.Orca -e`, and `winget install raycast`, then the `.rayconfig` import.

The `ghtkn-agent` user service needs no `loginctl enable-linger`: WSL starts your systemd user manager with the first shell and keeps it until the instance shuts down ([design: Bootstrap](design.md#bootstrap)). If the switch printed `User systemd daemon not running. Skipping reload.`, the agent starts with the next WSL window. Step 9's `ghtkn agent unlock --enable-refresh` talks to that agent: `systemctl --user status ghtkn-agent` shows whether it runs.

To bootstrap from a branch or a pull request before it merges, set `DOTFILES_REF` to a branch, a tag, a full commit SHA (a short one fails), or `refs/pull/<n>/head`: `curl -fsSL https://raw.githubusercontent.com/paveg/dotfiles/main/scripts/bootstrap.sh | DOTFILES_REF=<ref> bash -s -- wsl`, and the same on a Mac with its host. Step 4 leaves the checkout detached at that ref, and the next run with `DOTFILES_REF` set moves it again, which orphans a commit made there: run `git switch main` in the checkout before committing.
