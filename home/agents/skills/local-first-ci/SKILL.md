---
name: local-first-ci
description: "Decides which checks run locally and which in GitHub Actions, and moves required checks without a gap. Use when moving checks between local commands and GitHub Actions, reducing duplicate CI runs, or migrating required checks."
---

# Local-first CI

## Inventory the checks

Read the repository instructions, task runner, hooks and workflows.
For each check, record the answers in one row.

| Failure caught | Earliest safe detection point | Existing command | What happens if we miss it? |
| --- | --- | --- | --- |
| Stale generated client | After editing the schema | `make check-generated` | Consumers compile against the wrong API |

Trace commands through wrappers. Two jobs with the same name can test
different inputs. Combine runs only when they cover the same failure,
tree, environment and permissions.

Keep a check in place while its impact is unknown. If deciding which
checks to run costs more than running them all, run them all.

## Choose where to run each check

Use the same repository command locally and in Actions. Put the logic
in the repository so a contributor can reproduce a failure.

| Failure or check | Local | GitHub Actions |
| --- | --- | --- |
| Format, lint, types | Check edited packages while working | Keep required checks and checks sensitive to runner differences |
| Unit tests | Run affected tests, then the relevant suite | Check interactions on the merge candidate |
| Generated diffs | Regenerate and inspect the diff | Check reproducibility in a clean checkout when consumers depend on it |
| Permissions, billing, data loss | Test the affected invariant | Require independent verification even for rare failures |
| Consumer contracts | Test a representative caller | Build or install the package as a consumer |
| OS differences, clean-environment end-to-end tests | Reproduce where possible | Run on each supported target that can change the result |
| Dependency and security checks | Check changed dependencies | Keep scans and policy checks, including scheduled checks for new advisories |
| Release artifacts | Rehearse the build without publishing | Verify the exact artifact in a protected release job before publishing |

Keep an independent check before merge if a merge deploys immediately
and detecting the failure at release time would be too late.

## Work in parallel

For solo work and concurrent Orca agents, give each worktree its own
outputs. Never use a shared mutable pass flag. Another agent can change
the branch, regenerate files or update dependencies while a check runs.

Record the following inputs with each result.

- Identify the PR head or merge candidate by SHA. Include the base SHA
  when the check depends on the diff or the merge result.
- Record the tested tree, including staged, unstaged, untracked and
  ignored inputs the command reads.
- Capture resolved dependencies, toolchain versions, relevant environment
  and configuration. Keep sensitive values out of reports.
- Record the exact command, flags, working directory and scope.

Compare inputs again after the run. Discard the result if they changed
or you cannot tell what the command read. A passing PR head leaves
interactions with a newer base untested.

Before interactive signing, test the intended index contents in a clean
checkout or confirm that the working files match them. Record the tree
with `git write-tree`. After signing, compare it with
`git rev-parse 'HEAD^{tree}'`. If a hook rewrote files or the trees
differ, verify the committed contents again. Never suppress required hooks.

Unless requested, omit Merge Queue, multiple CODEOWNERS approvals,
pre-push hooks that unpack worktrees and four-week dashboards.
Preserve existing repository requirements.

## Document the commands

Adapt this table for the repository's `AGENTS.md`. Replace each example
with a command you have run and name the dependencies it needs.

```markdown
| When | Command | Scope |
| --- | --- | --- |
| Editing | `make lint test-unit` | Changed package |
| Before push | `make check` | All affected packages and generated diffs |
| Merge candidate | `make ci-standard` | Combined tree on the runner |
| Unknown or high impact | `make ci-full` | All checks |
```

Use the [gate and cutover guide](references/gate.md) when changing
required checks. Leave the existing requirements in place until the
new gate has blocked a failing candidate.
