# ADR 0004: GitHub authentication through ghtkn, split by profile

- Status: Accepted
- Date: 2026-11-25
- Amended: 2026-11-29, personal repositories moved from SSH to HTTPS with `ghtkn git-credential`, and the helper moved from the work profile to the global git config
- Amended: 2026-12-03, `gh` writes to repositories of other owners with a `public_repo` personal access token read from 1Password at run time

## Context

Agents call `gh` and git all day. A long-lived token stored by `gh auth login` or exported in the shell would be reachable by every agent process. The previous setup wrapped `gh` in a zsh function that ran `ghtkn exec`, which non-interactive shells never load, so agents silently bypassed it. Work and personal use different GitHub Apps.

## Decision

- Every host gets GitHub tokens from ghtkn; `gh auth login` is never used.
- `gh` is an executable wrapper (`nix/gh.sh`, built with `writeShellApplication`) that calls the real binary by store path. The real `gh` is not in `home.packages`.
  - With `GH_TOKEN` or `GITHUB_TOKEN` holding more than whitespace, it runs the real `gh` directly.
  - It does the same for a first argument that `gh` runs with no auth check and no API call, such as help, `--version` and shell completion (the list is in `nix/gh.sh`), so a locked agent leaves them working. Completions that call the API, such as `pr create --reviewer`, then get no token.
  - Otherwise it runs `ghtkn exec -e GH_TOKEN:<app> -- <real gh>`, reading `<app>` from `~/.config/ghtkn/gh-app`: its first line, or a later `<owner> <app>` line for the owner of the repository gh acts on, so one host can reach repositories that only another GitHub App is installed on. A `*` line names the app for any owner no line names, leaving the first line for commands with no owner.
  - In place of an app, a line may hold an `op://` reference. For a command that may write, the wrapper then runs `op run --no-masking -- <real gh>` with `GH_TOKEN` set to the reference. Reads (a listed read-only subcommand, a `gh api` GET with no field or input, or a GraphQL request whose arguments name no mutation and read no file or stdin), help (`-h` or `--help` that is no flag's value, or a command group with no subcommand), `auth`, and `extension` but for `exec` keep the first line's app: an app token reads any public repository, and `gh auth token` must never print the reference's token. The owner comes from `--repo`, `GH_REPO` or `origin` as before, so a write that names another owner's repository only in a positional argument or URL still gets the app of `origin`.
  - On exit code 111 it tells the user to run `ghtkn agent unlock --enable-refresh`.
- Profiles:
  - Work: `ghtkn.yaml` with none / read / git / write apps, kept in the work profile. The none app is listed first, but `static.env` sets `GHTKN_APP` to the read app for aqua, so a direct `ghtkn exec` that names no app gets the read app. `git-credential` picks its app from `git_owners` in `ghtkn.yaml` before `GHTKN_APP`, so the work `ghtkn.yaml` names the write app for the work owner, with `credential.useHttpPath true` in the global git config; otherwise pushes would get a read-only token. aqua reads its private registry through ghtkn.
  - Personal: a personal GitHub App, created before the first switch of the personal Mac. `ghtkn.yaml` is rendered by `op inject` from a committed template whose client IDs are `op://` references. The app must be installed on the personal account with Contents read and write; a user token from an app installed nowhere reads public repositories only, and a private one looks missing.
- Git transport to GitHub is HTTPS with `ghtkn git-credential` on every host and profile, set for `https://github.com` in the global `home/.config/git/config`, with an empty helper first so that no system helper (osxkeychain) answers before it. SSH through 1Password stays for hosts other than GitHub.
- The `GH_TOKEN` pass-through exists only for callers that already hold a short-lived token, such as CI.
- Both `ghtkn.yaml` files set `backend.type: agent`; ghtkn's default backend is the OS keyring.
- `ghtkn exec` never starts the device flow, so bootstrap runs `ghtkn auth` once per app, after `ghtkn agent unlock --enable-refresh` has set the passphrase (no token can be obtained from a locked agent). Exit code 111 means either that the agent is locked or that the app is not authenticated yet.
- The ghtkn agent runs from `launchd.user.agents` on macOS and a systemd user service on WSL2.
- `GITHUB_TOKEN`, `AQUA_GITHUB_TOKEN`, and `AQUA_KEYRING_ENABLED` are never set, because aqua then ignores ghtkn.
- Repositories of other owners (amended 2026-12-03): only a repository's owner can install a GitHub App on it, so an app token is refused (`Resource not accessible by integration`) when `gh` comments on, closes, or opens a pull request in someone else's repository, measured with `gh issue close` on a public repository of another owner. A fine-grained token cannot write there either. The personal `gh-app` therefore sends any other owner to a classic token with only the `public_repo` scope, kept in 1Password and resolved by `op run` for one command, so it is never written to disk or exported, and each write needs the 1Password authorization that `op run` asks for. Measured on `personal-mac`: `gh issue close -R` on that same repository, refused through ghtkn, closed it through this path.

## Consequences

- Agents in `zsh -c` get the same short-lived tokens as interactive shells.
- No org name appears in this repository: it lives in `gh-app` and `ghtkn.yaml` in the profile.
- Creating the personal GitHub App is the first rollout step; without it `gh` does not work on personal machines.
- Running the ghtkn agent on WSL2 is unverified.
- One long-lived token exists again, for writes to other owners' public repositories. It stays in 1Password, and an agent gets it only through a 1Password authorization; whether that authorization works without a TTY is unverified. On `wsl`, where only `op.exe` exists, the wrapper finds no `op` and stops.
- The read-only list in `nix/gh.sh` is a judgement about gh's commands: an unlisted read goes through `op` (one more prompt), and a write mistaken for a read is refused as before. `tests/ghtkn.sh` pins each listed form, and `tests/mutate-ghtkn.sh` checks that dropping one is caught.

## Alternatives considered

- **zsh function wrapper (status quo)**: invisible to non-interactive shells. Rejected.
- **`gh auth login`**: stores a long-lived token. Rejected.
- **`gh auth login` for other owners only** (2026-12-03): the token would sit in the keyring, usable by any agent with no prompt. Rejected for the 1Password reference.
- **A reference used only when asked** (an environment variable per command): simpler, but every write to another owner first fails and is run again. Rejected.
