# ADR 0016: Deny rules name a command, not a word

- Status: Accepted
- Date: 2026-12-08

## Context

The work profile denies cloud, cluster, and infrastructure CLIs with a leading wildcard, `Bash(*<cli> *)` (ADR 0003). A rule of that shape matches the CLI's name anywhere in a command, as well as where the CLI runs. The leading `*` is there for two routes a rule that starts with the name would miss: a CLI run by its full path, and one run through a runner such as `direnv exec . <cli>`.

The sessions of the three weeks to 2026-12-08 show what the shape costs. Over 31,369 recorded Bash commands, the work profile's leading-wildcard rules and `Bash(rm -rf /*)` deny 763, and 541 of those run no such CLI. They are `git grep` over a path that ends in the CLI's name, a `gh api` path, a search term, a heredoc that writes a file, a commit message, and a message from one agent to another. The `*` in `rm -rf /*` matches any absolute path, so it also denies every scratch delete under `/tmp`. An agent stopped this way tends to respell the command (`aw[s]`, `-e erraform`, `$O orchestration send`). Auto mode's classifier then blocks the respelling as an attempt to get around oversight. It blocked 47 commands for that reason in the same sessions, most of them respellings like these. The read, the search, or the message never happens.

Claude Code's docs (code.claude.com/docs/en/permissions) say a deny rule applies when any subcommand matches it. That covers a nested subshell, a command substitution, and a control-flow body. The match comes after a fixed set of wrappers and any leading assignment are stripped. Measured with Claude Code 2.1.330 and a deny rule on a nonsense word, `Bash(zzqx *)`, the rule denied:

- `echo a; zzqx b`
- `echo $(zzqx b)`
- `for i in 1; do zzqx b; done`
- `FOO=1 zzqx b`
- `timeout 5 zzqx b`
- `/tmp/nowhere/zzqx b`
- `echo x | xargs zzqx b`

It let through a quoted argument, a heredoc body, a multi-line quoted string, a path argument, and `bash -c "zzqx b"` (`verification.md`).

## Decision

- A Bash deny rule names the command it stops: `Bash(<cli> *)`, or `Bash(<cli> <subcommand> *)` for one subcommand. A subcommand that may follow global flags also gets `Bash(<cli> * <subcommand> *)`. A wipe of the root is `Bash(rm -rf /)` and `Bash(rm -rf / *)`. Other recursive deletes are left to the `soft_deny` entry of ADR 0013.
- The generator prints a warning for each deny rule, in any layer, that starts with `Bash(*`, and names the layer. The switch still runs. The real work profile is not in this repository, so the warning is how its rules come to be rewritten.
- `profiles/work.example` keeps rules of that form, and `tests/agents.sh` checks them against a model of the measured matcher. The rules must deny each way the CLI can run: after a separator, in a substitution, in a loop body, behind an assignment or a wrapper, by its full path, and through `xargs`. They must not deny a command that only names the CLI. The model must reproduce every probe result above, and the same rules with a leading `*` must deny the naming commands.

## Consequences

- Reads, searches, and messages that name a CLI run again, and the agent has no reason to respell them, which was what the classifier blocked.
- The anchored form still stops the full-path and `xargs` routes, one of the two reasons given for the leading `*`. It does not stop a CLI run through a shell string (`bash -c '<cli> …'`), or through a runner that Claude Code does not strip: `direnv exec`, `mise exec`, `npx`, `docker run` (the docs list these as not stripped; not measured here). None of the 31,369 recorded commands used such a route for these CLIs. The classifier blocks a route chosen to get around a deny rule, as those blocks show. A deny rule was never the boundary (ADR 0007). The boundary is the credentials the CLI needs, which `permissions.deny` and the guards keep out of reach.
- A rule with a leading `*` keeps working until its profile is rewritten. Each switch warns about it.
- Commands denied by managed settings outside this repository, such as `chmod` and `env` on `work-mac`, are not affected.

## Alternatives considered

- **Keep the leading wildcard and add allow rules for the reads it catches**: an allow rule cannot carve an exception out of a deny rule (ADR 0013). Rejected.
- **A leading wildcard with a separator before the name, such as `Bash(*; <cli> *)`**: the matcher already splits subcommands at separators, so this adds nothing to the anchored form. It still matches a separator inside a quoted message. Rejected.
- **Runner rules such as `Bash(direnv exec * <cli> *)`**: no recorded command needs one, and each runner needs its own rule per CLI. Left for when a runner shows up.
- **Fail the switch on a leading-wildcard rule**: the profile lives outside this repository and is fixed by hand, so a failure would block every other change until then. Rejected for a warning.
