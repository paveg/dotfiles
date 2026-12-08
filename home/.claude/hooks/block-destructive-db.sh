# The destructive-database guard of docs/adr/0007-agent-guardrails.md.
# lib/guard.sh runs it and holds the tier contract.

guard_subject='The destructive-database guard'

guard_ask_why='a database client run in a command that also holds a shell expansion, a comment, or a double-dash option, so the statement that reaches the database may be assembled or hidden where no matcher can read it'

guard_advice='These operations wipe data unconditionally, and a test-environment marker does not prove which datasource the client reaches. A transient schema error is environment noise, not a reason to reset: report the failing command instead.'

# Lowercase ERE, matched against a quote-stripped and newline-flattened copy of
# the command, so that token concatenation cannot hide an operation. A runner-to
# -task span may cross a control operator: a pause for review costs less than a
# shell parser. \b is in neither bash nor POSIX ERE, so a name ends with
# ([^[:alnum:]_]|$). `truncate` on its own also matches coreutils' truncate and
# the word in any argument; the over-match is the cheaper side of the trade.
name_end='([^[:alnum:]_]|$)'

# What may stand between two SQL keywords: whitespace, a block comment, or a
# line comment, which the normalizer has already turned into one line.
gap='([[:space:]]|/\*[^*]*\*/|--[^[:space:]]*[[:space:]])+'

# Exact rules: a literal command, written as the tool spells it.
guard_rule prisma-migrate-reset deny "prisma[[:space:]].*migrate[[:space:]]+reset${name_end}"
guard_rule prisma-push-force-reset deny "prisma[[:space:]].*db[[:space:]]+push[[:space:]].*--force-reset${name_end}"
guard_rule drizzle-push-force deny "drizzle-kit[[:space:]].*push[[:space:]].*--force${name_end}"
guard_rule rails-db-setup deny "(rails|rake)[[:space:]].*db:(setup|schema:load)${name_end}"
guard_rule django-flush deny "manage\\.py[[:space:]].*(flush|reset_db)${name_end}"
guard_rule sequelize-undo-all deny "sequelize[[:space:]].*db:migrate:undo:all${name_end}"
guard_rule typeorm-schema-drop deny "typeorm[[:space:]].*schema:drop${name_end}"
guard_rule knex-rollback-all deny "knex[[:space:]].*migrate:rollback[[:space:]].*--all${name_end}"
guard_rule script-db-wipe deny "db:(reset|drop|nuke|wipe|clear)${name_end}"
guard_rule dropdb deny "(^|[^[:alnum:]_])dropdb${name_end}"
guard_rule mysqladmin-drop deny "mysqladmin[[:space:]](.*[[:space:]])?drop${name_end}"
guard_rule drop-database deny "drop${gap}database${name_end}"
guard_rule drop-schema deny "drop${gap}schema${name_end}"
guard_rule drop-table deny "drop${gap}table${name_end}"
guard_rule truncate deny "truncate${name_end}"

# Shape rules. The verb need not survive for the command to reach a database:
# it can be built by an expansion (`echo {DROP,DATABASE} x | psql`), arrive in a
# variable (`psql -c "$SQL"`), or hide behind a comment (`--`, or MySQL's `#`,
# which the flattened newline leaves running to the end of the command). Each
# of these reaches a database only through a client, so the shape rules apply
# only when a line of the command names a client where a command starts: first
# on the line, after a separator, a parenthesis, `$(`, a backtick, a quote or
# `=`, behind any assignments and redirections, a path, and a control word or a
# runner with up to eight of its words (`if psql`, `do psql`, `sudo -u postgres
# psql`, `docker compose exec -T db psql`). A name in a path, an argument or a
# search term (`database/mysql/conn.go`, `cimg/mysql:8.0`, `grep -n mysql`) is
# not there. Known limitations (ADR 0007): a client name in quotes or split by
# them (`"psql"`, `p''sql`), one named only by a variable set elsewhere, a
# runner not in the list, more than eight runner words, or a client not in the
# list passes; a prose line that starts with a client's name, a table row in a
# heredoc (`| MySQL |`), or a separator inside a quoted message (`-m "ci; mysql
# …"`) still opens the gate. With no client run, a construct reaches no
# database: a script that
# builds a statement and opens the connection itself passes, as it did when
# its own name was the whole command. With a client run, an ordinary `select *`
# and any `--flag` on it are still asked about; measured in
# docs/verification.md.
client_names='psql|pgcli|mysql|mycli|mariadb|sqlite3|litecli|usql|duckdb|sqlcmd|clickhouse|prisma|drizzle-kit|pg_restore'
client="(${client_names}|db:)"
runner='((if|elif|while|until|do|then|else|which|sudo|exec|xargs|env|time|timeout|nice|nohup|command|eval|ssh|npx|bunx|npm|pnpm|yarn|bun|bundle|uv|mise|direnv|nix|docker|podman|kubectl|bash|sh|zsh)([[:space:]]+[^[:space:];&|]+){0,8}[[:space:]]+)?'
guard_ask_gate="(^|[;&|()\`{!\"'=\\])[[:space:]]*(([^[:space:]=;&|]+=[^[:space:];&|]*|[0-9]*[<>][^[:space:];&|]*)[[:space:]]+)*${runner}([^[:space:];&|]*/)?(${client_names})[[:alnum:]_-]*([[:space:];&|)<>,}]|$)|(^|[[:space:]{])db:[^[:space:]]"
client_construct='([$`*?[{#]|--)'
guard_rule_both_orders client-construct ask "${guard_name_start}${client}" "$client_construct"
# A brace list can open on the client (`pnpm run {db:res,x}et`), where the one
# character cannot be both the construct and the character before the client.
guard_rule client-after-brace ask "[{]${client}"
