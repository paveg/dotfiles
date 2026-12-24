---
name: pr-review-loop
description: Recurring first-pass review of pull requests where the user is directly requested as a reviewer in one GitHub org. Each run finds new or re-requested reviews, sizes the review to the kind of pull request, measures infra changes with the read-only tools listed in a local tool map, falsifies the verdict with an independent checker where the kind calls for one, then comments, approves, or asks the user, according to the loop's autonomy stage. Use for `/pr-review-loop start`, `stop`, `digest`, or a plain pass from the schedule, or on 「レビューループを回して」「アサインされた PR を一次レビューして」.
---

# PR review loop

First-pass review of pull requests where the user is directly requested as a reviewer. One invocation runs one pass and exits. The caller (CronCreate, `/loop`, launchd) owns the schedule.

## Usage

| Command | What it does |
|---|---|
| `/pr-review-loop start` | Reads `config.yaml` and registers two CronCreate jobs: `review_cron` runs `/pr-review-loop`, `digest_cron` runs `/pr-review-loop digest`. Tell the user the next run times and the 30-day CronCreate limit |
| `/pr-review-loop stop` | Deletes those two jobs (CronList, then CronDelete) |
| `/pr-review-loop` | One review pass |
| `/pr-review-loop digest` | Sends the list of today's comments, approvals, and pull requests waiting for the user |

Each CronCreate run is a turn of the session that registered it, and it costs that session's whole context, even when nothing is pending. Run `start` in a session that does nothing but the loop.

Everything else comes from the state directory, `~/.local/state/pr-review-loop` (or the `PR_REVIEW_LOOP_STATE` environment variable). It holds:

- `config.yaml`: `org`, `stage` (`report-only`, `verify`, or `unattended`), `until`, `review_cron`, `digest_cron`, and `bot_authors` (the logins of dependency update bots)
- `LOOP.md`, `STATE.md`, and `tools.md`

Never write org, repository, internal tool, or chat ID names in this skill. Read them from the state directory.

The pstack skills this one uses, `interrogate` and `unslop`, do not appear in Claude Code's skill list. Read `skills/<name>/SKILL.md` under the `installPath` that `~/.claude/plugins/installed_plugins.json` gives for `pstack@cursor-plugins`, and follow it.

## One pass

1. Read `config.yaml`, `LOOP.md`, `STATE.md`, and `tools.md` in the state directory. If `until` has passed, run `stop` and exit.
2. Find the pull requests. Team review requests are out of scope.
   ```bash
   gh api -X GET search/issues -f per_page=100 -f q="is:pr is:open archived:false org:${org} user-review-requested:@me" --jq '.items[].html_url'
   ```
3. Decide whether to review. Review a pull request only when, in its timeline, the latest `review_requested` event for the user is newer than the user's latest review. Never review the same request twice. A request that the loop sent to the user without posting a review has a row in `STATE.md` that says so, with its request time. Skip it until a newer request arrives. A row that says deferred or failed does not skip the pull request.
4. Pin the head. Record the current head SHA and read only that SHA's diff from here on.
5. Decide the kind (see Kinds). It sets how many subagents review the pull request and on which model.
6. Review it, and have it falsified when the kind calls for it (see Roles).
7. Run the gates (see Gates). Only a pull request that passes gets posted, approved, or sent to the user, according to the stage.
8. Right before posting or approving, fetch the head again. If it differs from the recorded SHA, do nothing and leave it to the next pass.
9. Add one row per pull request to `STATE.md`, with the request time and what the pass did: posted, approved, sent to the user, deferred (step 8), or failed. Send anything waiting for the user to the notification target in `tools.md`.

## Kinds

Decide the kind from the diff, its commits, the rendered diff, and the pull request description. Take the first row that matches.

| Kind | How to tell | Reviewer | Checker |
|---|---|---|---|
| Destructive | The diff or the rendered diff deletes or replaces a resource, or changes an immutable field, or creates or deletes a resource the description does not mention | One subagent | The pstack `interrogate` skill |
| Infra or design | A word from Environment weight in the changed paths or the rendered diff's targets, a rendered diff (an Argo CD diff, a Terraform plan, and so on), a change to infrastructure code (Terraform, Helm charts, Kubernetes manifests, or the modules and chart libraries they use), or a design document such as an ADR | One subagent | One subagent on a different model |
| Dependency update by a bot | The author is in `bot_authors`, no person made a commit, any other bot's commits change only lock or checksum files, and the diff changes only versions, tags, digests, and lock or checksum files | One subagent on the lightest model, `haiku`. It reads the release notes and CI | None. A major version, a failed check, or a behavior change in the release notes goes to the user |
| Other: CI, docs, scripts | None of the above | One subagent | One subagent when the reviewer drafts a `must:`, or when the diff is large or deletes files |

A bot pull request that a person added commits to, or whose diff changes more than versions and lock or checksum files, takes the row its content matches.

## Roles

- **Reviewer:** reads the diff, the pull request description, CI, and the rendered diff (an Argo CD diff, a Terraform plan, and so on), and measures. Returns a verdict (approve candidate, comment, ask the user, or skip) and draft comments.
- **Checker:** a different subagent, on a different model where possible. Give it the diff and the intent, not the reviewer's conclusion, and have it look for ways to break the change.
- The role that wrote a verdict never grades it.

## Measure first

- For infrastructure changes, look at the live state with the read-only tools in `tools.md` before deciding, and compare it with the rendered diff.
- Do not raise a finding from inference. Put anything the run could not measure under a separate "could not verify" heading, or leave it out.
- Add any permission limit or workaround the run learns to "Learned" in `STATE.md`.

## Gates

A pull request is an approve candidate only when all of these hold.

1. Every required check has passed, except a check that runs only after a review is submitted. A pending or failed check means no approval. A check that runs after the approval must pass before anyone merges.
2. The kind and size of the diff. A pure addition or a tag or image tag change is easy to approve. A resource the description does not mention being deleted or created, a large change, or a deletion calls for caution: do not approve, and comment. Kinds decides which checker runs.
3. The checker, when the kind has one, found nothing that breaks the change.
4. A destructive production change (a deletion, a replacement, or a change to an immutable field) is never approved automatically. If it looks fine, send the user a summary and the material needed to decide, and ask whether to approve.
5. The head that was reviewed is the head at the time of approval.

### Environment weight

Decide the environment from words in the changed paths and in the names of the rendered diff's targets. When several match, take the heavier one.

| Environment | Example words | Weight |
|---|---|---|
| production | `production`, `prod`, `prd` | heavy |
| staging | `staging`, `stg` | medium |
| integration or development | `integration`, `intg`, `itg`, `sandbox`, `dev` | light |

## Stages

| Stage | Comments | Approvals |
|---|---|---|
| `report-only` | Post nothing. Leave drafts in `STATE.md` and the output | none |
| `verify` | Post measured findings only | Only integration and staging changes that pass gates 1 to 5. Every production change goes to the user. A change with no environment word gets a comment or goes to the user |
| `unattended` | As in `verify` | Also non-destructive production changes that pass gates 1 to 5. Destructive changes still go to the user |

In `verify` and `unattended`, a kind that the user has allowed separately, listed under Decisions in `STATE.md`, follows that allowance in place of the Approvals column. `report-only` still posts and approves nothing.

Raise the stage only after the gates of the current stage have stopped a real mistake. Write the reason under Decisions in `STATE.md`.

## Writing comments

- Use the language of the pull request description. When it is unclear, use Japanese.
- Start each comment with `must:` or `nits:`. Use `must:` only for something that breaks the change or fails its intent.
- Each finding states the problem it causes, the evidence (the command and its output, or the file and line), and the fix. Always include trade-offs and side effects when there are any.
- Add a mermaid diagram wherever it makes the finding easier to follow. Quote every label with `"..."`.
- Before posting, run the text through the pstack `unslop` skill.
- Post inline comments as one review. Approve or request changes only as the stage and the gates allow.

## Notifying the user

Send one message per pull request to the notification target in `tools.md`: a summary, the environment, the kind, the gate results, the checker's result, and links to what the user needs to decide.

## Digest

With `digest`, send the notification target a list of today's posted comments, approvals, and pull requests waiting for the user. The user reads it and stops the loop if anything cannot be explained.

## Stopping

- `until` has passed.
- The same pull request failed twice in a row, from a tool failure or a verdict failure. Send it to the user, and write its row as sent to the user, which step 3 skips.
- The user stopped the loop after reading the digest.
