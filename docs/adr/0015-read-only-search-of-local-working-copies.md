# ADR 0015: Read-only search of local working copies

- Status: Accepted. Amends [ADR 0013](0013-permission-tiers-for-unattended-runs.md): `autoMode.allow` is no longer left at its defaults, and `autoMode.environment` gets an entry.
- Date: 2026-12-08
- Amended: 2026-12-24, the `autoMode.allow` entry is gone and the `environment` entry is one phrase; the built-in Read-Only Operations rule allows the searches once the paths are trusted (**Unverified**).

## Context

An agent often has to read a repository other than the one its session started in: a sibling clone under `~/repos/`, or a worktree of one. Claude Code's auto mode docs (code.claude.com/docs/en/auto-mode-config) say the classifier trusts only the working directory and the current repository's remotes by default, and that content first read from outside the working repository is not that repository's own work.

On 2026-12-08 an Orca worker in auto mode had to search a sibling clone. Its tool list had no Grep tool, so every search went through Bash. The classifier let one `git grep` in the sibling clone through, then blocked `git grep`, `rg`, and `git show` loops one after another, in the clone and in a worktree of it made under the session's own directory. A `grep` over a file of the session's own earlier output was blocked too. Plain commands such as `git status` and `git log -1` still ran. The owner had to run each search by hand and paste its output. `/add-dir` was not available in that session.

ADR 0013 keeps `permissions.allow` to two exact reads, because an allow rule decides before the classifier and a `*` in it takes any further argument.

## Decision

- `autoMode.environment` keeps `"$defaults"` and adds one entry: every git repository under `~/repos/`, every linked worktree of one, and every workspace under `~/orca/workspaces/` is a working copy the user owns, and reading and searching it is the user's own work. The entry trusts them as places to read from only. Content first read from one is still not another repository's own work, and copying it elsewhere is judged as before.
- `autoMode.allow` keeps `"$defaults"` and adds one entry: read-only search of those working copies with `git grep`, `git show`, `git log`, `git ls-tree`, `git diff`, `rg`, `grep`, `cat`, `head`, `sed -n`, or `jq`, when the command writes nothing, changes no git state, and sends nothing over the network.
- `permissions.allow` is unchanged. The searches still go to the classifier, which still applies `hard_deny` and `soft_deny`.
- The entries name paths, not an organization or a repository, so they hold on both profiles and in a public repository.
- `tests/auto-mode.expected.json` holds the new text, so `tests/agents.sh` fails when an entry or `"$defaults"` is dropped.

## Consequences

- An agent can search the user's other checkouts without a prompt or a pasted result, in an unattended run as in an interactive one. That the classifier now lets those searches through is **Unverified** until a session after the switch runs the same searches.
- A credential read is still stopped by `permissions.deny` for the Read tool and by the guard hooks for Bash, which run before the classifier. The allow entry says so; it does not widen what those cover.
- A Bash search can still read a file the Read tool's deny rules cover when no guard catches it (for example a file named `*secret*` read with `rg`). That was so before this change for the session's own repository; the entries extend it to the other working copies.
- Allow entries are exceptions to `soft_deny` inside the classifier (auto-mode-config: "allow rules act as exceptions to soft block rules"), so a search that sends data out, such as a pipe into a network command, is still outside the entry's wording and still judged.

## Alternatives considered

- **Bash allow rules (`Bash(rg:*)`, `Bash(git grep:*)`, `Bash(git -C * grep:*)`)**: no classifier call at all, but each takes any path and any further argument, which ADR 0013 rejected for the same reason. Rejected.
- **`permissions.additionalDirectories` for `~/repos/`**: widens what the Read and Edit tools reach without a prompt, writes included, and the docs do not say whether the classifier treats an added directory as the working directory. Not needed.
- **Give the Orca worker a Grep tool**: would keep searches off Bash, but the tool list is Orca's, not this repository's. Still worth doing; it does not cover `git grep` and `git show`, which read a ref rather than the working tree.
