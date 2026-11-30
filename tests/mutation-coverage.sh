#!/usr/bin/env bash
# Check what the mutation runners on tests/lib/mutate.sh declare, from their
# MUTATE_LIST output: each runner's inputs name every repository path it or a
# test script it runs reads, so a pull request that changes one runs
# the runner; the shards of a split into n hold each mutant once; a workflow
# runs each runner with MUTATE_OS on every OS one of its mutants names, so no
# mutant runs nowhere; and the shards CI runs a runner in on an OS are all n of
# them. A runner no workflow names fails, a tests/lib/mutate.sh runner or not.
# No mutation step runs on a pull request: in each workflow, every step that
# runs a tests/mutate*.sh script on a Linux runner runs on a push to main and a
# manual run alone, and one on a macOS runner on the nightly schedule and a
# manual run alone; each step's OS is known; the workflow has the triggers its
# steps name, and a nightly one prints, from a job that runs only nightly, the
# commits since its last successful nightly run; and no other step that runs a
# command skips pull requests, except a macOS step on the nightly rule whose
# whole command a Linux step runs on every pull request, and every tests/*.sh
# such a step runs is a check named in nightly_checks below.
# ci.yml is to replace the other workflows, so the wiring is checked for it and
# for the rest apart: each must run every runner on every OS its mutants name,
# in all its shards, and the Linux twin of a macOS check that skips pull
# requests must be in the same one. ci.yml's wiring checks start with ci.yml-.
# Only ci.yml runs nightly, so the two sets of macOS jobs never run the long
# nightly mutants together: while ci.yml exists, no other workflow has a
# schedule, and one with macOS mutation steps leans on ci.yml's (which runs
# every runner on every OS its mutants name) and runs them on a manual run.
# Usage: tests/mutation-coverage.sh [repo-dir]   (default: this checkout)
set -uo pipefail

repo_dir=$(cd "${1:-$(dirname "$0")/..}" && pwd)
checks=0
failures=0

ok() { # <name>
  checks=$((checks + 1))
  echo "ok: $1"
}

fail() { # <name> <detail>
  checks=$((checks + 1))
  failures=$((failures + 1))
  echo "FAIL: $1: $2"
}

top_level=" $(cd "$repo_dir" && echo ./* ./.github | sed 's#\./##g') "

# The repository paths <file> names, comments left out: after $repo_dir and its
# kin, as a literal path, and as a word of a `for entry in` copy loop.
paths_in() { # <file>
  local text
  # A leading space stands in for ^, which BSD grep -o handles badly.
  text=$(sed -E 's/^/ /; s/[[:space:]]#.*$//' "$1")
  {
    grep -oE '\$\{?(repo_dir|harness_dir|script_dir)\}?/[A-Za-z0-9._/-]+' <<<"$text" | sed -E 's#^[^/]*/##'
    grep -oE '[[:space:]"'"'"'=(](flake\.(nix|lock)|(nix|home|hosts|profiles|docs|scripts|tests|spec)/[A-Za-z0-9._/-]*)' <<<"$text" |
      sed -E 's#^[[:space:]"'"'"'=(]##'
    grep -E '^[[:space:]]*for entry in [^"]' <<<"$text" | sed -E 's/^[[:space:]]*for entry in //; s/;.*//' | tr ' ' '\n'
  } | sed -E 's#/+$##' | while IFS= read -r path; do
    [[ -n $path && $top_level == *" ${path%%/*} "* ]] && echo "$path"
  done | sort -u
}

covered() { # <path> <input>...
  local path=$1 input
  shift
  for input; do
    input=${input%/}
    [[ $path == "$input" || $path == "$input"/* ]] && return 0
  done
  return 1
}

ci_workflow=$repo_dir/.github/workflows/ci.yml
other_workflows=()
for workflow in "$repo_dir"/.github/workflows/*.yml; do
  [[ $workflow == "$ci_workflow" ]] || other_workflows+=("$workflow")
done
groups=()
((${#other_workflows[@]} == 0)) || groups+=(other)
[[ ! -f $ci_workflow ]] || groups+=(ci)
# The workflow files of <group> (ci or other), one per line.
group_files() { # <group>
  if [[ $1 == ci ]]; then echo "$ci_workflow"; else printf '%s\n' "${other_workflows[@]}"; fi
}

# "<os> <runner> <k>/<n>" for each CI run of a runner split by OS in
# <workflow>s: a step that runs `MUTATE_OS=<os> tests/<runner>` or
# `MUTATE_OS=<os> bash tests/<runner>` (a runner that is not executable), or a
# matrix entry written on one line as
# `{ os: <os>-latest, runner: <runner>, shard: <k>/<n> }`.
invocations_of() { # <workflow>...
  {
    grep -ohE 'MUTATE_OS=(linux|macos) (bash )?tests/mutate[A-Za-z0-9-]*\.sh' "$@" |
      sed -E 's#^MUTATE_OS=([a-z]+) (bash )?tests/(.*)$#\1 \3 0/1#'
    grep -ohE 'os: (ubuntu|macos)-latest, runner: mutate[A-Za-z0-9-]*\.sh, shard: [0-9]+/[0-9]+' "$@" |
      sed -E 's#^os: ([a-z]+)-latest, runner: ([^,]+), shard: (.*)$#\1 \2 \3#; s#^ubuntu #linux #'
  } | sort
}

# Succeeds when the shards $invocations runs <runner> in on <os> are 0/n ..
# n-1/n, once each.
shards_complete() { # <os> <runner>
  local shards count want='' index
  shards=$(awk -v os="$1" -v runner="$2" '$1 == os && $2 == runner { print $3 }' <<<"$invocations")
  count=${shards%%$'\n'*}
  count=${count#*/}
  for ((index = 0; index < count; index++)); do want="$want$index/$count"$'\n'; done
  [[ -n $shards && $(sort <<<"$shards") == "$(sort <<<"${want%$'\n'}")" ]]
}

# "<job>\t<kind>\t<os>\t<if>\t<script>\t<step>" for each step of <workflow>:
# kind is mutation for a step that runs a tests/mutate*.sh script (by name, or
# a matrix runner through $RUNNER), check for any other step with a run: block,
# and setup for a uses: step. os is where the step runs: linux, macos, or both,
# from the job's runs-on and matrix, leaving out the ubuntu-latest a job takes
# when the changes job skips every step, narrowed by a runner.os test in its
# if:; a test for an OS the job never runs on gives never-<OS>. scripts are the
# tests/*.sh its run: block runs, space-separated, and command is that block,
# its lines trimmed and joined with " ; ", comments left out; each is "-" when
# empty.
steps_of() { # <workflow>
  awk '
    function flush(   where, linux, macos, rest, scripts) {
      if (step != "") {
        kind = uses ? "setup" : "check"
        if (text ~ /tests\/mutate[A-Za-z0-9-]*\.sh|tests\/"\$RUNNER"/) kind = "mutation"
        scripts = ""; rest = run
        while (match(rest, /tests\/[A-Za-z0-9_-]+\.sh/)) {
          scripts = scripts " " substr(rest, RSTART, RLENGTH); rest = substr(rest, RSTART + RLENGTH)
        }
        where = runs_on
        sub(/outputs\.[a-z]+ == .false. && .ubuntu-latest. \|\|/, "", where)
        if (where ~ /matrix\.os/) where = where " " matrix_os
        linux = (where ~ /ubuntu-latest/); macos = (where ~ /macos-latest/)
        # A runner.os test names the OS, but only one the job can run on.
        if (cond ~ /runner\.os == .macOS./) os = macos ? "macos" : "never-macOS"
        else if (cond ~ /runner\.os == .Linux./) os = linux ? "linux" : "never-Linux"
        else os = linux && macos ? "both" : linux ? "linux" : macos ? "macos" : "unknown"
        # A tab is whitespace to read, so an empty if: prints as "-".
        printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n", job, kind, os, (cond == "" ? "-" : cond),
          (scripts == "" ? "-" : substr(scripts, 2)), (run == "" ? "-" : run), step
      }
      step = ""; cond = ""; text = ""; run = ""; in_run = 0; uses = 0
    }
    /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { flush(); job = $1; sub(/:$/, "", job); runs_on = ""; matrix_os = ""; next }
    /^    runs-on:/ { runs_on = $0; next }
    step == "" && /^ +(os: \[|- \{ os: )/ { matrix_os = matrix_os " " $0; next }
    /^      - (name|uses):/ {
      flush(); step = $0; sub(/^      - (name|uses):[[:space:]]*/, "", step)
      uses = ($0 ~ /^      - uses:/); next
    }
    step != "" && /^        if:/ { cond = $0; sub(/^        if:[[:space:]]*/, "", cond); next }
    step != "" && /^        uses:/ { next }
    # A run: value on its line, or a block scalar below it, indented further.
    step != "" && /^        run:/ {
      line = $0; sub(/^        run:[[:space:]]*/, "", line)
      in_run = (line ~ /^[|>][-+]?[[:space:]]*$/); if (!in_run) run = line
    }
    step != "" && in_run && !/^        run:/ && !/^[[:space:]]*$/ {
      if ($0 !~ /^          /) in_run = 0
      else if ($0 !~ /^[[:space:]]*#/) { line = $0; sub(/^[[:space:]]+/, "", line); run = run (run == "" ? "" : " ; ") line }
    }
    step != "" && !/^[[:space:]]*#/ { text = text "\n" $0 }
    END { flush() }
  ' "$1"
}

# The events each OS's mutation steps run on, as their if: must spell them.
linux_rule="(github.event_name == 'push' || github.event_name == 'workflow_dispatch')"
macos_rule="(github.event_name == 'schedule' || github.event_name == 'workflow_dispatch')"
# An if: that skips pull requests, or any event but the ones it names.
event_filter="github\.event_name (!= 'pull_request'|== '(push|schedule|workflow_dispatch)')"

# Succeeds when <if> runs its step on the events <rule> names and no others:
# the rule is a term of a chain of &&, and no other term names an event or
# adds an ||.
has_rule() { # <if> <rule>
  local cond=$1 rule=$2 rest
  [[ $cond == "$rule" || $cond == *" && $rule" || $cond == "$rule && "* || $cond == *" && $rule && "* ]] || return 1
  rest=${cond/"$rule"/}
  [[ $rest != *github.event_name* && $rest != *"||"* ]]
}

# Succeeds when the on: block of <workflow> has a line matching <pattern> under
# its <event> key.
triggers() { # <workflow> <event> [<pattern>]
  awk -v event="$2" -v pattern="${3:-}" '
    /^on:/ { on = 1; next } /^[^[:space:]]/ { on = 0 }
    on && /^  [a-z_]+:/ { inside = ($0 ~ "^  " event ":"); if (inside && pattern == "") found = 1; next }
    on && inside && pattern != "" && index($0, pattern) { found = 1 }
    END { exit !found }' "$1"
}

# The checks whose macOS run may skip pull requests, on the nightly rule: the
# guard hooks and the settings generator run on the same pinned Nix tools on
# both OSes, and the darwin builds build the hooks. A macOS step that runs only
# these must still have a Linux twin, a step that runs its whole command on
# every pull request: a script alone would let the unbuilt tests/reply-language.sh
# of shell.yml stand in for the built check-reply-language hook of hooks.yml.
nightly_checks=" tests/hooks.sh tests/reply-language.sh tests/agents.sh "
# The command of each Linux check step on every pull request, in any of
# <workflow>s, one per line.
linux_pr_commands_of() { # <workflow>...
  local workflow
  for workflow; do steps_of "$workflow"; done |
    event_filter=$event_filter awk -F '\t' '$2 == "check" && ($3 == "linux" || $3 == "both") && $4 !~ ENVIRON["event_filter"] { print $6 }' |
    sort -u
}
other_pr_commands=$'\n'"$( ((${#other_workflows[@]} == 0)) || linux_pr_commands_of "${other_workflows[@]}")"$'\n'
ci_pr_commands=$'\n'"$([[ ! -f $ci_workflow ]] || linux_pr_commands_of "$ci_workflow")"$'\n'

scheduled_elsewhere=''
for workflow in "$repo_dir"/.github/workflows/*.yml; do
  wf=${workflow##*/}
  wf=${wf%.yml}
  listing=$(steps_of "$workflow")
  linux_pr_commands=$other_pr_commands
  [[ $workflow != "$ci_workflow" ]] || linux_pr_commands=$ci_pr_commands
  linux_steps=0 macos_steps=0 nightly_steps=0 nightly_here=0 unplaced='' wrong_linux='' wrong_macos='' skips_pr='' off_list=''
  while IFS=$'\t' read -r job kind os cond scripts command step; do
    [[ -n $job ]] || continue
    if [[ $kind == mutation ]]; then
      case $os in
      linux)
        linux_steps=$((linux_steps + 1))
        has_rule "$cond" "$linux_rule" || wrong_linux="$wrong_linux $job/'$step'"
        ;;
      macos)
        macos_steps=$((macos_steps + 1))
        has_rule "$cond" "$macos_rule" || wrong_macos="$wrong_macos $job/'$step'"
        ;;
      *) unplaced="$unplaced $job/'$step'($os)" ;;
      esac
    elif [[ $kind == check && $cond =~ $event_filter ]]; then
      if [[ $os == macos ]] && has_rule "$cond" "$macos_rule"; then
        nightly_steps=$((nightly_steps + 1))
        for script in $scripts; do
          [[ $nightly_checks == *" $script "* ]] || off_list="$off_list $job/'$step'($script)"
        done
        [[ $linux_pr_commands == *$'\n'"$command"$'\n'* ]] && continue
      fi
      skips_pr="$skips_pr $job/'$step'"
    fi
  done <<<"$listing"
  if ((linux_steps > 0)); then
    if [[ -z $wrong_linux ]]; then
      ok "mutants-linux-on-push-$wf"
    else
      fail "mutants-linux-on-push-$wf" "a Linux mutation step whose if: lacks \"&& $linux_rule\", or names another event:$wrong_linux"
    fi
    if triggers "$workflow" push 'branches: [main]' && triggers "$workflow" workflow_dispatch; then
      ok "mutants-on-main-$wf"
    else
      fail "mutants-on-main-$wf" "it runs $linux_steps Linux mutation steps but a push to main or a manual run does not trigger it"
    fi
  fi
  if ((macos_steps > 0)); then
    if [[ -z $wrong_macos ]]; then
      ok "mutants-macos-nightly-$wf"
    else
      fail "mutants-macos-nightly-$wf" "a macOS mutation step whose if: lacks \"&& $macos_rule\", or names another event:$wrong_macos"
    fi
    nightly_here=1
    if triggers "$workflow" schedule "- cron: '17 18 * * *'" && triggers "$workflow" workflow_dispatch; then
      ok "mutants-on-schedule-$wf"
    elif [[ $workflow != "$ci_workflow" && -f $ci_workflow ]] && ! triggers "$workflow" schedule &&
      triggers "$workflow" workflow_dispatch && triggers "$ci_workflow" schedule "- cron: '17 18 * * *'"; then
      nightly_here=0
      ok "mutants-on-schedule-$wf"
      echo "  nightly in ci.yml: here its $macos_steps macOS mutation steps run on a manual run alone"
    else
      fail "mutants-on-schedule-$wf" "it runs $macos_steps macOS mutation steps but no nightly schedule (cron '17 18 * * *', its own or ci.yml's) or manual run triggers it"
    fi
  fi
  if ((macos_steps > 0 && nightly_here)); then
    range_if=$(awk '/^  [A-Za-z0-9_-]+:[[:space:]]*$/ { job = $1 } job == "nightly-range:" && /^    if:/ {
      sub(/^    if:[[:space:]]*/, ""); print }' "$workflow")
    # ci.yml's jobs skip on a plan output, which is true on the nightly run
    # alone (tests/ci-plan.sh checks that).
    if [[ $range_if != "github.event_name == 'schedule'" &&
      ! ($workflow == "$ci_workflow" && $range_if == "needs.plan.outputs.nightly == 'true'") ]]; then
      fail "nightly-range-$wf" "the nightly-range job's if: is '$range_if', not github.event_name == 'schedule'"
    elif grep -qF -- '--event schedule' "$workflow" && grep -qF -- '--status success' "$workflow" &&
      grep -qF 'git log --oneline "$previous..HEAD"' "$workflow"; then
      ok "nightly-range-$wf"
    else
      fail "nightly-range-$wf" "it runs nightly but prints no git log from the last successful nightly run"
    fi
  fi
  if [[ $workflow != "$ci_workflow" ]] && triggers "$workflow" schedule; then
    scheduled_elsewhere="$scheduled_elsewhere $wf"
  fi
  if [[ -n $unplaced ]]; then
    fail "mutants-os-$wf" "a mutation step whose OS is not one of linux or macos (test runner.os in its if:), or whose runner.os test names an OS its job never runs on:$unplaced"
  elif ((linux_steps + macos_steps > 0)); then
    ok "mutants-os-$wf"
  fi
  if [[ -z $skips_pr ]]; then
    ok "checks-on-pr-$wf"
  else
    fail "checks-on-pr-$wf" "a step that runs no mutation script skips pull requests, other than a macOS step on the nightly rule whose whole command a Linux step runs on every pull request:$skips_pr"
  fi
  if ((nightly_steps > 0)); then
    if [[ -z $off_list ]]; then
      ok "nightly-checks-$wf"
    else
      fail "nightly-checks-$wf" "a macOS check step on the nightly rule runs a script other than$nightly_checks:$off_list"
    fi
  fi
done

if [[ -f $ci_workflow ]]; then
  if [[ -z $scheduled_elsewhere ]]; then
    ok nightly-in-ci-alone
  else
    fail nightly-in-ci-alone "a workflow besides ci.yml has a schedule, so two sets of macOS jobs run the nightly mutants:$scheduled_elsewhere"
  fi
fi

for runner in "$repo_dir"/tests/mutate*.sh; do
  name=${runner##*/}
  if ! grep -q '^source "$repo_dir/tests/lib/mutate.sh"' "$runner"; then
    for group in "${groups[@]}"; do
      prefix=${group/#other/}
      prefix=${prefix:+ci.yml-}
      files=()
      while IFS= read -r file; do files+=("$file"); done < <(group_files "$group")
      if grep -qE "tests/$name( |\$)" "${files[@]}"; then
        ok "${prefix}run-$name"
      else
        fail "${prefix}run-$name" "no workflow runs it"
      fi
    done
    continue
  fi
  if ! listing=$(env MUTATE_LIST=1 bash "$runner" 2>&1); then
    fail "list-$name" "MUTATE_LIST=1 failed: $(tail -n 3 <<<"$listing")"
    continue
  fi
  inputs=()
  while IFS= read -r input; do inputs+=("$input"); done < <(sed -n 's/^input: //p' <<<"$listing")

  missing=
  for file in "$runner" $(grep -oE '\$repo_dir/tests/[A-Za-z0-9_-]+\.sh' "$runner" | sed 's#^\$repo_dir/##' | sort -u); do
    [[ $file == /* ]] || file=$repo_dir/$file
    [[ -f $file ]] || { missing="$missing ${file#"$repo_dir"/}(absent)"; continue; }
    while IFS= read -r path; do
      covered "$path" "${inputs[@]}" || missing="$missing $path(${file##*/})"
    done < <(paths_in "$file")
  done
  if [[ -z $missing ]]; then
    ok "inputs-$name"
  else
    fail "inputs-$name" "read but not declared:$missing"
  fi

  whole=$(grep '^mutant: ' <<<"$listing" | sort)
  uneven=
  for ((count = 2; count <= 6; count++)); do
    shards=$(for ((index = 0; index < count; index++)); do
      env MUTATE_LIST=1 MUTATE_SHARD="$index/$count" bash "$runner" 2>&1 | grep '^mutant: '
    done | sort)
    [[ $shards == "$whole" ]] || uneven="$uneven $count"
  done
  if [[ -z $uneven ]]; then
    ok "shards-$name"
  else
    fail "shards-$name" "the shards of a split into n do not hold each mutant once, for n:$uneven"
  fi

  for group in "${groups[@]}"; do
    prefix=${group/#other/}
    prefix=${prefix:+ci.yml-}
    files=()
    while IFS= read -r file; do files+=("$file"); done < <(group_files "$group")
    invocations=$(invocations_of "${files[@]}")
    oses=$(awk -v runner="$name" '$2 == runner { print $1 }' <<<"$invocations" | sort -u | tr '\n' ' ')
    if [[ -z $oses ]]; then
      if grep -qE "tests/$name( |\$)" "${files[@]}"; then
        ok "${prefix}run-$name"
        echo "  not split by OS: every job that runs it runs every mutant its host has"
      else
        fail "${prefix}run-$name" "no workflow runs it"
      fi
      continue
    fi
    unrun='' linux=0 macos=0 both=0 declared=
    while IFS= read -r line; do
      runs_on=${line#mutant: }
      runs_on=${runs_on%%: *}
      for os in $runs_on; do
        declared="$declared$os"$'\t'"${line#mutant: "$runs_on": }"$'\n'
      done
      [[ " $runs_on " == *" linux "* ]] && linux=$((linux + 1))
      [[ " $runs_on " == *" macos "* ]] && macos=$((macos + 1))
      [[ " $runs_on " == *" linux "* && " $runs_on " == *" macos "* ]] && both=$((both + 1))
    done < <(grep '^mutant: ' <<<"$listing")
    declared_oses=$(cut -f1 <<<"$declared" | sort -u)
    for os in $(tr ' ' '\n' <<<"$oses $declared_oses" | sort -u); do
      if shards_complete "$os" "$name"; then
        ok "${prefix}ci-shards-$name-$os"
      else
        fail "${prefix}ci-shards-$name-$os" "the shards CI runs on $os are not 0/n to n-1/n once each: $(awk -v os="$os" -v runner="$name" '$1 == os && $2 == runner { printf "%s ", $3 }' <<<"$invocations")"
      fi
    done
    for os in $declared_oses; do
      [[ " $oses" == *" $os "* ]] && continue
      unrun="$unrun $os:"
      while IFS=$'\t' read -r declared_os description; do
        [[ $declared_os == "$os" ]] && unrun="$unrun '$description'"
      done <<<"$declared"
    done
    if [[ -z $unrun ]]; then
      ok "${prefix}run-$name"
    else
      fail "${prefix}run-$name" "no workflow runs it on an OS its mutants declare (it runs on: $oses); OS and the mutants for it:$unrun"
    fi
    echo "  linux $linux, macos $macos, both $both, of $(grep -c '^mutant: ' <<<"$listing"); $([[ $group == ci ]] && echo ci.yml || echo 'the other workflows') run it on: $oses"
  done
done

echo "summary: $checks checks, $failures failed"
((failures == 0))
