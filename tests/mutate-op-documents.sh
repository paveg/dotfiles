#!/usr/bin/env bash
# Break one condition of the restore step, the store script or the manifest at
# a time and require the checks in tests/op-documents.sh that cover it to fail.
# A surviving mutant means those checks prove nothing. The builds use Nix's own
# bash and coreutils, so the mutants run on Linux alone.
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
  mkdir "$dir/scripts"
  cp "$repo_dir/scripts/op-documents-store.sh" "$dir/scripts/"
  mutate_apply "$dir/$file" "$old" "$new" || return
  out=$("$repo_dir/tests/op-documents.sh" "$dir" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

expect_caught() { # <check>... <description> <file> <old> <new>
  mutant "$2" run_mutant "$1" "$3" "$4" "$5"
}

mutate_inputs "${copied[@]}" scripts/op-documents-store.sh tests/op-documents.sh tests/mutate-op-documents.sh tests/lib/
mutate_baseline 'the files as committed' "$repo_dir/tests/op-documents.sh"

restore=nix/op-documents-restore.sh
store=scripts/op-documents-store.sh

expect_caught 'restore-existing-signed-in-calls-no-op restore-existing-file-untouched restore-existing-link-untouched' \
  'the restore writes over a target that exists' \
  "$restore" '  if [[ ! -e $home/$path ]]; then' '  if true; then'

expect_caught restore-dangling-link-replaced 'the restore counts a dangling link as a file that exists' \
  "$restore" '  if [[ ! -e $home/$path ]]; then' '  if [[ ! -e $home/$path && ! -L $home/$path ]]; then'

expect_caught 'restore-existing-signed-in-calls-no-op restore-existing-signed-out-calls-no-op' \
  'the restore asks op when no target is missing' \
  "$restore" $'if ((${#titles[@]} == 0)); then\n  exit 0\nfi\n' ''

expect_caught restore-without-op 'the restore does not look for op before using it' \
  "$restore" $'if ! command -v "$op" >/dev/null; then\n  warn "$op is not installed, so the missing files are not restored; the next switch tries again"\n  exit 0\nfi\n' ''

expect_caught restore-without-op 'a missing op fails the switch' \
  "$restore" $'is not installed, so the missing files are not restored; the next switch tries again"\n  exit 0' \
  $'is not installed, so the missing files are not restored; the next switch tries again"\n  exit 1'

expect_caught 'restore-signed-out' 'the restore does not ask whether 1Password is signed in' \
  "$restore" $'if ! "$op" whoami >/dev/null 2>&1; then\n  warn "1Password is not signed in, so the missing files are not restored; the next switch tries again"\n  exit 0\nfi\n' ''

expect_caught restore-signed-out 'being signed out fails the switch' \
  "$restore" $'1Password is not signed in, so the missing files are not restored; the next switch tries again"\n  exit 0' \
  $'1Password is not signed in, so the missing files are not restored; the next switch tries again"\n  exit 1'

expect_caught 'restore-writes-file restore-asks-op' 'op gets a path to write, which op.exe on wsl cannot open' \
  "$restore" '"$op" document get "$title" --vault "$vault" >"$tmp"' '"$op" document get "$title" --vault "$vault" --out-file "$tmp"'

expect_caught restore-asks-op 'the restore reads another vault' \
  "$restore" 'vault=Dotfiles' 'vault=Private'

expect_caught restore-silent-on-success 'the contents of a document reach the switch'"'"'s output' \
  "$restore" '"$op" document get "$title" --vault "$vault" >"$tmp"' '"$op" document get "$title" --vault "$vault" | tee "$tmp"'

# mktemp keeps the file 0600 and mkdir -p leaves the directory to the umask, so
# the umask alone makes the directories above the file private.
expect_caught 'restore-parent-mode restore-intermediate-modes' 'the restore makes its directories with the caller'"'"'s umask' \
  "$restore" $'# Every file and directory made below is its owner\'s alone.\numask 077\n' ''

expect_caught 'restore-killed-by-INT restore-killed-by-TERM restore-killed-by-HUP' \
  'a killed restore leaves its temporary file behind' \
  "$restore" $'trap \'[[ -z $tmp ]] || rm -f -- "$tmp"\' EXIT\n' ''

expect_caught 'restore-dangling-link-not-followed restore-get-failed-leaves-no-temp' 'op writes over the target in place' \
  "$restore" 'document get "$title" --vault "$vault" >"$tmp"' 'document get "$title" --vault "$vault" >"$target"'

expect_caught 'restore-keeps-target-made-meanwhile restore-same-path-keeps-first' 'the restore replaces a target that appeared since the check' \
  "$restore" 'ln -T -- "$tmp" "$target"' 'mv -fT -- "$tmp" "$target"'

expect_caught 'restore-meanwhile-names-title restore-same-path-names-second' 'the restore keeps a target that appeared without saying so' \
  "$restore" $'      warn "\'$title\' appeared while it was fetched, so the existing one is kept"\n' $'      :\n'

expect_caught restore-dangling-link-replaced 'the restore leaves a dangling link in the way' \
  "$restore" $'      rm -f -- "$target"\n' $'      :\n'

expect_caught restore-get-failed-leaves-no-temp 'a placed or failed file leaves its temporary file behind' \
  "$restore" $'  rm -f -- "$tmp"\n  tmp=\ndone' $'  tmp=\ndone'

expect_caught restore-get-failed-names-title 'a failed fetch says nothing' \
  "$restore" $'    warn "\'$title\' could not be fetched, so it is not restored"\n' ''

expect_caught restore-continues-after-failures 'a failed fetch stops the lines after it' \
  "$restore" $'    warn "\'$title\' could not be fetched, so it is not restored"\n' $'    warn "\'$title\' could not be fetched, so it is not restored"\n    break\n'

expect_caught 'restore-continues-after-failures restore-mkdir-failed-names-title' 'a directory that cannot be made fails the switch' \
  "$restore" $'mkdir -p "$(dirname "$target")" || {\n    warn "the directory of \'$title\' could not be created, so it is not restored"\n    continue\n  }' \
  'mkdir -p "$(dirname "$target")"'

expect_caught 'restore-continues-after-failures restore-mktemp-failed-names-title' 'a temporary file that cannot be created fails the switch' \
  "$restore" $'tmp=$(mktemp "$target.XXXXXX") || {\n    tmp=\n    warn "no temporary file could be created for \'$title\', so it is not restored"\n    continue\n  }' \
  'tmp=$(mktemp "$target.XXXXXX")'

expect_caught 'restore-refuses-bad-paths restore-refused-writes-nothing restore-refuses-absolute-names-title' \
  'the restore accepts an absolute path' \
  "$restore" '$path == /* || ' ''

expect_caught 'restore-refuses-bad-paths restore-refused-writes-nothing-above restore-refuses-parent-names-title restore-refuses-inner-parent-names-title' \
  'the restore accepts a path with ..' \
  "$restore" ' || $path == *..*' ''

expect_caught restore-refuses-empty-path-names-title 'the restore accepts a line with no path' \
  "$restore" '  if [[ -z $path || ' '  if [[ '

expect_caught restore-ignores-comments 'the restore reads a comment line as a title' \
  "$restore" $'  if [[ -z $title || $title == \'#\'* ]]; then' '  if [[ -z $title ]]; then'

expect_caught restore-silent-on-success 'the restore reads a blank line as a title' \
  "$restore" $'  if [[ -z $title || $title == \'#\'* ]]; then' $'  if [[ $title == \'#\'* ]]; then'

expect_caught restore-last-line-without-newline 'the restore drops a last line with no newline' \
  "$restore" ' || [[ -n $title ]]; do' '; do'

expect_caught restore-usage 'the restore exits 1 for a bad call, the status of a failed switch' \
  "$restore" $'usage: op-documents-restore <manifest> <home> <op-command>" >&2\n  exit 2' \
  $'usage: op-documents-restore <manifest> <home> <op-command>" >&2\n  exit 1'

expect_caught 'store-skips-existing-title store-reads-committed-manifest' 'the store never skips a title the vault has' \
  "$store" '  if grep -qxF -- "$title" <<<"$existing_titles"; then' '  if false; then'

expect_caught store-stores 'the store skips a title that only contains the one it stores' \
  "$store" '  if grep -qxF -- "$title" <<<"$existing_titles"; then' '  if grep -qF -- "$title" <<<"$existing_titles"; then'

expect_caught store-skips-existing-title 'a missing file outranks a title the vault has' \
  "$store" $'  if grep -qxF -- "$title" <<<"$existing_titles"; then\n    echo "skip: $title"\n    continue\n  fi\n  if [[ ! -f $HOME/$path ]]; then\n    echo "missing: $title"\n    failures=$((failures + 1))\n    continue\n  fi\n' \
  $'  if [[ ! -f $HOME/$path ]]; then\n    echo "missing: $title"\n    failures=$((failures + 1))\n    continue\n  fi\n  if grep -qxF -- "$title" <<<"$existing_titles"; then\n    echo "skip: $title"\n    continue\n  fi\n'

expect_caught 'store-reports-missing-file store-missing-file-creates-nothing' 'the store creates a document from a file that is not there' \
  "$store" '  if [[ ! -f $HOME/$path ]]; then' '  if false; then'

expect_caught store-reports-missing-file 'a missing file does not fail the run' \
  "$store" $'    echo "missing: $title"\n    failures=$((failures + 1))\n' $'    echo "missing: $title"\n'

expect_caught store-create-failed 'a failed create does not fail the run' \
  "$store" $'    echo "failed: $title"\n    failures=$((failures + 1))\n' $'    echo "failed: $title"\n'

expect_caught store-create-failed 'a failed create stops the lines after it' \
  "$store" $'    echo "failed: $title"\n    failures=$((failures + 1))\n    continue' \
  $'    echo "failed: $title"\n    failures=$((failures + 1))\n    break'

expect_caught store-reports-missing-file 'the store exits 0 whatever happened' \
  "$store" '((failures == 0))' 'true'

expect_caught store-stores 'the store prints the vault'"'"'s ID, which op'"'"'s reply names before the item'"'"'s' \
  "$store" 'for key in uuid id; do' 'for key in id uuid; do'

expect_caught 'store-prints-no-contents store-stores' 'the store prints what op replied' \
  "$store" 'echo "stored: $title $id"' 'echo "stored: $title $id $created"'

expect_caught store-asks-op 'the store tags no document' \
  "$store" ' --tags dotfiles ' ' '

expect_caught store-asks-op 'the store uses another vault' \
  "$store" 'vault=Dotfiles' 'vault=Private'

expect_caught store-signed-out 'a vault that cannot be listed counts as an empty one' \
  "$store" $'could not list the $vault vault; is 1Password signed in?" >&2\n  exit 1' \
  $'could not list the $vault vault; is 1Password signed in?" >&2\n  existing_titles='

expect_caught 'store-refuses-bad-lines' 'the store accepts an absolute path' \
  "$store" '$path == /* || ' ''

expect_caught 'store-refuses-bad-lines' 'the store accepts a path with ..' \
  "$store" ' || $path == *..* ' ' '

expect_caught 'store-refuses-duplicate-title store-refuses-duplicate-title-of-skipped' 'the store creates a title listed twice twice' \
  "$store" '[[ $seen_titles == ' '[[ x == '

expect_caught 'store-refuses-duplicate-title store-refuses-duplicate-title-of-skipped' 'the store forgets the titles it has seen' \
  "$store" 'seen_titles+=$title' 'seen_titles+='

expect_caught store-refuses-duplicate-title 'the store does not count a duplicate title as a failure' \
  "$store" $'    failures=$((failures + 1))\n    continue\n  fi\n  seen_titles+=' $'    continue\n  fi\n  seen_titles+='


expect_caught store-op-does-not-read-the-manifest 'op reads the rest of the manifest on its stdin' \
  "$store" ' --format json </dev/null); then' ' --format json); then'

expect_caught store-matches-title-only 'the store matches a title against every string of the listing' \
  "$store" "jq -r '.[].title'" "jq -r '..|strings'"

expect_caught store-reads-committed-manifest 'the store reads a manifest the restore does not' \
  "$store" 'home/.config/dots/op-documents.personal.tsv}' 'home/.config/dots/op-documents.tsv}'

expect_caught manifest-lines-are-title-tab-relative-path 'the manifest separates a title from its path with spaces' \
  home/.config/dots/op-documents.personal.tsv $'homelab kubeconfig\t.kube' 'homelab kubeconfig  .kube'

expect_caught manifest-lines-are-title-tab-relative-path 'the manifest names an absolute path' \
  home/.config/dots/op-documents.personal.tsv $'\t.kube/homelab.yaml' $'\t/.kube/homelab.yaml'

expect_caught manifest-lines-are-title-tab-relative-path 'the manifest names a path with ..' \
  home/.config/dots/op-documents.personal.tsv $'\t.kube/homelab.yaml' $'\t../.kube/homelab.yaml'

mutate_finish
