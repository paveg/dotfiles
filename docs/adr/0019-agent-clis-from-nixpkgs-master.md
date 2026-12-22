# ADR 0019: Claude Code and agy from nixpkgs master, moved by Renovate

- Status: Accepted. Amends [ADR 0011](0011-claude-code-from-nixpkgs.md) and [ADR 0017](0017-updates-arrive-by-themselves.md).
- Date: 2026-12-22

## Context

Under ADR 0011 and ADR 0017, Claude Code moved only with `flake.lock`: the `nixpkgs-unstable` channel, then a weekly lock maintenance pull request that a person merges. On 2026-12-22 the hosts ran 2.1.347 while nixpkgs master had 2.1.354, seven releases later (measured). agy (`antigravity-cli`, on `personal-mac`) was at 1.5.29 and master at 1.6.2.

nixpkgs master is not what holds these back. For the last five Claude Code releases, the version bump reached master 4 minutes to 40 hours after the GitHub release, about half a day in most cases (2.1.347 to 2.1.354, measured from the commit dates of `pkgs/by-name/cl/claude-code/manifest.zst.json` against the release dates). The channel's Hydra wait and the weekly, manual lock update add days.

Both packages are a `package.nix` that fetches the vendor's binary by a checksum from a JSON file beside it: Anthropic's `manifest.zst.json` for Claude Code, `sources.json` for agy. Neither is built by Hydra, as both are unfree.

Renovate's nix manager updates a flake input on its own only when `flake.nix` pins it by commit; any other input moves only with lock maintenance (`lib/modules/manager/nix/extract.ts`, read). A commit has no release date, so the release age of ADR 0017 would hold such an update back.

## Decision

- A second input, `nixpkgs-agents`, pins nixpkgs master by commit, with `flake = false`. An overlay on every host's pkgs replaces `claude-code` and `antigravity-cli` with `callPackage` on that input's `package.nix`, so the package definition and its checksums come from master and everything it builds with (ripgrep, procps, the wrapper tools) from `nixpkgs`.
- Renovate moves `nixpkgs-agents` to the head of master with no release age, and the pull request merges by itself once `ci-passed` passes. The delay is nixpkgs' own review of each version bump.
- Renovate runs every six hours instead of daily, since its interval is now this input's delay.
- codex stays on `nixpkgs`: it is built from source, and a master commit may not be in the binary cache yet.

## Consequences

- A Claude Code or agy release reaches a host about half a day to two days after it is published, against a week or more before; a switch is still needed to install it.
- The pinned commit moves on every run, whether or not either package changed, so up to four lock commits a day reach `main`, each with a full CI run. When neither package changed, the derivations are the same and nothing is rebuilt.
- Releases arrive as `latest` does, with no `stable` curation and no age. A bad release is noticed in use and rolled back by reverting the lock commit, or by pinning `nixpkgs-agents` to an older commit in `flake.nix`.
- Trust in these two packages is a nixpkgs committer merging the bump, plus the vendor's checksum, as before; what is gone is the channel's wait for Hydra, which builds neither.
- A master change to either `package.nix` that needs something `nixpkgs` lacks fails evaluation in CI, so that pull request does not merge until `nixpkgs` catches up.
- Renovate 44.262.1 from nixpkgs, run locally (`--platform=local --dry-run=full`), planned `renovate/nixpkgs-agents-digest` to master's head with no release age holding it (measured). On GitHub, the auto-merge and `nix flake update nixpkgs-agents` inside Renovate's image are **Unverified** until it opens one such pull request.

## Alternatives considered

- **Override the version and checksum with a script of our own**: newest, but Renovate would need a custom manager and a post-upgrade command that fetches and hashes the binaries, all to save the half day nixpkgs takes.
- **`numtide/llm-agents.nix`**: the same freshness, through a third party's package definitions instead of nixpkgs'.
- **Native installer on `latest`**: rejected in ADR 0011 for PATH, CA and sandbox gaps; it would now also bypass the agent signing wrapper and the `claude` exec prefix.
- **`stable` with a shorter release age**: `stable` was behind nixpkgs when ADR 0011 measured it, so it would be slower than today.
- **The whole of `nixpkgs` on master**: every package would move daily, uncached.
