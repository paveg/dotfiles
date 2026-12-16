# ADR 0018: Mac App Store apps through masApps

- Status: Accepted. Amends ADR 0014 and P8 in design.md.
- Date: 2026-12-16

## Context

ADR 0014 gives a macOS GUI app a Homebrew cask, then a nixpkgs package, then a manual install. Xcode has no cask, and nixpkgs' `darwin.xcode` only wraps an `.xip` the user downloads by hand. Apple ships it through the Mac App Store, where `personal-mac` already has it (`/Applications/Xcode.app` holds `Contents/_MASReceipt`, measured on 2026-12-16).

nix-darwin's `homebrew.masApps` writes a `mas "<name>", id: <id>` line into the Brewfile, and puts nixpkgs' `mas` on the PATH of `brew bundle` (`modules/homebrew.nix:181` and `:973`).

## Decision

The owner decided on 2026-12-16:

- A macOS GUI app with no cask comes from the Mac App Store through `homebrew.masApps`, before nixpkgs. Each host lists its own in `masApps` in `hosts/<host>.nix`.
- `personal-mac` gets Xcode (id 497799835). `work-mac` gets none.
- Paco (`jp.kiok.paco`) has neither a cask nor an App Store listing; it stays a manual install.

## Consequences

- `tests/licenses.sh` reads `homebrew.masApps`, so each App Store app needs an `outsideNix.<host>` entry in `nix/licenses.nix`. Xcode's is `unfree`, nixpkgs' `darwin.xcode` licence.
- `mas` cannot sign in. The App Store app has to be signed in before a switch that installs a missing App Store app, or `brew bundle` fails and stops the switch. An app already installed is skipped.
- A switch does not upgrade an App Store app (`--no-upgrade`), and removing it from `masApps` does not uninstall it. The App Store updates it.
