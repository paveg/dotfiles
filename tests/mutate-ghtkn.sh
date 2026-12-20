#!/usr/bin/env bash
# Break one condition of the gh wrapper, the render step or the personal
# template at a time and require the checks in tests/ghtkn.sh that cover it to
# fail. A surviving mutant means those checks prove nothing. The builds use
# Nix's own bash and coreutils, so the mutants run on Linux alone.
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)

# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

copied=(flake.nix flake.lock nix home)
run_mutant() { # <dir> <check>... <file> <old> <new>
  local dir=$1 checks=$2 file=$3 old=$4 new=$5 entry out
  for entry in "${copied[@]}"; do
    cp -R "$repo_dir/$entry" "$dir/$entry"
  done
  mutate_apply "$dir/$file" "$old" "$new" || return
  out=$("$repo_dir/tests/ghtkn.sh" "$dir" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

expect_caught() { # <check>... <description> <file> <old> <new>
  mutant "$2" run_mutant "$1" "$3" "$4" "$5"
}

mutate_inputs "${copied[@]}" tests/ghtkn.sh tests/gh-user.sh tests/mutate-ghtkn.sh tests/lib/
mutate_baseline 'the files as committed' "$repo_dir/tests/ghtkn.sh"

wrapper=nix/gh.sh
expect_caught 'pass-gh-token pass-gh-token-skips-ghtkn' 'the wrapper ignores GH_TOKEN' \
  "$wrapper" 'caller_token=${GH_TOKEN-}${GITHUB_TOKEN-}' 'caller_token=${GITHUB_TOKEN-}'

expect_caught 'pass-github-token pass-github-token-skips-ghtkn' 'the wrapper ignores GITHUB_TOKEN' \
  "$wrapper" 'caller_token=${GH_TOKEN-}${GITHUB_TOKEN-}' 'caller_token=${GH_TOKEN-}'

expect_caught blank-token-asks-ghtkn 'a blank GITHUB_TOKEN stays set and counts as a token' \
  "$wrapper" $'[[ -n ${blank//[[:space:]]/} ]] || unset GITHUB_TOKEN\n' ''

expect_caught blank-gh-token-yields-github-token 'a blank GH_TOKEN stays set beside a real GITHUB_TOKEN' \
  "$wrapper" $'[[ -n ${blank//[[:space:]]/} ]] || unset GH_TOKEN\n' ''

expect_caught empty-first-argument-asks-ghtkn 'an empty first argument counts as no argument' \
  "$wrapper" '- | -h |' "'' | - | -h |"

expect_caught 'blank-token-asks-ghtkn blank-gh-token-yields-github-token' 'a whitespace-only token counts as a token' \
  "$wrapper" $'[[ -n ${blank//[[:space:]]/} ]] || unset GH_TOKEN' $'[[ -n $blank ]] || unset GH_TOKEN'

expect_caught 'token-free-no-argument token-free--h token-free---help token-free-help token-free---version
  token-free-version token-free-completion token-free-__complete token-free-__completeNoDesc token-free-config
  token-free-alias zsh-completes-without-token' 'what needs no token still waits for ghtkn' \
  "$wrapper" $'  exec "$gh" "$@"\n  ;;' $'  :\n  ;;'

expect_caught 'token-free-__complete zsh-completes-without-token' 'shell completion asks ghtkn, so zsh offers nothing while the agent is locked' \
  "$wrapper" ' __complete |' ''

expect_caught token-free---version 'gh --version asks ghtkn' \
  "$wrapper" ' --version |' ''

expect_caught extension-asks-ghtkn 'extensions run with no token' \
  "$wrapper" '| alias)' '| alias | extension)'

expect_caught app-without-newline 'a gh-app with no trailing newline names no app' \
  "$wrapper" '    read -r app || :' '    read -r app || app='

expect_caught owner-from-short-repo-flag 'the wrapper ignores -R' \
  "$wrapper" '  -R | --repo)' '  --repo)'

expect_caught owner-from-long-repo-flag 'the wrapper ignores --repo=' \
  "$wrapper" '  --repo=*)' '  --repo=ignored)'

expect_caught owner-from-gh-repo 'the wrapper ignores GH_REPO' \
  "$wrapper" $'[[ -n $repo ]] || repo=${GH_REPO-}\n' ''

expect_caught owner-from-origin 'the wrapper ignores the origin remote' \
  "$wrapper" $'[[ -n $repo ]] || repo=$(git remote get-url origin 2>/dev/null) || repo=\n' ''

expect_caught repo-flag-before-origin 'the origin remote wins over --repo' \
  "$wrapper" '[[ -n $repo ]] || repo=$(git remote' 'repo=$(git remote'

expect_caught owner-from-origin 'an scp-style remote yields no owner' \
  "$wrapper" 'owner=${owner##*[/:]}' 'owner=${owner##*/}'

expect_caught 'owner-from-short-repo-flag owner-from-origin' 'the repository name is read as the owner' \
  "$wrapper" 'owner=${repo%/*}' 'owner=$repo'

expect_caught owner-from-long-repo-flag 'owners are matched by case' \
  "$wrapper" '${for_owner,,} == "${owner,,}"' '$for_owner == "$owner"'

expect_caught 'owner-unknown-gets-default repo-flag-before-origin' 'any owner line wins, whatever the owner' \
  "$wrapper" '${for_owner,,} == "${owner,,}"' '-n $for_owner'

expect_caught owner-after-double-dash-ignored 'a --repo after the -- that ends gh'"'"'s flags still picks the app' \
  "$wrapper" $'  --) break ;;\n' ''

expect_caught ghtkn-args 'the wrapper hands ghtkn itself instead of the real gh' \
  "$wrapper" '-- "$gh" "$@" || status' '-- "$0" "$@" || status'

expect_caught 'ghtkn-token-reaches-gh ghtkn-args' 'the wrapper hands ghtkn a bare gh, which ghtkn looks up on PATH' \
  "$wrapper" '-- "$gh" "$@" || status' '-- gh "$@" || status'

expect_caught 'ghtkn-args app-from-xdg-config-home' 'the wrapper names no app, so ghtkn picks one' \
  "$wrapper" '-e "GH_TOKEN:$app"' '-e GH_TOKEN'

# Each mutant still has to pass the shellcheck that writeShellApplication runs,
# or the build fails before any check does.
expect_caught ghtkn-args 'the wrapper joins its arguments into one' \
  "$wrapper" '-- "$gh" "$@" || status' '-- "$gh" "$*" || status'

expect_caught no-token-unlock-hint 'the wrapper says nothing on 111' \
  "$wrapper" $'if ((status == 111)); then\n  echo' $'if ((status == 0)); then\n  echo'

expect_caught no-token-unlock-hint 'the hint leaves out --enable-refresh, so refresh tokens are dropped' \
  "$wrapper" "run 'ghtkn agent unlock --enable-refresh'" "run 'ghtkn agent unlock'"

expect_caught 'no-token-status other-status-kept' 'the wrapper turns every failure into 1' \
  "$wrapper" 'exit "$status"' 'exit $((status ? 1 : 0))'

expect_caught other-status-kept 'the hint follows every failure, not only 111' \
  "$wrapper" 'if ((status == 111)); then' 'if ((status != 0)); then'

expect_caught 'no-app-file no-app-file-skips-ghtkn empty-app-file empty-app-file-skips-ghtkn' \
  'the wrapper runs ghtkn with whatever gh-app gave, even nothing' \
  "$wrapper" $'if [[ -z $app ]]; then\n  echo "gh: $app_file names no ghtkn app" >&2\n  exit 1\nfi\n' ''

expect_caught app-from-xdg-config-home 'the wrapper reads gh-app from ~/.config whatever XDG_CONFIG_HOME says' \
  "$wrapper" 'app_file=${XDG_CONFIG_HOME:-$HOME/.config}/ghtkn/gh-app' 'app_file=$HOME/.config/ghtkn/gh-app'

expect_caught op-run-args 'a `*` line is read as an owner named `*`' \
  "$wrapper" "[[ \$for_owner == '*' ]]" "[[ \$for_owner == '+' ]]"

expect_caught owner-line-beats-any-owner 'a `*` line before an owner line wins over it' \
  "$wrapper" '[[ -n $any_owner ]] || any_owner=$for_app' 'chosen=$for_app && break'

expect_caught no-owner-ignores-any-owner 'a command with no owner gets the `*` line' \
  "$wrapper" '[[ -n $owner && -n $for_app ]] || continue' '[[ -n $for_app ]] || continue'

expect_caught 'op-run-args uses-reference:issue_close_4 uses-reference:pr_create' 'writes never reach op' \
  "$wrapper" '&& uses_app "$@"; then' '&& { uses_app "$@" || true; }; then'

expect_caught 'uses-app:pr_view_1 uses-app:issue_list uses-app:repo_clone_someone-else/x' 'no subcommand counts as a read' \
  "$wrapper" $'  view | list | status | diff | checks | watch | download | get | clone | checkout | field-list | item-list) return 0 ;;\n' ''

expect_caught 'uses-app:pr_status uses-app:pr_diff_1 uses-app:pr_checks_1' 'status, diff and checks count as writes' \
  "$wrapper" 'view | list | status | diff | checks | watch' 'view | list | watch'

expect_caught 'uses-app:run_watch_2 uses-app:run_download_2 uses-app:variable_get_X' 'watch, download and get count as writes' \
  "$wrapper" '| watch | download | get | clone' '| clone'

expect_caught 'uses-app:pr_checkout_1 uses-app:project_field-list_1 uses-app:project_item-list_1' \
  'checkout, field-list and item-list count as writes' \
  "$wrapper" '| clone | checkout | field-list | item-list)' '| clone)'

expect_caught 'uses-app:auth_token uses-app:auth_setup-git auth-token-gets-app' \
  'auth gets the reference, so gh auth token prints it' \
  "$wrapper" '  auth | search | status | browse) return 0 ;;' '  search | status | browse) return 0 ;;'

expect_caught 'uses-app:status_--org_x uses-app:browse_4 uses-app:search_issues_x' 'status, browse and search count as writes' \
  "$wrapper" '  auth | search | status | browse) return 0 ;;' '  auth) return 0 ;;'

expect_caught 'uses-app:issue_close_4_-h' '-h is not read as help' \
  "$wrapper" '[[ ($arg == -h || $arg == --help) && (' '[[ ($arg == --help) && ('

expect_caught uses-reference:issue_comment_4_-b_x_--_y_--help 'a --help after gh'"'"'s -- is read as help' \
  "$wrapper" $'    [[ $arg != -- ]] || break\n' ''

expect_caught 'uses-app:pr uses-app:issue' 'a command group with no subcommand counts as a write' \
  "$wrapper" $'| variable | workflow) return 0 ;;\n    esac\n    return 1' $'| variable | workflow) return 1 ;;\n    esac\n    return 1'

expect_caught 'uses-reference:closeit uses-reference:closeit_-R_someone-else/x' 'an alias with no subcommand counts as help' \
  "$wrapper" $'    esac\n    return 1\n  fi' $'    esac\n    return 0\n  fi'

expect_caught 'uses-reference:issue_comment_4_--body_-h uses-reference:issue_create_--title_--help_--body_x' \
  'a -h that is the value of a flag counts as help' \
  "$wrapper" '($prev != -* || $prev == -*=*)' '(-n $prev || $prev == -*=*)'

expect_caught 'uses-app:issue_comment_4_--body=x_-h' 'a flag written with = takes the -h after it as its value' \
  "$wrapper" '($prev != -* || $prev == -*=*)' '$prev != -*'

expect_caught 'uses-app:ext_list uses-app:extension_install_x' 'extension and ext count as writes' \
  "$wrapper" $'  extension | ext)\n    [[ $sub != exec ]]' $'  extension | ext)\n    false'

expect_caught 'uses-reference:extension_exec_foo uses-reference:ext_exec_foo' 'gh extension exec counts as a read' \
  "$wrapper" $'  extension | ext)\n    [[ $sub != exec ]]' $'  extension | ext)\n    true'

expect_caught 'uses-reference:issue_--title_view_create uses-reference:issue_-t_list_create' \
  'a flag before the subcommand hides that its value is taken for the subcommand' \
  "$wrapper" $'    elif [[ $arg != -R?* && $arg != --repo=* && $cmd != extension && $cmd != ext ]]; then\n      return 1\n' $'    elif false; then\n      :\n'

expect_caught 'uses-app:pr_-Rsomeone-else/x_view_1 uses-app:pr_--repo=someone-else/x_view_1' \
  'an attached -R before the subcommand counts as an unknown flag' \
  "$wrapper" '$arg != -R?* && $arg != --repo=* && $cmd' '$cmd'

expect_caught uses-reference:api_graphql_--input=q.json 'gh api --input=FILE leaves the GraphQL query unseen' \
  "$wrapper" '    --input=*) fields=1 from_file=1 ;;' '    --input=*) fields=1 ;;'

expect_caught 'owner-from-attached-repo-flag owner-from-repo-flag-with-equals' 'the wrapper ignores -RVALUE' \
  "$wrapper" $'  -R?*)\n    repo=${args[i]#-R}' $'  -R?*)\n    repo='

expect_caught owner-from-repo-flag-with-equals 'the = of -R=VALUE stays in the owner' \
  "$wrapper" $'    repo=${repo#=}\n' ''

expect_caught uses-reference:label_clone_cli/cli 'gh label clone counts as a read' \
  "$wrapper" '[[ "$cmd $sub" != "label clone" ]] || return 1' 'true'

expect_caught 'uses-app:pr_-R_someone-else/x_view_1' 'the value of -R is read as the subcommand' \
  "$wrapper" 'elif [[ $arg == -R || $arg == --repo ]]; then' 'elif false; then'

expect_caught 'uses-reference:api_-X_POST_repos/x/issues uses-reference:api_--method=PATCH_repos/x uses-reference:api_--method_PUT_repos/x' \
  'gh api reads whatever its method' \
  "$wrapper" '[[ ${method^^} == GET && -z $fields ]]' '[[ -n ${method^^} && -z $fields ]]'

expect_caught uses-app:api_-X_get_repos/x 'methods are matched by case' \
  "$wrapper" '[[ ${method^^} == GET && -z $fields ]]' '[[ $method == GET && -z $fields ]]'

expect_caught 'uses-reference:api_repos/x/issues_-f_title=x uses-reference:api_repos/x_-F_title=x uses-reference:api_repos/x_--field_title=x uses-reference:api_repos/x_--raw-field=title=x' \
  'gh api with a field counts as a read' \
  "$wrapper" '[[ ${method^^} == GET && -z $fields ]]' '[[ ${method^^} == GET && -z ${fields#1} ]]'

expect_caught 'uses-reference:api_repos/x_-iF_title=x uses-reference:api_repos/x_-if_title=x uses-reference:api_-iXPOST_x' \
  'only the first of several short flags in one argument is read' \
  "$wrapper" 'cluster=${arg#-}' 'cluster=${arg:1:1}'

expect_caught 'uses-reference:api_-XDELETE_x uses-reference:api_-iXPOST_x' 'a method joined to -X is dropped' \
  "$wrapper" 'method=${cluster#=}' 'method=GET'

expect_caught uses-reference:api_-q_graphql_-X_POST_repos/x 'the value of -q is read as the endpoint' \
  "$wrapper" '        X | f | F | H | p | q | t)' '        X | f | F)'

expect_caught 'uses-reference:api_graphql_-F_query=@q.graphql uses-reference:api_graphql_--input_q.json' \
  'a GraphQL query from a file or stdin counts as a read' \
  "$wrapper" '[[ -z $mutation && -z $from_file ]]' '[[ -z $mutation && -z ${from_file#1} ]]'

expect_caught 'uses-reference:api_graphql_-f_query=mutation{x} uses-reference:graphql-mutation-after-a-space uses-reference:api_graphql_--raw-field=query=mutation{x}' \
  'a GraphQL mutation counts as a read' \
  "$wrapper" '[[ -z $mutation && -z $from_file ]]' '[[ -z ${mutation#1} && -z $from_file ]]'

expect_caught uses-reference:api_graphql_-F_query=@q.graphql 'a field read from a file is not seen' \
  "$wrapper" $'    [[ $arg != *=@* ]] || from_file=1\n' ''

expect_caught 'uses-reference:api_graphql_--input_q.json uses-reference:api_repos/x_--input_body.json' \
  'gh api --input counts as a read' \
  "$wrapper" '    --input) fields=1 from_file=1 value=other ;;' '    --input) value=other ;;'

expect_caught reference-without-op 'the wrapper runs on with no op on PATH' \
  "$wrapper" $'  if ! command -v op >/dev/null; then\n' $'  if false; then\n'

expect_caught op-run-args 'op run masks gh'"'"'s output, so gh loses its terminal' \
  "$wrapper" 'op run --no-masking --' 'op run --'

expect_caught op-run-args 'op run gets no reference to resolve' \
  "$wrapper" 'GH_TOKEN=$app exec op run' 'exec op run'

expect_caught op-status-kept 'the status of op run is dropped' \
  "$wrapper" 'GH_TOKEN=$app exec op run --no-masking -- "$gh" "$@"' 'GH_TOKEN=$app op run --no-masking -- "$gh" "$@" || :; exit 0'

render=nix/ghtkn-render.sh
expect_caught 'render-signed-out render-changed-signed-out-keeps-file' 'the render writes while op is signed out' \
  "$render" $'"$op" whoami >/dev/null 2>&1 || skip "1Password is not signed in"\n' ''

expect_caught 'render-without-op render-signed-out' 'the render fails the switch where it should skip' \
  "$render" $'  echo "ghtkn-render: warning: $1, so $target is not rendered; the next switch tries again" >&2\n  exit 0' \
  $'  echo "ghtkn-render: warning: $1, so $target is not rendered; the next switch tries again" >&2\n  exit 1'

expect_caught 'render-unchanged-signed-in-calls-no-op render-unchanged-signed-out-calls-no-op' \
  'the render asks op even when nothing changed' \
  "$render" $'if [[ -f $target && ! -L $target && $(cat "$stamp" 2>/dev/null) == "$hash" ]]; then\n  chmod 600 "$target" || warn "$target could not be made private (mode 0600)"\n  exit 0\nfi\n' ''

expect_caught render-template-changed 'the render keeps any file it finds, whatever the template says' \
  "$render" '[[ -f $target && ! -L $target && $(cat "$stamp" 2>/dev/null) == "$hash" ]]' '[[ -f $target && ! -L $target ]]'

expect_caught render-missing-file 'the render trusts the stored hash when the file is gone' \
  "$render" '[[ -f $target && ! -L $target && $(cat "$stamp" 2>/dev/null) == "$hash" ]]' '[[ $(cat "$stamp" 2>/dev/null) == "$hash" ]]'

expect_caught render-unchanged-fixes-mode 'an unchanged file keeps a loosened mode' \
  "$render" $'  chmod 600 "$target" || warn "$target could not be made private (mode 0600)"\n' ''

expect_caught render-replaces-file-link 'the unchanged path follows a link, so chmod reaches the file it points at' \
  "$render" ' && ! -L $target && $(cat' ' && $(cat'

expect_caught 'render-refuses-directory render-refuses-link-to-directory' \
  'the render moves its file into a directory in the target'"'"'s place' \
  "$render" $'if [[ -e $target && ! -f $target ]]; then\n  skip "the target is not a regular file"\nfi\n' ''

expect_caught render-replaces-dangling-link 'the render refuses a dangling link it could replace' \
  "$render" '[[ -e $target && ! -f $target ]]' '[[ ( -L $target || -e $target ) && ! -f $target ]]'

# mktemp and the umask each keep the file 0600, so neither alone is a mutant of
# render-mode; the directories the render makes depend on the umask alone.
expect_caught render-umask-modes 'the render makes its directories with the caller'"'"'s umask' \
  "$render" $'umask 077\n' ''

expect_caught 'render-inject-failed-keeps-file render-signed-in' 'op inject writes over the file in place' \
  "$render" 'if ! "$op" inject <"$template" >"$tmp"; then' 'if ! "$op" inject <"$template" >"$target"; then'

expect_caught 'render-inject-failed-leaves-no-temp render-killed-by-INT render-killed-by-TERM render-killed-by-HUP' \
  'a failed or killed render leaves its temporary file behind' \
  "$render" $'trap \'[[ -z $tmp ]] || rm -f -- "$tmp"\' EXIT\n' ''

expect_caught render-retries-after-failure 'the hash moves on before inject succeeds, so a failure is never retried' \
  "$render" $'if ! "$op" inject <"$template" >"$tmp"; then\n' $'echo "$hash" >"$stamp"\nif ! "$op" inject <"$template" >"$tmp"; then\n'

expect_caught render-mkdir-failed 'a directory that cannot be made fails the switch' \
  "$render" ' || skip "the target'"'"'s directory could not be created"' ''

expect_caught render-mktemp-failed 'a temporary file that cannot be created fails the switch' \
  "$render" ' || skip "no temporary file could be created"' ''

expect_caught render-stamp-failed-warns 'a hash that cannot be stored fails the switch' \
  "$render" $' ||\n  warn "$target is rendered, but its hash could not be stored in $stamp, so the next switch renders it again"' ''

expect_caught render-replaces-stamp-link 'the hash is written through a link in its place' \
  "$render" '{ tmp=$(mktemp "$stamp.XXXXXX") && echo "$hash" >"$tmp" && mv -fT "$tmp" "$stamp"; }' '{ echo "$hash" >"$stamp"; }'

expect_caught render-stamp-failed-warns 'the hash is moved into a directory in its place' \
  "$render" 'mv -fT "$tmp" "$stamp"' 'mv -f "$tmp" "$stamp"'

expect_caught render-stamp-failed-warns 'a warning fails the switch' \
  "$render" $'  echo "ghtkn-render: warning: $1" >&2\n  exit 0' $'  echo "ghtkn-render: warning: $1" >&2\n  exit 1'

expect_caught 'render-signed-in render-template-changed' 'op gets the template as a path, which op.exe on wsl cannot open' \
  "$render" '"$op" inject <"$template" >"$tmp"' '"$op" inject --in-file "$template" >"$tmp"'

expect_caught template-client-ids-are-references 'the template holds a client ID itself' \
  home/.config/ghtkn/ghtkn.personal.yaml.tpl '"{{ op://Dotfiles/ghtkn/client_id }}"' 'Iv23liPLACEHOLDER'

expect_caught template-agent-backend 'the template leaves ghtkn on its default keyring backend' \
  home/.config/ghtkn/ghtkn.personal.yaml.tpl $'backend:\n  type: agent\n' ''

expect_caught template-has-gh-app 'gh-app.personal names an app the template does not define' \
  home/.config/ghtkn/gh-app.personal $'paveg/write\npaveg ' $'paveg/read\npaveg '

expect_caught template-has-owner-apps 'an owner line of gh-app.personal names an app the template does not define' \
  home/.config/ghtkn/gh-app.personal $'\npaveg paveg/write\n' $'\npaveg paveg/read\n'

mutate_finish
