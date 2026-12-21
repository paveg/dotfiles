# Migrate to one required check

Use this example with a Makefile that defines `ci-docs`, `ci-standard`
and `ci-full`. Each wider target must include the narrower checks.
Keep mandatory invariants in every target. Review the allowlists against
the repository's build inputs before narrowing any run.

## .github/workflows/verify.yml

```yaml
name: Verify
on: pull_request
permissions:
  contents: read
concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number }}
  cancel-in-progress: true
jobs:
  gate:
    name: verify-candidate
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
          persist-credentials: false
      - env:
          BASE_SHA: ${{ github.event.pull_request.base.sha }}
        run: bash ci/gate.sh
```

Check the default PR merge candidate. Keep the workflow eligible on
every PR. Workflow path filters can leave the required check pending.
Avoid a second branch push run for the same PR.

## ci/gate.sh

```bash
#!/usr/bin/env bash
set -euo pipefail
scope=full
paths=$(mktemp)
trap 'rm -f "$paths"' EXIT
if [[ -n ${BASE_SHA:-} ]] &&
   git diff --no-renames --name-only -z "$BASE_SHA" HEAD -- >"$paths" &&
   [[ -s $paths ]]; then
  scope=docs
  while IFS= read -r -d '' path; do
    case "$path" in
      README.md|docs/usage.md|docs/install.md) ;;
      src/*.py|tests/test_*.py) scope=standard ;;
      *) scope=full; break ;;
    esac
  done <"$paths"
fi
printf 'scope=%s\n' "$scope"
make "ci-$scope"
```

Keep workflow files, gate scripts, dependency manifests, lockfiles and
test configuration outside both allowlists. Disable rename detection so
both the removed and added names count.

For an existing fan-out, list the planner and all jobs in the gate's
`needs`. Set `if: always()` on the gate. Require a successful planner
and valid plan. Compare each planned job's `needs.<job>.result` with
`success`. Accept a skip only when the plan excluded that job.
Fail on missing results, unexpected skips, failures and cancellations.

## Cut over without a gap

1. Inventory workflows, effective rulesets, branch protection and the
   declarative owner of each setting. Save the old requirements and
   workflow definitions. Identify who can restore them.
2. Run the candidate alongside the old checks. Inspect the check run's
   exact name, source app and candidate SHA. Resolve ambiguous names.
3. Add that requirement alongside the old ones at the source of truth.
   Confirm the effective rules on the target branch.
4. Run the fixtures below. On a disposable PR, make the new check fail
   while the old ones pass. Confirm GitHub blocks the merge on the new
   requirement. Restore the check and verify the new candidate passes.
5. Only after every case passes, remove the old requirements at their
   source and confirm the effective rules before retiring old workflows.

| Fixture | Expected scope |
| --- | --- |
| Only `README.md` | docs |
| `src/app.py` | standard |
| Workflow, gate, lockfile, test config or unknown path | full |
| Missing base, failed diff or empty diff | full |
| Source plus docs in either order | standard |
| Source plus lockfile in either order | full |
| Rename source into allowlisted docs | standard |
| Rename unknown file into allowlisted docs or back | full |

To roll back, restore the old workflows and requirements first.
Verify that they run and block failures before removing the new
requirement and workflow.
