#!/usr/bin/env bash
# Break one condition of the guard hooks at a time and require the checks in
# tests/hooks.sh that cover it to fail. A surviving mutant means those checks
# prove nothing. A check name that ends mid-word stands for every check that
# starts with it. Every rule in a guard's table is covered by the generic
# checks of tests/hooks.sh (fires, alone, tier); the mutants here break a
# sample of them one by one, which shows those checks go red, together with
# the engine, the normalization, the tier boundary and the build.
set -euo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

run_mutant() { # <dir> <check>... <file> <old> <new>
  local dir=$1 checks=$2 file=$3 old=$4 new=$5 out check missing=
  mkdir -p "$dir/nix" "$dir/home/.claude"
  command cp "$repo_dir/flake.nix" "$repo_dir/flake.lock" "$dir/"
  command cp "$repo_dir/nix/agents.nix" "$repo_dir/nix/ghtkn.nix" "$repo_dir/nix/gh.sh" "$repo_dir/nix/ghtkn-render.sh" "$repo_dir/nix/op-documents.nix" "$repo_dir/nix/op-documents-restore.sh" "$dir/nix/"
  command cp -R "$repo_dir/hosts" "$dir/hosts"
  command cp -R "$repo_dir/home/.claude/hooks" "$dir/home/.claude/hooks"
  mutate_apply "$dir/$file" "$old" "$new" || return
  out=$("$repo_dir/tests/hooks.sh" "$dir" 2>&1) || true
  for check in $checks; do
    grep -q "^FAIL: $check" <<<"$out" || missing="$missing $check"
  done
  [[ -z $missing ]] && return 0
  echo "expected to fail:$missing"
  grep -E '^(ERROR|FAIL|summary)' <<<"$out" | head -5
  return 1
}

expect_caught() { # <check>... <description> <file> <old> <new>
  mutant "$2" run_mutant "$1" "$3" "$4" "$5"
}

guard=home/.claude/hooks/lib/guard.sh
db=home/.claude/hooks/block-destructive-db.sh
sensitive=home/.claude/hooks/block-sensitive-read.sh

mutate_inputs flake.nix flake.lock nix/agents.nix nix/ghtkn.nix nix/gh.sh nix/ghtkn-render.sh nix/op-documents.nix nix/op-documents-restore.sh hosts home/.claude/hooks tests/hooks.sh \
  tests/fixtures/hooks tests/mutate-hooks.sh tests/lib/
mutate_baseline 'the guards as committed' "$repo_dir/tests/hooks.sh"

# The database table: a rule gone, a noun or an alternative gone, a comment no
# longer a gap, a construct or a client gone.
expect_caught db-fixtures-name-known-rules 'the TRUNCATE rule is gone' \
  "$db" $'guard_rule truncate deny "truncate${name_end}"\n' ''

expect_caught db-rule-drop-table-fires 'the table noun of the DROP rule matches nothing' \
  "$db" 'guard_rule drop-table deny "drop${gap}table${name_end}"' \
  'guard_rule drop-table deny "drop${gap}nosuchnoun${name_end}"'

expect_caught 'db-rule-drop-database-fires-3 db-rule-drop-database-fires-4' \
  'only whitespace may stand between two SQL keywords, not a comment' \
  "$db" "gap='([[:space:]]|/\\*[^*]*\\*/|--[^[:space:]]*[[:space:]])+'" "gap='[[:space:]]+'"

expect_caught db-rule-script-db-wipe-fires-3 'one of the wipe scripts is not listed' \
  "$db" 'db:(reset|drop|nuke|wipe|clear)' 'db:(reset|drop|nuke|clear)'

expect_caught db-rule-django-flush-fires-1 'one of the django commands is not listed' \
  "$db" '(flush|reset_db)' '(flush)'

expect_caught db-rule-client-construct-fires-2 'one database client is not listed' \
  "$db" "client_names='psql|pgcli|mysql|mycli|mariadb|" "client_names='psql|pgcli|mysql|mycli|"

expect_caught db-rule-client-construct-fires-8 'a # comment is no longer a construct' \
  "$db" "client_construct='([\$\`*?[{#]|--)'" "client_construct='([\$\`*?[{]|--)'"

expect_caught db-rule-client-construct-fires-6 'a -- option is no longer a construct' \
  "$db" "client_construct='([\$\`*?[{#]|--)'" "client_construct='([\$\`*?[{#])'"

expect_caught db-fixtures-name-known-rules \
  'the reversed order of a pair of shape rules is not registered' \
  "$guard" $'  guard_rule "$1-reversed" "$2" "$4.*$3"\n' ''

expect_caught db-rule-client-after-brace-fires-7 'a client straight after an opening brace is no longer noticed' \
  "$db" $'guard_rule client-after-brace ask "[{]${client}"\n' \
  $'guard_rule client-after-brace ask "[{] ${client}"\n'

# The ask gate: a client named where a command starts, on a line of the command.
expect_caught db-rule-client-construct-near-miss-2 'the shape rules apply whether or not a client runs' \
  "$guard" 'if [[ $tier == ask && $2 != open ]]; then' 'if [[ $tier == ask && $2 == never ]]; then'

expect_caught db-rule-client-construct-fires-13 'a client behind a runner and its words does not count' \
  "$db" '([[:space:]]+[^[:space:];&|]+){0,8}' '([[:space:]]+[^[:space:];&|]+){0,0}'

expect_caught db-rule-client-construct-fires-15 'a client in a loop body does not count' \
  "$db" "runner='((if|elif|while|until|do|then|else|" "runner='(("

expect_caught db-rule-client-construct-fires-14 'a client behind an assignment does not count' \
  "$db" '(([^[:space:]=;&|]+=[^[:space:];&|]*|[0-9]*[<>][^[:space:];&|]*)[[:space:]]+)*${runner}' '${runner}'

expect_caught db-rule-client-construct-fires-32 'a client run by its path does not count' \
  "$db" '${runner}([^[:space:];&|]*/)?(${client_names})' '${runner}(${client_names})'

expect_caught db-rule-client-construct-fires-33 'a client counts only first on a line, not after a separator' \
  "$db" 'guard_ask_gate="(^|[;&|(' 'guard_ask_gate="(^|[&|('

expect_caught db-ask-apostrophe-in-comment 'the gate reads the command as one line, so a client on a later line does not count' \
  "$guard" '<<<"${1,,}"' '<<<"$(tr "\n" " " <<<"${1,,}")"'

# The tier boundary, in the table and in the engine, in both directions.
expect_caught 'db-rule-client-after-brace-tier db-rule-client-after-brace-fires-0' \
  'a shape rule is registered as an exact rule, so it denies' \
  "$db" 'guard_rule client-after-brace ask' 'guard_rule client-after-brace deny'

expect_caught 'db-rule-dropdb-tier db-rule-dropdb-fires-0 db-deny-postgres-cli' \
  'an exact rule is registered as a shape rule, so it only asks' \
  "$db" 'guard_rule dropdb deny' 'guard_rule dropdb ask'

expect_caught db-ask-brace-split \
  'every ask decision is printed as deny' \
  "$guard" 'guard_emit ask "$guard_subject cannot tell' 'guard_emit deny "$guard_subject cannot tell'

expect_caught 'db-deny-prisma-reset sensitive-deny-remote-login-dir' \
  'every deny decision is printed as ask' \
  "$guard" 'guard_emit deny "$guard_subject denied this command.' 'guard_emit ask "$guard_subject denied this command.'

expect_caught db-ask-brace-split \
  'an ask carries no account of what looked unresolvable' \
  "$guard" 'What looked unresolvable: $guard_ask_why' 'Looked at: $guard_ask_why'

expect_caught db-rule-dropdb-reason-0 'a deny reason does not quote the command' \
  "$guard" $'Rule: ${verdict#deny }\nCommand: $command\n' $'Rule: ${verdict#deny }\n'

expect_caught db-rule-dropdb-reason-0 'a deny reason does not carry the override' \
  "$guard" $'$guard_advice\n\n$guard_override_advice"\n    ;;\n  *)' $'$guard_advice"\n    ;;\n  *)'

expect_caught db-rule-client-construct-reason-0 'an ask reason does not carry the advice' \
  "$guard" $'$guard_advice\n\nIf you are an agent' $'If you are an agent'

expect_caught db-matcher-error-quotes-command 'a matcher-failure reason does not quote the command' \
  "$guard" $'($verdict). A guard that cannot finish denies.\n\nCommand: $command\n' \
  $'($verdict). A guard that cannot finish denies.\n'

expect_caught db-unknown-tier-denies 'a rule with a tier that is neither deny nor ask is accepted and never matches' \
  "$guard" $'  *) return 1 ;;\n' ''

expect_caught db-deny-beats-ask \
  'an ask rule is tried before a deny rule, so ask wins over deny' \
  "$guard" 'for tier in deny ask; do' 'for tier in ask deny; do'

expect_caught 'db-rule-client-construct-alone-9 db-rule-shadow-has-fixture' \
  'a broader ask rule masks the rule under test' \
  "$db" $'guard_rule_both_orders client-construct ask' \
  $'guard_rule shadow ask "drop"\nguard_rule_both_orders client-construct ask'

expect_caught db-rule-unproven-has-fixture 'a rule with no fixture is added' \
  "$db" $'guard_rule truncate deny "truncate${name_end}"\n' \
  $'guard_rule truncate deny "truncate${name_end}"\nguard_rule unproven deny "unproven-thing"\n'

expect_caught db-rule-ids-unique 'two rules share an id' \
  "$db" $'guard_rule truncate deny "truncate${name_end}"\n' \
  $'guard_rule truncate deny "truncate${name_end}"\nguard_rule truncate deny "truncate-again"\n'

# The credential table.
expect_caught 'sensitive-fixtures-name-known-rules sensitive-deny-remote-login-dir' 'the SSH directory is not a protected name' \
  "$sensitive" $'guard_protect ssh \'[.]ssh\'\n' ''

expect_caught 'sensitive-rule-name-ssh-fires-1 sensitive-rule-name-ssh-fires-2' \
  'the SSH directory counts only when the path is rooted at the home directory' \
  "$sensitive" $'guard_protect ssh \'[.]ssh\'\n' \
  $'guard_protect ssh \'(~/|/users/[^/[:space:]]+/|/home/[^/[:space:]]+/)[.]ssh\'\n'

expect_caught 'sensitive-fixtures-name-known-rules sensitive-deny-dotenv' '.env is not a protected name' \
  "$sensitive" $'guard_protect dotenv \'[.]env\'\n' ''

expect_caught sensitive-rule-name-config-vault-fires-3 'one vault directory under .config is not listed' \
  "$sensitive" "(1password|op|keeper|ksm|ghtkn)'" "(1password|op|keeper|ghtkn)'"

expect_caught sensitive-rule-name-dot-vault-fires-1 'one vault dot-directory is not listed' \
  "$sensitive" "'[.](1password|keeper|ghtkn)'" "'[.](1password|ghtkn)'"

expect_caught 'sensitive-fixtures-name-known-rules sensitive-deny-agent-login' 'the agent login file is not protected' \
  "$sensitive" $'guard_protect claude-credentials \'[.]claude/[.]credentials[.]json\'\n' ''

# The tier boundary on the credential side.
expect_caught 'sensitive-rule-name-atuin-tier sensitive-rule-name-atuin-fires-0' \
  'an exact rule is registered as a shape rule, so it only asks' \
  "$sensitive" "guard_rule \"name-\$1\" deny" "guard_rule \"name-\$1\" ask"

# The exemptions.
expect_caught sensitive-pass-dotenv-template 'no token is exempt, so the committed templates are denied too' \
  "$sensitive" $'  \'.env.example\'\n  \'.env.sample\'\n  \'.env.template\'\n' ''

expect_caught sensitive-pass-dotenv-sample 'the sample template is not exempt' \
  "$sensitive" $'  \'.env.sample\'\n' ''

expect_caught 'sensitive-deny-dotenv-unlisted-suffix sensitive-deny-dotenv-custom-suffix' \
  'two more .env suffixes are exempt' \
  "$sensitive" $'  \'.env.template\'\n' $'  \'.env.template\'\n  \'.env.ci\'\n  \'.env.docker\'\n'

expect_caught 'sensitive-deny-dotenv-template-lookalike sensitive-pass-dotenv-template-arg' \
  'an exempt token may run into a longer name and still be removed' \
  "$guard" '([^[:alnum:]_.-]|$)"' '([^[:space:]]|$)"'

expect_caught sensitive-pass-dotenv-template-twice 'only the first exempt token in a command is removed' \
  "$guard" $'    while [[ $text =~ $pattern ]]; do\n      text=${text/"${BASH_REMATCH[0]}"/"${BASH_REMATCH[1]}${BASH_REMATCH[2]}"}\n    done\n' \
  $'    if [[ $text =~ $pattern ]]; then\n      text=${text/"${BASH_REMATCH[0]}"/"${BASH_REMATCH[1]}${BASH_REMATCH[2]}"}\n    fi\n'

# The engine.
expect_caught 'db-matcher-error-denies db-matcher-error-in-ask-rule-denies' 'a matcher that errors reads as "no match"' \
  "$guard" $'      *)\n        printf \'error %s grep-exit-%s\' "${guard_rule_ids[index]}" "$rc"\n        return 0\n        ;;\n' \
  $'      *) ;;\n'

expect_caught db-internal-error-denies 'errexit is not inherited by the classification' \
  "$guard" $'shopt -s inherit_errexit\n' ''

expect_caught db-internal-error-denies 'nothing denies when the guard aborts' \
  "$guard" $'trap \'guard_on_exit\' EXIT\n' ''

expect_caught 'no-allow-decision db-deny-prisma-reset' 'the guard prints allow instead of its decision' \
  "$guard" 'permissionDecision: $decision,' 'permissionDecision: "allow",'

expect_caught 'db-deny-prisma-reset sensitive-deny-remote-login-dir db-ask-brace-split' \
  'the decision names the wrong hook event, which Claude Code would ignore' \
  "$guard" 'hookEventName: "PreToolUse",' 'hookEventName: "PostToolUse",'

expect_caught 'db-malformed-no-command db-malformed-null-command sensitive-malformed-no-command' \
  'input without a command string reads as an empty command instead of denying' \
  "$guard" \
  $'\'if (.tool_input.command | type) == "string" then .tool_input.command else error("no Bash command") end\'' \
  $'\'.tool_input.command // ""\''

expect_caught db-deny-quote-split 'double-quote concatenation is no longer removed before matching' \
  "$guard" $'  text=${text//\\"/}\n' ''

expect_caught sensitive-deny-single-quote-split 'single-quote concatenation is no longer removed before matching' \
  "$guard" $'  text=${text//\\\'/}\n' ''

expect_caught sensitive-deny-backslash-split 'a backslash is no longer removed before matching' \
  "$guard" $'  text=${text//\\\\/}\n' ''

expect_caught 'db-deny-sql-wipe-uppercase db-deny-sql-drop-db' \
  'the command is matched without lowercasing it' \
  "$guard" $'  printf \'%s\' "$text" | tr \'[:upper:]\' \'[:lower:]\'\n' \
  $'  printf \'%s\' "$text"\n'

expect_caught db-deny-multiline-no-indent 'newlines are left in place, so grep matches one line at a time' \
  "$guard" $'  text=${text//$\'\\n\'/$3}\n' ''

# A rule that reaches past its target, and the edges of a pattern: each is
# proved by a near miss or by a fixture that sits at a punctuation edge.
expect_caught 'db-rule-truncate-near-miss-0:' 'a verb that continues into a longer word is still the verb' \
  "$db" $'guard_rule truncate deny "truncate${name_end}"\n' $'guard_rule truncate deny "truncate"\n'

expect_caught 'db-ordinary-1: db-rule-truncate-near-miss-1:' 'an unrelated command is denied beside the verb' \
  "$db" $'guard_rule truncate deny "truncate${name_end}"\n' $'guard_rule truncate deny "(truncate|git)${name_end}"\n'

expect_caught 'sensitive-rule-name-codex-auth-near-miss-0:' 'the dot in the auth file name matches any character' \
  "$sensitive" "'[.]codex/auth[.]json'" "'[.]codex/auth.json'"

expect_caught 'db-rule-script-db-wipe-fires-5: db-rule-prisma-migrate-reset-fires-2:' 'a name ends only at a space, not at a semicolon' \
  "$db" "name_end='([^[:alnum:]_]|\$)'" "name_end='([[:space:]]|\$)'"

expect_caught 'db-rule-dropdb-fires-2:' 'the wipe binary counts only after a space, not after a slash' \
  "$db" '(^|[^[:alnum:]_])dropdb' '(^|[[:space:]])dropdb'

expect_caught 'db-rule-script-db-wipe-fires-6:' 'a wipe script counts only after a space, not after a colon' \
  "$db" 'guard_rule script-db-wipe deny "db:(' 'guard_rule script-db-wipe deny "(^|[[:space:]])db:('

expect_caught 'sensitive-rule-name-ssh-fires-6:' 'a name counts only after a space or a slash, not after a colon' \
  "$guard" "guard_name_start='(^|[^[:alnum:]_-])'" "guard_name_start='(^|[^[:alnum:]_:-])'"

expect_caught 'sensitive-rule-name-dotenv-fires-7:' 'a name ends only at a slash, a dot or a space, not at a pipe' \
  "$sensitive" "name_end='([^[:alnum:]_-]|\$)'" "name_end='([/.[:space:]]|\$)'"

# The engine on input that repeats what it removes.
expect_caught 'db-deny-backslash-newline: sensitive-deny-backslash-newline:' 'a backslash and its newline are not removed as a pair' \
  "$guard" $'  text=${text//\\\\$\'\\n\'/$2}\n' ''

expect_caught 'db-deny-backslash-newline: sensitive-deny-backslash-newline:' 'only the first backslash and newline pair is removed' \
  "$guard" $'  text=${text//\\\\$\'\\n\'/$2}\n' $'  text=${text/\\\\$\'\\n\'/$2}\n'

expect_caught 'db-deny-single-quoted-backslash-newline: db-deny-heredoc-backslash-newline: db-deny-comment-backslash-newline:' \
  'a backslash and its newline are never read as a space, which is what a single-quoted string or a quoted heredoc holds' \
  "$guard" 'readings=(0 1)' 'readings=(0)'

expect_caught 'db-deny-backslash-newline: sensitive-deny-backslash-newline:' \
  'a backslash and its newline are only ever read as a space, which is not what the shell does outside quotes' \
  "$guard" 'readings=(0 1)' 'readings=(1)'

expect_caught 'db-deny-backslash-newline: sensitive-deny-backslash-newline:' \
  'the later reading of a command replaces the stricter one' \
  "$guard" $'    if (($(guard_rank "$verdict") > $(guard_rank "$strictest"))); then\n' $'    if (($(guard_rank "$verdict") >= 0)); then\n'

expect_caught 'db-deny-ask-beside-backslash-newline:' 'an ask outranks a deny when the two readings differ' \
  "$guard" $'  ask*) printf 1 ;;\n' $'  ask*) printf 5 ;;\n'

expect_caught 'sensitive-deny-double-backslash:' 'only the first backslash is removed' \
  "$guard" $'  text=${text//\\\\/}\n' $'  text=${text/\\\\/}\n'

expect_caught 'db-deny-double-newline:' 'only the first newline is flattened' \
  "$guard" $'  text=${text//$\'\\n\'/$3}\n' $'  text=${text/$\'\\n\'/$3}\n'

expect_caught 'sensitive-deny-template-slash:' 'the dot of an exempt token matches any character' \
  "$guard" '${token//./[.]}' '${token}'

expect_caught 'sensitive-deny-template-then-dot:' 'an exempt token may run into a dot and still be removed' \
  "$guard" '([^[:alnum:]_.-]|$)"' '([^[:alnum:]_-]|$)"'

expect_caught 'sensitive-deny-template-then-other-name:' 'an exempt token takes the characters around it with it' \
  "$guard" 'text=${text/"${BASH_REMATCH[0]}"/"${BASH_REMATCH[1]}${BASH_REMATCH[2]}"}' 'text=${text/"${BASH_REMATCH[0]}"/}'

expect_caught 'sensitive-deny-template-then-quote:' 'the exempt tokens are removed before the quotes are' \
  "$guard" $'    scan=$(guard_normalize "$1" "${pair_becomes[reading]}" \' \')\n    scan=$(guard_drop_exempt_tokens "$scan")\n' \
  $'    scan=$(guard_drop_exempt_tokens "$1")\n    scan=$(guard_normalize "$scan" "${pair_becomes[reading]}" \' \')\n'

# Where the ask gate is open, a brace also fires client-construct first, so no
# near miss can show this mutant; it masks client-construct-reversed instead.
expect_caught 'db-rule-client-construct-reversed-alone-6:' 'a client anywhere after an opening brace counts, not only straight after it' \
  "$db" $'guard_rule client-after-brace ask "[{]${client}"\n' $'guard_rule client-after-brace ask "[{].*${client}"\n'

expect_caught 'db-rule-drop-database-fires-11:' 'a line comment between two SQL keywords holds letters only, no hyphen' \
  "$db" "--[^[:space:]]*[[:space:]])+'" "--[[:alnum:]]*[[:space:]])+'"

expect_caught 'db-rule-drop-database-fires-12:' 'a block comment between two SQL keywords holds no space' \
  "$db" '/\*[^*]*\*/' '/\*[^*[:space:]]*\*/'

expect_caught 'db-rule-knex-rollback-all-fires-1:' 'the knex command and its task are adjacent words' \
  "$db" 'knex[[:space:]].*migrate:rollback' 'knex[[:space:]]migrate:rollback'

expect_caught 'sensitive-rule-name-dotenv-fires-6:' 'one more .env suffix is exempt' \
  "$sensitive" $'  \'.env.template\'\n' $'  \'.env.template\'\n  \'.env.local\'\n'

# The checks that demand the proofs above.
expect_caught 'db-rule-unproven-has-near-miss' 'a rule with no near miss and no reason is added' \
  "$db" $'guard_rule truncate deny "truncate${name_end}"\n' \
  $'guard_rule truncate deny "truncate${name_end}"\nguard_rule unproven deny "unproven-thing"\n'

expect_caught 'db-rule-unbounded-has-boundary' 'a rule with a boundary class and no boundary fixture is added' \
  "$db" $'guard_rule truncate deny "truncate${name_end}"\n' \
  $'guard_rule truncate deny "truncate${name_end}"\nguard_rule unbounded deny "(^|[^[:alnum:]_])unbounded"\n'

# The build.
expect_caught 'db-pass-list-files sensitive-pass-read-readme' \
  "jq is resolved from the caller's PATH instead of the store" \
  nix/agents.nix \
  $'      runtimeInputs = [\n        pkgs.jq\n        pkgs.coreutils\n        pkgs.gnugrep\n      ];\n      inheritPath = false;\n' \
  $'      runtimeInputs = [\n        pkgs.coreutils\n        pkgs.gnugrep\n      ];\n      inheritPath = true;\n'

mutate_finish
