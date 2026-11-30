# dotfiles

[![CI](https://github.com/paveg/dotfiles/actions/workflows/ci.yml/badge.svg)](https://github.com/paveg/dotfiles/actions/workflows/ci.yml)

Nix-based dotfiles for macOS and WSL2, built for working alongside coding agents.

![From one command to a configured host](docs/diagrams/architecture.png)

- **One command per machine.** A fresh Mac or WSL2 install becomes a configured host. Running it again resumes where it stopped.
- **Agents see what you see.** PATH holds real executables only, so a GUI app, a script, and a coding agent all find the same tools.
- **Secrets stay in vaults.** 1Password for personal use, Keeper for work. Nothing secret or company-specific is committed.
- **Checked, not asserted.** CI runs gitleaks, tests for the shell, hooks, and bootstrap, and TLA+ models of the bootstrap. Mutants prove each check can fail.

> [!NOTE]
> Work in progress. The `wsl` bootstrap runs for real in CI after every merge. The Mac bootstrap has not yet run on a real machine.

## Quick start

```bash
curl -fsSL https://raw.githubusercontent.com/paveg/dotfiles/main/scripts/bootstrap.sh | bash -s -- <host>
```

`<host>` is one of the hosts below and is never guessed. The script installs Nix, clones this repository, and switches. It pauses for the steps only a person can do, such as signing in to 1Password.

After that, from the checkout:

```bash
just switch   # apply the configuration to this host
just update   # move every flake input to its newest version
just check    # run the checks that need no Nix build
```

To wipe and reinstall `personal-mac`, follow the [clean install runbook](docs/clean-install.md).

## Hosts

| Host | What it is |
|---|---|
| `personal-mac` | The personal Mac. Also the host agents run on while nobody is at the desk, reached over Tailscale. |
| `work-mac` | The work Mac, behind a TLS-intercepting proxy. Company settings come from Keeper and never enter this repository. |
| `wsl` | WSL2 on a Windows PC. home-manager only, Windows apps installed with winget. |

## What's inside

| Area | Choice |
|---|---|
| System | Determinate Nix, nix-darwin on macOS, home-manager on WSL2 |
| Tools | nixpkgs first. Homebrew casks for macOS apps |
| Shell | zsh under `~/.config`, history in atuin |
| Languages | Nix installs mise, uv, rustup, and elan. They install the runtimes |
| Secrets and signing | 1Password (personal), Keeper (work) |
| GitHub | Short-lived tokens from ghtkn. `gh` is never logged in |
| Coding agents | Claude Code from nixpkgs, with per-profile settings, sandbox, deny rules, and guard hooks |
| Checks | lefthook before each commit, one CI workflow on each pull request |

The reasons behind most choices are in the decision records in [`docs/adr/`](docs/adr/).

## Repository layout

```text
flake.nix   the flake: one output per host
hosts/      per-host settings and packages
nix/        nix-darwin and home-manager modules
home/       files linked into $HOME (zsh, git, Ghostty, Claude Code, ...)
profiles/   the shape of the work profile, with placeholder values
plugins/    Claude Code plugins, listed in .claude-plugin/
scripts/    bootstrap and maintenance scripts
spec/       TLA+ models, checked in CI
tests/      tests that run without a Nix switch
docs/       design, decision records, runbooks
.github/    the CI workflows
```

## Documentation

- [Design](docs/design.md): goals, architecture, bootstrap, and CI in full.
- [Decision records](docs/adr/): why each tool was chosen over the alternatives.
- [Clean install](docs/clean-install.md): wipe a Mac and set it up again.
- [Verification](docs/verification.md): the evidence behind each factual claim in the design.
