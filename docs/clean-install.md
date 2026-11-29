# Clean install of personal-mac

This runbook takes `personal-mac` from a wiped Mac to a switched host, with nothing carried over except what the steps below put back. `work-mac` is not wiped (it migrates in place), and `wsl` has its own rollout. The commands and step numbers come from [`scripts/bootstrap.sh`](../scripts/bootstrap.sh) and [design: Bootstrap](design.md#bootstrap); where this page and the script disagree, the script is right and this page is stale.

Nobody has run this end to end yet. Steps marked **Unverified** are what the design expects, not what was seen.

## Is it ready?

Check this table before the wipe. Each row is something the current `main` does not do yet, and what it costs you on the new Mac if you wipe anyway.

| Gap | Where it is tracked | If you wipe now |
|---|---|---|
| The switch installs no GUI apps: `nix/darwin.nix` has no Homebrew or cask configuration (`grep -rn homebrew flake.nix nix hosts` finds nothing). | PAV-44 | Install 1Password, and every other app you use, by hand ([Install 1Password](#install-1password)). |
| No Tailscale and no `power.sleep` setting in `nix/darwin.nix`, and no `scripts/unattended-setup.sh`. | PAV-48 | The Mac is not reachable from Orca Mobile away from home until those land. |
| No `justfile`. | — | Later switches use `darwin-rebuild` directly ([After the bootstrap](#after-the-bootstrap)). |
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

   This archive holds only those two trees. The report lists the rest to copy by hand.

3. Store the hand-made files of `home/.config/dots/op-documents.personal.tsv` as 1Password documents, with 1Password signed in:

   ```bash
   scripts/op-documents-store.sh
   ```

   Every line must print `stored:` or `skip:`; the script exits non-zero on `missing:`, `refused:`, or a failed `op` call.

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

## Install 1Password

Until PAV-44 lands, the switch does not install the 1Password app. Download it from 1Password's site and sign in. Bootstrap step 6 waits until the 1Password SSH agent socket exists, so this has to happen by then at the latest.

The 1Password CLI (`op`) is not installed by hand: the first switch puts it at `/usr/local/bin/op` (`programs._1password` in `nix/darwin.nix`).

## Run the bootstrap

In Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/paveg/dotfiles/main/scripts/bootstrap.sh | bash -s -- personal-mac
```

The script stops with exit status 75 when it needs you. Do what its last line says, then run the same command again; every step is safe to rerun. Exit status 2 means the host name does not fit the machine and nothing changed. After step 4 you can also run it from the checkout: `~/repos/github.com/paveg/dotfiles/scripts/bootstrap.sh personal-mac`.

| Step | What the script does | What you do |
|---|---|---|
| 1 | Checks that `personal-mac` fits this Mac | — |
| 2 | Installs Determinate Nix with its installer | Enter your password when the installer asks |
| 3 | Records the host in `~/.config/dotfiles/host` | — |
| 4 | Clones this repository over HTTPS into `~/repos/github.com/paveg/dotfiles` | — |
| 5 | First switch: `sudo nix run nix-darwin -- switch --flake .#personal-mac` | Enter your password for `sudo` |
| 6 | Waits for the 1Password SSH agent socket | Sign in to the 1Password app; in its settings turn on the SSH agent and "Integrate with 1Password CLI" |
| 7 | Nothing (work-mac only) | — |
| 8 | Second switch, which renders `~/.config/ghtkn/ghtkn.yaml` and puts back the 1Password documents; then `mise install` | Approve 1Password's prompt for `op` |
| 9 | Waits until `ghtkn exec -- true` succeeds | `ghtkn agent unlock --enable-refresh` (sets the passphrase on the first run), then `ghtkn auth` once per app, which opens the device flow in the browser |
| 10 | `lefthook install`, then prints a checklist | Do the checklist: approve Karabiner-Elements in System Settings, add Raycast's script directory, import the `.rayconfig` from 1Password |

Things that may go wrong (**Unverified**):

- Step 5: nix-darwin manages `/etc/zshrc` (`programs.zsh` in `nix/darwin.nix`), and Determinate's installer has already edited it. If the switch stops with "Unexpected files in /etc", read the files it names, rename each by adding `.before-nix-darwin` as the message says, and rerun.
- Step 8: whether `op whoami` answers inside the switch without a prompt is not known. If the switch warns that `op` is not signed in and skips the render, run any `op` command in the same terminal to authorize it, then rerun the bootstrap.
- Step 10's checklist names apps that the switch does not install yet (PAV-44). Install them by hand first.

## After the bootstrap

1. Check the result:

   ```bash
   command -v op                      # /usr/local/bin/op
   ls -l ~/.config/ghtkn/ghtkn.yaml   # -rw------- regular file
   gh api user --jq .login            # your GitHub login, through ghtkn
   ssh -T git@github.com              # 1Password asks to approve the key
   ```

   Each file listed in `home/.config/dots/op-documents.personal.tsv` should exist under `$HOME`.

2. Restore the backup archive from where you copied it: `tar -xzf backup.tgz -C /`. `--backup-paths` prints absolute paths, and macOS's bsdtar stores them without the leading `/` (measured with bsdtar 3.5.3: `tar: Removing leading '/' from member names`), so `-C /` puts each file back at its old path. The account name must be the same as before for that path to be your home.

3. Sign back in to what the inventory lists as re-login: Claude Code (`claude`), Codex, cloud and cluster CLIs.

4. Later switches, from the checkout:

   ```bash
   sudo darwin-rebuild switch --flake .#personal-mac
   ```

   After a reboot or a switch that restarts the ghtkn agent, run `ghtkn agent unlock --enable-refresh` again; the agent starts locked.

5. Unattended host (Tailscale, Orca service): not yet possible from this repository (PAV-48). The manual steps are in [design: Unattended host](design.md#unattended-host-orca-mobile).

6. Remove the old Mac's entry from the Tailscale admin console, if it had one; the new install gets a new node.
