# ADR 0017: Updates arrive by themselves, and patches merge by themselves

- Status: Accepted
- Date: 2026-12-13

## Context

Four kinds of pin go stale here, and only one had anything that moved it:

- GitHub Actions pins: Dependabot opened a pull request weekly, after a seven-day cooldown.
- The mise defaults in `home/.config/mise/config.toml`: nothing bumped them (ADR 0012).
- `flake.lock`, which also sets the Claude Code version (ADR 0011): a weekly `DeterminateSystems/update-flake-lock` workflow was planned and never written.
- Claude Code plugins from a marketplace: a third-party marketplace does not update by default, and nixpkgs' `claude` sets `DISABLE_AUTOUPDATER=1`, which also turns off the plugin update (code.claude.com/docs/en/plugins, "When auto-update runs"). pstack and the UniFi plugin stayed at the commit first installed.

The owner asked for updates to arrive by themselves, patch releases above all.

## Decision

- Self-hosted Renovate replaces Dependabot and the planned `update-flake-lock` workflow. `.github/workflows/renovate.yml` runs it daily, as a GitHub App made for this job alone and installed only on this repository. The config is `.github/renovate.json5`, with no preset.
- It updates the GitHub Actions pins, the mise defaults, `flake.lock`, and the Renovate version the workflow runs.
- Every release waits seven days before any branch proposes it (`minimumReleaseAge`, `internalChecksFilter: strict`), as Dependabot's cooldown did.
- A patch release gets a pull request of its own and merges through GitHub's auto-merge once `ci-passed` passes. A minor or major release opens a pull request for a person to merge.
- `flake.lock` gets one pull request a week, on Monday before 06:00 JST, which runs `nix flake update` and never merges by itself: it rebuilds every host and moves Claude Code.
- The commits go through GitHub's API (`platformCommit`), which signs them, as the ruleset on `main` requires.
- The workflow narrows the App's token to checks, contents, issues, pull requests, commit statuses, and workflows, all write.
- The three plugin marketplaces this repository names (`cursor-plugins`, `dotfiles`, and on the personal side `unifi-plugins`) set `autoUpdate`, and the common settings set `FORCE_AUTOUPDATE_PLUGINS=1`.
- The `homelab-obs` MCP server versions in `plugins/homelab-obs/.claude-plugin/plugin.json` stay manual: they were reviewed by hand, and `tests/agents.sh` checks them exactly.

## Consequences

- A patch of an Action or a mise default reaches `main` with no person involved, a week after its release and after CI passes.
- Plugin code from `cursor/plugins` and `sirkirby/unifi-mcp` arrives unreviewed. Claude Code checks a few minutes after the first message of a session and applies an update at the next restart. The UniFi plugin's own pin of its MCP server moves with it.
- `FORCE_AUTOUPDATE_PLUGINS` is set on the work side too. An internal marketplace from the work file still does not update unless that file sets `autoUpdate`.
- The App's private key is long-lived, but it mints tokens for this repository alone.
- Until the App exists and the workflow has run once, Renovate's behaviour on GitHub is **Unverified**: the App token, auto-merge under the ruleset, the signed commits, and `nix` installed inside Renovate's image.

## Alternatives considered

- **Keep Dependabot, add `update-flake-lock` and an auto-merge workflow**: three mechanisms where one does, and the mise defaults stay unbumped unless Dependabot reads them, which was not checked.
- **The hosted Renovate app**: no workflow or key to keep, but a third-party service holds write access to the repository.
- **Update plugins by hand** (`claude plugin update`): what happened before, and why pstack fell behind.
