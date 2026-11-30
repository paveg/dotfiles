# dotfiles

Nix-based dotfiles for agent-first development on macOS and WSL2. One command turns a fresh machine into a configured host, coding agents see the same tools as an interactive shell, and secrets stay in vaults.

> **Status: implementation started.** The flake builds every host with the zsh layout in [`home/`](home/), the global CLI tools in [`nix/packages.nix`](nix/packages.nix), and the guard hooks and the `~/.claude/settings.json` generator in [`nix/agents.nix`](nix/agents.nix), and their tests are in. [`scripts/bootstrap.sh`](scripts/bootstrap.sh) is in, tested with every command it calls stubbed, and has not run on a real machine yet; the rest of the agent configuration is not in. [`docs/design.md`](docs/design.md) is the design, [`docs/adr/`](docs/adr/) records the decisions, and [`docs/verification.md`](docs/verification.md) holds the evidence behind each factual claim. Statements marked **Unverified** there still need a real machine.

![From one command to a configured host](docs/diagrams/architecture.png)

## What it sets up

| Area | Choice | Decision |
|---|---|---|
| Nix | Determinate Nix, nix-darwin on macOS, standalone home-manager on WSL2, one committed `flake.lock` | [ADR 0001](docs/adr/0001-nix-stack.md) |
| Where tools come from | Nix for everything but macOS apps: a module, then a nixpkgs package. macOS apps from Homebrew casks first. A language package manager only for a global tool that nixpkgs lacks | [design: Principles](docs/design.md#principles), [ADR 0014](docs/adr/0014-tool-sources.md) |
| Shell | zsh with `ZDOTDIR` under `~/.config`, PATH built in `.zshenv` so non-interactive shells and agents see the same tools | [design: Shell](docs/design.md#shell) |
| Project tools | mise in shims mode; TLA+ and Lean as flake templates | [ADR 0006](docs/adr/0006-project-layer-mise-shims.md) |
| Language runtimes | Nix installs only the version managers (mise, uv, rustup, elan); mise holds the global defaults | [ADR 0012](docs/adr/0012-language-runtimes-from-version-managers.md) |
| Secrets | 1Password for personal secrets, SSH, and signing; Keeper for the work profile | [ADR 0002](docs/adr/0002-vaults-and-work-profile.md), [ADR 0005](docs/adr/0005-commit-signing.md) |
| GitHub tokens | Short-lived tokens from ghtkn; `gh` is a wrapper, never logged in | [ADR 0004](docs/adr/0004-github-auth-ghtkn.md) |
| Coding agents | Claude Code config linked from `home/`, `settings.json` generated per profile; Claude Code itself from nixpkgs, updated with `flake.lock` | [ADR 0003](docs/adr/0003-agent-config-profiles.md), [ADR 0011](docs/adr/0011-claude-code-from-nixpkgs.md) |
| Agent guardrails | Sandbox, `permissions.deny`, and a few hooks built with `writeShellApplication`; permission tiers and auto mode rules for unattended runs | [ADR 0007](docs/adr/0007-agent-guardrails.md), [ADR 0013](docs/adr/0013-permission-tiers-for-unattended-runs.md) |
| Shell history | atuin, with tokens kept out of anything an AI reads | [ADR 0009](docs/adr/0009-shell-history-atuin.md) |
| Working away from the desk | `personal-mac` stays awake, runs `orca serve`, and is reached over Tailscale from Orca's mobile app | [ADR 0010](docs/adr/0010-unattended-host-reachability.md) |
| Repository checks | gitleaks and `git diff --cached --check` before every commit through lefthook, and in CI on every pull request gitleaks, `git diff --check`, a check that every tracked path stays readable to the agents, actionlint, and zizmor; treefmt-nix is planned | [ADR 0008](docs/adr/0008-repo-checks-lefthook-treefmt.md) |

## Hosts

| Host | What it is |
|---|---|
| `personal-mac` | The personal Mac. Also the unattended host that agents run on while the owner is away. |
| `work-mac` | The work Mac, behind a TLS-intercepting proxy. Company configuration comes from Keeper and never enters this repository. |
| `wsl` | WSL2 on a personal Windows PC. Windows-side apps (1Password, Orca, Raycast, Windows Terminal) are installed with winget by hand. |

## Install (planned)

```bash
curl -fsSL https://raw.githubusercontent.com/paveg/dotfiles/main/scripts/bootstrap.sh | bash -s -- <host>
```

`<host>` is required and is never guessed. The script installs Nix, clones this repository with ghq, switches, and stops at each step only a person can do (signing in to 1Password, Keeper, and ghtkn). Running the same command again resumes it. See [design: Bootstrap](docs/design.md#bootstrap), and for wiping and reinstalling `personal-mac`, the [clean install runbook](docs/clean-install.md).

## Principles

- **Agents are first-class users.** Their configuration lives here next to the shell and editor config, and the design covers it with the same tests and review.
- **Same tools for every caller.** PATH holds real executables only, so a GUI app, a non-interactive shell, and an agent resolve the same binaries.
- **Reproducible over clever.** Locked definitions, one command, and nothing that depends on guessing the machine.
- **No secrets in the repository.** Secrets come from a vault at run time; company information stays in the work profile.
- **Checked, not asserted.** Factual claims in the docs cite their source, and TLA+ models of the bootstrap and of the programs that write `settings.json` are checked by TLC in CI, each with mutants that must fail.

The full list is in [`docs/design.md`](docs/design.md#principles).

## Layout

| Path | Contents |
|---|---|
| [`docs/design.md`](docs/design.md) | Goals, architecture, bootstrap, CI, acceptance criteria, open questions |
| [`docs/adr/`](docs/adr/) | Architecture decision records |
| [`docs/clean-install.md`](docs/clean-install.md) | Runbook: wipe `personal-mac` and set it up again with the bootstrap |
| [`docs/verification.md`](docs/verification.md) | Evidence for every factual statement in the design |
| [`docs/diagrams/`](docs/diagrams/) | Rendered diagrams (PNG); their Excalidraw sources are not tracked |
| [`flake.nix`](flake.nix), [`hosts/`](hosts/), [`nix/`](nix/) | The flake, each host's system, login name, profile (`personal` or `work`), and own packages, the nix-darwin and home-manager modules, the agent hook builds and the `settings.json` generator in `nix/agents.nix`, the `gh` wrapper and the `ghtkn.yaml` render step in `nix/ghtkn.nix`, the step that puts hand-made files back from 1Password documents in `nix/op-documents.nix`, in `nix/licenses.nix` the licences nixpkgs cannot give, the copy of Orca's hook entries the generator writes (`nix/orca-hooks.json`), and `nix/ssh_config`, which becomes `~/.ssh/config` on macOS as a store copy rather than a link |
| [`home/`](home/) | The files that land in `$HOME`, under their real names: zsh, mise, git, the Karabiner-Elements configuration that the Macs link as one directory (`home/.config/karabiner/`), the Ghostty configuration that the Macs link (`home/.config/ghostty/config`), the app `gh` uses, the template the personal `ghtkn.yaml` is rendered from, the manifest of files kept as 1Password documents (`home/.config/dots/op-documents.personal.tsv`), the reply-language hook, the guard hook sources under `home/.claude/hooks/`, which Nix builds into the store rather than links, the status line configuration `home/.claude/claude-powerline.json`, which `settings.json` names by store path, and `home/.claude/settings.{common,personal}.json`, which the switch merges into `~/.claude/settings.json` |
| [`.claude-plugin/`](.claude-plugin/), [`plugins/`](plugins/) | This repository as a Claude Code plugin marketplace, and its one plugin, `homelab-obs`: read-only Loki and Prometheus MCP servers for the homelab, which the personal profile enables. The URLs come from the untracked `settings.local.json` (see [design: Agent configuration](docs/design.md#agent-configuration)) |
| [`profiles/work.example/`](profiles/work.example/) | The shape of the work profile, with placeholder values and no company values, which the tests place where `work-mac` keeps the real one; the real profile comes from Keeper and never enters this repository |
| [`spec/`](spec/) | TLA+ models checked with TLC; `check.sh` also confirms that each property catches a deliberately broken model |
| [`scripts/`](scripts/) | `bootstrap.sh`, the one command that sets up a host (see Install), `op-documents-store.sh`, which the owner runs before a wipe to store the manifest's files as 1Password documents, and `pre-wipe-inventory.sh`, a read-only Markdown report of what wiping a machine would lose: uncommitted or unpushed git work, notes and agent state, history, credential locations (names and sizes only), containers, local databases, software to reinstall, files no dotfiles manage, and LaunchAgents. `pr-conflicts.sh` lists which open pull requests conflict with their base branch, or with each other when squash-merged one after the other, in which files, and a merge order that avoids those conflicts, for before several are set to auto-merge; it keeps their heads under `refs/pr-conflicts/`, for the open ones only. `remote-commit.sh` commits the staged changes of a branch on GitHub with `createCommitOnBranch`, so GitHub signs the commit and an agent can commit with no one at the desk to approve a 1Password signature; it runs gitleaks on the staged changes first, and refuses what that mutation cannot express (a new executable file, a mode change, a symlink) and the default branch |
| [`tests/`](tests/) | Tests that need no Nix switch; `shell.sh` starts zsh in a temporary `HOME`, `git.sh` checks which identity a repository resolves there, `ssh.sh` checks with `ssh -G` that ssh goes through the 1Password agent, `packages.sh` checks the built profile, `ghtkn.sh` runs the built `gh` wrapper and `ghtkn.yaml` render step against a stub ghtkn and op, `op-documents.sh` runs the document restore step and `op-documents-store.sh` against a stub op, `licenses.sh` checks the licence of everything each host installs, `reply-language.sh` checks the reply-language hook, `hooks.sh` runs each built guard hook against its fixtures under an empty PATH, `agents.sh` generates `settings.json` for both profiles in temporary homes, `deny-paths.sh` fails when a tracked path matches an agent `Read(...)` deny rule, `pre-wipe-inventory.sh` runs the inventory script against fixture repositories in a temporary `HOME` and checks that it lists each dirty one, prints no credential contents, and changes nothing, `pr-conflicts.sh` runs the conflict report against a temporary bare origin with gh stubbed and checks the conflicts, the merge order with its notes, and the refs it leaves, `bootstrap.sh` runs the bootstrap for every host in throwaway homes with every command it calls stubbed, `lefthook.sh` installs the git hooks in throwaway repositories and commits through them, `just.sh` runs each justfile recipe under `env -i` with every command it calls stubbed, and each has a `mutate*.sh` that breaks one condition at a time to show the checks fail, except the ones that guard the harness itself (mutants that need `/etc` to reorder the login PATH run only where it does, as on macOS) |
| [`.github/`](.github/) | CI, and Dependabot for GitHub Actions versions (`dependabot.yml`). `ci.yml` is the one CI workflow: its `plan` job decides once per run which areas a pull request changed, each other job skips whole when its area is unchanged, and `ci-passed`, its one verdict and the only required check, passes only when every job passed or was skipped by the plan. On Linux, `repo` runs gitleaks, the pre-commit hook and justfile checks, the deny-path check, `git diff --check`, actionlint, the job-graph check (`tests/ci-plan.sh`), and zizmor on every run; `shell` runs the shell, reply-language, git, ssh, pre-wipe inventory, pull request conflict, and signed-commit tests; `hooks` builds the guard hooks and runs their tests; `agents` runs the settings tests; `wsl` checks each host's licences, builds the `wsl` home, and runs its package, ghtkn and 1Password document tests; `spec` runs `spec/check.sh`; and `bootstrap` runs the stubbed bootstrap tests. The two macOS jobs: `macos-stock` runs the shell-side and bash 3.2 bootstrap tests before Nix is installed, and `macos-nix` builds both Macs and runs their tests, plus the guard hook and settings tests nightly and on a manual run. `bootstrap-real.yml`, outside `ci.yml`, runs the `wsl` bootstrap for real on a Linux runner after every merge, nightly and on a manual run, and is not a required check. Mutation tests run on Linux after every merge and on macOS nightly |
| [`justfile`](justfile) | `just switch` (the recorded host's switch), `just update` (`nix flake update`), and `just check` (the checks that need neither a switch nor a Nix build) |
| [`lefthook.yml`](lefthook.yml), [`.gitattributes`](.gitattributes) | The pre-commit hook `lefthook install` installs: gitleaks over the staged changes and `git diff --cached --check`. `.gitattributes` sets `*.md conflict-marker-size=32`, so a Markdown setext heading is not read as a conflict marker ([ADR 0008](docs/adr/0008-repo-checks-lefthook-treefmt.md)) |
| [`AGENTS.md`](AGENTS.md) | Rules for coding agents working in this repository |

The rest of the planned layout (for example the other scripts under `scripts/`, `templates/`, and further files under `nix/` and `home/`) is in [design: Repository layout](docs/design.md#repository-layout).
