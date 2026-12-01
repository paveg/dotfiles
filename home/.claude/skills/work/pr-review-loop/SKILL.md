---
name: pr-review-loop
description: Recurring first-pass review of pull requests where the user is directly requested as a reviewer in one GitHub org. Each run finds new or re-requested reviews, measures infra changes with the read-only tools listed in a local tool map, falsifies the verdict with an independent checker, then comments, approves, or asks the user, according to the loop's autonomy stage. Use for `/pr-review-loop start`, `stop`, `digest`, or a plain pass from the schedule, or on 「レビューループを回して」「アサインされた PR を一次レビューして」.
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

Everything else comes from the state directory, `~/.local/state/pr-review-loop` (or the `PR_REVIEW_LOOP_STATE` environment variable). It holds:

- `config.yaml`: `org`, `stage` (`report-only`, `verify`, or `unattended`), `until`, `review_cron`, `digest_cron`
- `LOOP.md`, `STATE.md`, and `tools.md`

Never write org, repository, internal tool, or chat ID names in this skill. Read them from the state directory.

## One pass

1. Read `config.yaml`, `LOOP.md`, `STATE.md`, and `tools.md` in the state directory. If `until` has passed, run `stop` and exit.
2. Find the pull requests. Team review requests are out of scope.
   ```bash
   gh api -X GET search/issues -f q="is:pr is:open archived:false org:${org} user-review-requested:@me" --jq '.items[].html_url'
   ```
3. Decide whether to review. Review a pull request only when, in its timeline, the latest `review_requested` event for the user is newer than the user's latest review. Never review the same request twice.
4. Pin the head. Record the current head SHA and read only that SHA's diff from here on.
5. Review it, in a fresh subagent (see Roles).
6. Have it falsified, by a different subagent (see Roles).
7. Run the gates (see Gates). Only a pull request that passes gets posted, approved, or sent to the user, according to the stage.
8. Right before posting or approving, fetch the head again. If it differs from the recorded SHA, do nothing and leave it to the next pass.
9. Add one row per pull request to `STATE.md`, and send anything waiting for the user to the notification target in `tools.md`.

## Roles

- **Reviewer:** reads the diff, the pull request description, CI, and the rendered diff (an Argo CD diff, a Terraform plan, and so on), and measures. Returns a verdict (approve candidate, comment, ask the user, or skip) and draft comments.
- **Checker:** a different subagent, on a different model where possible. Give it the diff and the intent, not the reviewer's conclusion, and have it look for ways to break the change. When the diff is large, deletes something, or moves a resource the description does not mention, use the pstack `interrogate` skill.
- The role that wrote a verdict never grades it.

## Measure first

- For infrastructure changes, look at the live state with the read-only tools in `tools.md` before deciding, and compare it with the rendered diff.
- Do not raise a finding from inference. Put anything the run could not measure under a separate "could not verify" heading, or leave it out.
- Add any permission limit or workaround the run learns to "Learned" in `STATE.md`.

## Gates

A pull request is an approve candidate only when all of these hold.

1. Every required CI check has passed. One pending or failed check means no approval.
2. The kind and size of the diff. A pure addition or a tag or image tag change is easy to approve. A resource the description does not mention being deleted or created, a large change, or a deletion calls for caution: do not approve, run the checker, and comment.
3. The checker found nothing that breaks the change.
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
| `verify` | Post measured findings only | Only integration and staging changes that pass gates 1 to 5. Every production change goes to the user |
| `unattended` | As in `verify` | Also non-destructive production changes that pass gates 1 to 5. Destructive changes still go to the user |

Raise the stage only after the gates of the current stage have stopped a real mistake. Write the reason under Decisions in `STATE.md`.

## Writing comments

- Use the language of the pull request description. When it is unclear, use Japanese.
- Start each comment with `must:` or `nits:`. Use `must:` only for something that breaks the change or fails its intent.
- Each finding states the problem it causes, the evidence (the command and its output, or the file and line), and the fix. Always include trade-offs and side effects when there are any.
- Add a mermaid diagram wherever it makes the finding easier to follow. Quote every label with `"..."`.
- Before posting, run the text through the pstack `unslop` skill.
- Post inline comments as one review. Approve or request changes only as the stage and the gates allow.

## Notifying the user

Send one message per pull request to the notification target in `tools.md`: a summary, the environment, the kind of diff, the gate results, the checker's result, and links to what the user needs to decide.

## Digest

With `digest`, send the notification target a list of today's posted comments, approvals, and pull requests waiting for the user. The user reads it and stops the loop if anything cannot be explained.

## Stopping

- `until` has passed.
- The same pull request failed twice in a row, from a tool failure or a verdict failure. Send it to the user and drop it from the loop.
- The user stopped the loop after reading the digest.
