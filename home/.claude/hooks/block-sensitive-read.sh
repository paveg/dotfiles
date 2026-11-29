# The credential-read guard of docs/adr/0007-agent-guardrails.md, under a name
# that AGENTS.md allows a tracked file to carry. lib/guard.sh runs it and holds
# the tier contract.

guard_subject='The sensitive-read guard'

guard_ask_why='a hidden file or directory name next to a shell expansion, so the path that is read may be built at run time where no matcher can read it'

guard_advice='These paths hold credentials, cluster access, or shell history that must not reach an agent transcript. Take the value from its vault at run time instead: op run with an env file of op:// references that is not itself a protected name (a committed template such as .env.example, or config/local.env), ksm exec, or ghtkn exec.'

name_end='([^[:alnum:]_-]|$)'

# The literal names a protected ERE stands for, appended to guard_literal_names.
# The table writes a dot as `[.]` and may hold plain `(a|b)` groups; anything
# else is refused, which aborts the guard into a deny, so a name the prefix
# rules below cannot follow is never left out of them.
guard_literal_names=()
guard_literals() { # <ERE>
  local ere=${1//'[.]'/.} head tail alternative
  local -a alternatives
  if [[ $ere =~ ^([^()]*)[(]([^()]*)[)](.*)$ ]]; then
    head=${BASH_REMATCH[1]} tail=${BASH_REMATCH[3]}
    IFS='|' read -ra alternatives <<<"${BASH_REMATCH[2]}"
    for alternative in "${alternatives[@]}"; do
      guard_literals "$head$alternative$tail"
    done
  elif [[ $ere =~ ^[[:alnum:]./_-]+$ ]]; then
    guard_literal_names+=("$ere")
  else
    return 1
  fi
}

# The ERE for every prefix of <text> that keeps its first character:
# `ssh` becomes `s(s(h)?)?`, so a dot before it gives `.s`, `.ss` and `.ssh`
# but never a bare dot. Built without a subshell, since the table is built on
# every call.
guard_prefix_ere=
guard_prefixes() { # <text>
  local text=$1 index char closing=
  guard_prefix_ere=
  for ((index = 0; index < ${#text}; index++)); do
    char=${text:index:1}
    if [[ $char == . ]]; then char='[.]'; fi
    if ((index == 0)); then
      guard_prefix_ere=$char
    else
      guard_prefix_ere+="($char"
      closing+=')?'
    fi
  done
  guard_prefix_ere+=$closing
}

# Where a dot inside a protected name can begin the text a command holds
# literally. A dot that starts the name or a segment of it (`.ssh`,
# `.credentials.json` of `.claude/.credentials.json`) can begin a word of its
# own, after a slash, a space or a variable. One inside a segment (`.json` of
# `auth.json`) can only follow what an expansion supplies.
protected_starts=
protected_tails=
guard_add_prefixes() { # <literal name>
  local name=$1 index alternative
  for ((index = 0; index < ${#name}; index++)); do
    if [[ ${name:index:1} != . ]]; then continue; fi
    guard_prefixes "${name:index+1}"
    alternative="[.]$guard_prefix_ere"
    if ((index == 0)) || [[ ${name:index-1:1} == / ]]; then
      if [[ "|$protected_starts|" != *"|$alternative|"* ]]; then
        protected_starts+="${protected_starts:+|}$alternative"
      fi
    elif [[ "|$protected_tails|" != *"|$alternative|"* ]]; then
      protected_tails+="${protected_tails:+|}$alternative"
    fi
  done
}

# A name counts wherever it stands as a path segment, because no regex can
# require a path to be home-rooted: `~user/.ssh`, `//Users/x/.ssh` and
# `./../.ssh` all reach the same files. This repository's own tracked copies,
# home/.ssh/config and home/.config/ghtkn/, are therefore denied in Bash too;
# the Read tool reaches them, and the deny reason names the override.
glued_names=
guard_protect() { # <id> <ERE for the name>
  local name
  guard_rule "name-$1" deny "${guard_name_start}$2${name_end}"
  # A name that holds a dot-prefixed segment of its own is already asked about
  # by the fragment rule, so a glued variable before it needs no rule.
  if [[ $2 == '[.]'* && $2 != *'/[.]'* ]]; then
    glued_names+="${glued_names:+|}$2"
  fi
  guard_literal_names=()
  guard_literals "$2"
  for name in "${guard_literal_names[@]}"; do
    guard_add_prefixes "$name"
  done
}

guard_protect ssh '[.]ssh'
guard_protect aws '[.]aws'
guard_protect kube '[.]kube'
guard_protect kubeconfig 'kubeconfig'
guard_protect gcloud '[.]config/gcloud'
guard_protect config-vault '[.]config/(1password|op|keeper|ksm|ghtkn)'
guard_protect dot-vault '[.](1password|keeper|ghtkn)'
guard_protect share-vault '[.]local/share/(ghtkn|atuin)'
guard_protect atuin '[.]atuin'
guard_protect claude-credentials '[.]claude/[.]credentials[.]json'
guard_protect codex-auth '[.]codex/auth[.]json'
guard_protect dotenv '[.]env'

# Shape rules. A command with a dot-word that could begin a protected name, and
# an expansion, in either order and anywhere: the rest of the name may be what
# the expansion supplies (`~/.ss*`, `x=.ss; cat ~/${x}h`, `cat $(echo ~/.s)sh`).
# The dot-word is read up to the first character that is not part of a plain
# name, an expansion or a separator, and it counts when that much is a prefix of
# a protected name (`.ss`, `.config/`, `.claude/.cred`), so `.github/`,
# `.claude/hooks/`, `*.jsonl` and a jq `.name` do not. Every prefix comes from
# the guard_protect table above, so a name added there is covered here. A dot
# with no name character after it is a regex or a glob of its own
# (`rg 'import .* from'`, `*.{ts,tsx}`, `ls ../*`), except directly after a
# slash, where it is the start of a hidden name. A dot-word that no prefix
# matches can still be rewritten at run time (`${x/z/s}`, `$(tr …)`); so can a
# word with no dot at all, which no rule here reads (ADR 0007). The cost, a
# glob after a protected parent (`ls ~/.config/*`), is measured in
# docs/verification.md.
: "${protected_starts:?}" "${protected_tails:?}"
protected_start="(${protected_starts})"
protected_tail="(${protected_tails})"
dot_word_end='[^[:alnum:]_./-]'
dot_word_stop="(${dot_word_end}|\$)"
# An unbraced variable glued before the dot (`~/$x.ss*`) starts a word as well.
fragment_start="(${guard_name_start}|[$][[:alnum:]_]+)"
# The dot-word may end on the expansion itself (`.ss*`), where the one
# character cannot be both the end of the word and the expansion after it; and
# it may start straight after the expansion (`{.ss,x}h`), likewise.
guard_rule fragment-expansion ask "${fragment_start}${protected_start}(${dot_word_end}.*)?${guard_expansion}"
guard_rule fragment-expansion-reversed ask "${guard_expansion}(.*[^[:alnum:]_-])?${protected_start}${dot_word_stop}"
# The rest of a segment, straight after the end of an expansion that may supply
# the segment's start (`${x}.json`, `$(…).json`).
guard_rule tail-after-expansion ask "[\$}\`)]${protected_tail}${dot_word_stop}"
guard_rule slash-dot-expansion ask "/[.]${guard_expansion}"

# A word that starts with a dot and an expansion is a hidden name whatever
# directory it is read from, so a `cd` home needs no rule of its own
# (`cd ~ && cat .{ssh,aws}/x`, `cd; cat .{ssh,aws}/x`, `pushd "$HOME" && ...`).
# `*` and `[` stay out of the class: `.*` and `.[` start a regex or a jq filter
# far more often than a glob (`rg 'import .* from'`, `jq '.[0]'`).
word_dot_expansion='[{$`?]'
guard_rule word-dot-expansion ask "(^|[[:space:];&|<>={,])[.]${word_dot_expansion}"

# zsh, the shell of the Bash tool on the Macs, globs with parentheses too
# (`~/.s(s)h`). `(` in the expansion class would ask about every `fix(scope)`
# commit message that names a dot-file, so only a parenthesis inside a dot-word
# counts.
guard_rule dot-paren-glob ask "${guard_name_start}[.][[:alnum:]_-]*[(]"

# `.*` and `.[` are left out of the word rule, but after a move home they can
# only be a read of the hidden names there (`cd ~ && cat .*/credentials`,
# `cd; cat .[s]sh/id`). A bare `cd` or `pushd` goes home too. A regex after a
# move home (`cd ~ && rg 'a .* b'`) is asked about as well.
home_cd='(cd|pushd)([[:space:]]+-[[:alnum:]-]*)*[[:space:]]+(~|[$][{]?home[}]?)/?([^[:alnum:]_/-]|$)'
bare_cd="${guard_name_start}(cd|pushd)[[:space:]]*([;&|]|\$)"
guard_rule home-dot-glob ask "(${home_cd}|${bare_cd}).*[[:space:];&|<>={,][.][*[]"

# An unbraced variable runs into the name that follows it (`~/$x.ssh`), so the
# character before the dot is a name character and no name rule sees a name.
guard_rule glued-variable-name ask "[$][[:alnum:]_]+(${glued_names})"

guard_rule kubeconfig-expansion ask "${guard_name_start}kubeconfig.*${guard_expansion}"
guard_rule kubeconfig-expansion-reversed ask "${guard_expansion}(.*[^[:alnum:]_-])?kubeconfig"

# Committed templates, exempt where the token stands alone.
guard_exempt_tokens=(
  '.env.example'
  '.env.sample'
  '.env.template'
)
