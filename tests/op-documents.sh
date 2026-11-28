#!/usr/bin/env bash
# Check the two halves that move hand-made files through 1Password documents:
# the restore step nix/op-documents.nix builds, which the switch runs on
# personal hosts, and scripts/op-documents-store.sh, which the owner runs by
# hand. Neither needs a Nix switch or a real op: each run is `env -i` with a
# throwaway HOME and a stub op, which records every call, first on PATH.
# Restore puts back each manifest line whose target is missing, as a file only
# its owner can read in a directory only its owner can enter, from the document
# the stub prints on stdout, and never touches a target that exists, whatever
# it is, calling op not at all when none is missing, nor one that appears while
# op fetches or that an earlier line of the manifest put there; a dangling link
# counts as absent and is replaced, never written through. It warns and exits 0
# when op is missing or signed out, writing nothing, and when a directory, a
# temporary file or a document cannot be had, leaving no partial file and going
# on to the next line, also when it is killed in the middle of a fetch; it
# refuses an absolute path or one with `..`, and ignores comments and blank
# lines. Store skips a title that an item of the vault has in its title field,
# whatever its other fields read, refuses a title listed twice, reports a
# missing file, creates the rest with the title, vault and tag it was told,
# without letting op read the manifest on stdin, prints the item ID, never a
# file's contents or op's reply, and fails when any line did not end as stored
# or skipped. The committed manifest is well formed and is what both read.
# Usage: tests/op-documents.sh [repo-dir]   (default: this checkout)
set -uo pipefail

harness_dir=$(cd "$(dirname "$0")/.." && pwd)
# Physical path: a `path:` flake reference rejects one that crosses a symlink.
repo_dir=$(cd "${1:-$harness_dir}" && pwd -P)
nix_bin=(nix --extra-experimental-features 'nix-command flakes')

work_dir=$(cd "$(mktemp -d)" && pwd -P)
trap 'chmod -R u+rwx "$work_dir" 2>/dev/null; rm -rf "$work_dir"' EXIT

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

is() { # <name> <want> <got>
  if [[ $3 == "$2" ]]; then ok "$1"; else fail "$1" "want '$2', got '$3'"; fi
}

# A broken build is an error in the harness, not a failed check.
die() { # <message>
  echo "ERROR: $1" >&2
  exit 2
}

restore_bin=$("${nix_bin[@]}" build --no-link --print-out-paths "path:$repo_dir#op-documents-restore" \
  2>"$work_dir/build.err" | tail -n 1)/bin/op-documents-restore
[[ -x $restore_bin ]] || die "op-documents-restore did not build: $(tail -n 5 "$work_dir/build.err")"
store_script=$repo_dir/scripts/op-documents-store.sh
[[ -x $store_script ]] || die "$store_script is not executable"

# The stub logs each call on one line. whoami and `item list` succeed only with
# STUB_OP_SIGNED_IN set. `document get` prints contents-of-<title>; for the
# title in STUB_OP_GET_FAILS it prints part of that and fails, and for the one
# in STUB_OP_GET_HANGS it prints part, creates STUB_OP_READY, and sleeps; with
# STUB_OP_GET_CREATES set it first writes user-edit to that path.
# `item list` names each title of STUB_OP_TITLES, one per line, with a tag and a
# vault that are not titles. `document create` fails with STUB_OP_CREATE_FAILS,
# reads all of its stdin with STUB_OP_READS_STDIN set, and otherwise replies with the vault's ID ahead of the item's and the file's
# contents, as a reply that echoes fields.
stub_dir=$work_dir/stub
op_log=$work_dir/op.log
op_ready=$work_dir/op.ready
mkdir -p "$stub_dir"
cat >"$stub_dir/op" <<'STUB'
#!/bin/sh
echo "$*" >>"$STUB_OP_LOG"
case $1 in
whoami) [ -n "${STUB_OP_SIGNED_IN-}" ] ;;
document)
  case $2 in
  get)
    if [ "$3" = "${STUB_OP_GET_FAILS-}" ]; then
      printf 'partial-contents-of-%s' "$3"
      exit 1
    fi
    if [ "$3" = "${STUB_OP_GET_HANGS-}" ]; then
      printf 'partial-contents-of-%s' "$3"
      : >"$STUB_OP_READY"
      exec sleep 20
    fi
    [ -z "${STUB_OP_GET_CREATES-}" ] || echo user-edit >"$STUB_OP_GET_CREATES"
    printf 'contents-of-%s' "$3"
    ;;
  create)
    [ -z "${STUB_OP_CREATE_FAILS-}" ] || exit 1
    [ -z "${STUB_OP_READS_STDIN-}" ] || cat >/dev/null
    printf '{"vault":{"id":"vaultid"},"uuid":"stubid","notes":"%s"}\n' "$(cat "$3")"
    ;;
  *) exit 2 ;;
  esac
  ;;
item)
  [ -n "${STUB_OP_SIGNED_IN-}" ] || exit 1
  printf '[\n'
  printf '%s\n' "${STUB_OP_TITLES-}" | while IFS= read -r title; do
    [ -z "$title" ] || printf '  { "id": "item-%s", "title": "%s", "tags": ["dotfiles"], "vault": { "id": "vault", "name": "Dotfiles" } },\n' "$title" "$title"
  done
  printf '  { "id": "last", "title": "Another", "tags": ["dotfiles"], "vault": { "id": "vault", "name": "Dotfiles" } }\n]\n'
  ;;
*) exit 2 ;;
esac
STUB
chmod +x "$stub_dir/op"

new_case() { # <name>   prints the case's home
  mkdir -p "$work_dir/$1/home"
  echo "$work_dir/$1/home"
}

# Writes one line of the manifest per argument; \t stands for a tab.
write_manifest() { # <file> <line>...
  local file=$1 line
  shift
  : >"$file"
  for line; do
    printf '%b\n' "$line" >>"$file"
  done
}

listing() { ls -A "$1" 2>&1 | tr '\n' ' ' | sed 's/ $//'; }
mode_of() { ls -ld "$1" 2>&1 | cut -c1-10; }
out() { cat "$work_dir/run.out"; }
err() { tr '\n' ' ' <"$work_dir/run.err" | cut -c1-400; }
rc() { cat "$work_dir/run.rc"; }
op_calls() { if [[ -e $op_log ]]; then tr '\n' '|' <"$op_log" | sed 's/|$//'; fi; }

# stdout, stderr and status land in run.out, run.err and run.rc.
run() { # <home> <command> [<VAR=value>...] -- <arg>...
  local home=$1 command=$2 vars=()
  shift 2
  while [[ $1 != -- ]]; do
    vars+=("$1")
    shift
  done
  shift
  rm -f "$op_log"
  (cd "$work_dir" && env -i HOME="$home" PATH="$stub_dir:/usr/bin:/bin" STUB_OP_LOG="$op_log" STUB_OP_READY="$op_ready" \
    ${vars[@]+"${vars[@]}"} "$command" "$@" >"$work_dir/run.out" 2>"$work_dir/run.err" </dev/null)
  echo $? >"$work_dir/run.rc"
}

restore() { # <home> <manifest> <op-command> [<VAR=value>...]
  local home=$1 manifest=$2 op=$3
  shift 3
  run "$home" "$restore_bin" ${@+"$@"} -- "$manifest" "$home" "$op"
}

title='homelab config'

# A missing target is restored from the document, as the owner alone can read
# it, in a directory made for it; nothing else is left or said, and op is asked
# once who it is and once for the document, from the Dotfiles vault. Under umask
# 000 the directories above the file are the owner's alone too.
home=$(new_case restore-missing)
write_manifest "$home/../manifest" "# a comment line\tcommented.txt" "" "$title\tcfg/homelab.yaml" \
  "nested\tdeep/er/nested.txt" "no newline\tlast.txt"
printf %s "$(cat "$home/../manifest")" >"$home/../manifest.last-line-bare"
(umask 000 && restore "$home" "$home/../manifest.last-line-bare" op STUB_OP_SIGNED_IN=1)
is restore-writes-file "0 contents-of-$title" "$(rc) $(cat "$home/cfg/homelab.yaml" 2>&1)"
is restore-file-mode -rw------- "$(mode_of "$home/cfg/homelab.yaml")"
is restore-parent-mode drwx------ "$(mode_of "$home/cfg")"
is restore-intermediate-modes "drwx------ drwx------" "$(mode_of "$home/deep") $(mode_of "$home/deep/er")"
is restore-leaves-only-the-file "homelab.yaml" "$(listing "$home/cfg")"
is restore-silent-on-success "''" "'$(out)$(err)'"
is restore-asks-op "whoami|document get $title --vault Dotfiles|document get nested --vault Dotfiles|document get no newline --vault Dotfiles" "$(op_calls)"
is restore-last-line-without-newline "contents-of-no newline" "$(cat "$home/last.txt" 2>&1)"
is restore-ignores-comments "none" "$([[ -e $home/commented.txt ]] && echo restored || echo none)"

# A target that exists, whatever it is, is left as it is, and when none is
# missing op is never called, signed in or not.
home=$(new_case restore-existing)
echo mine >"$home/file.txt"
chmod 644 "$home/file.txt"
mkdir "$home/dir"
echo decoy >"$home/decoy"
chmod 644 "$home/decoy"
ln -s decoy "$home/link-to-file"
mkdir "$home/elsewhere"
ln -s elsewhere "$home/link-to-dir"
write_manifest "$home/../manifest" "file\tfile.txt" "dir\tdir" "file link\tlink-to-file" "dir link\tlink-to-dir"
for state in signed-in signed-out; do
  vars=()
  [[ $state == signed-in ]] && vars=(STUB_OP_SIGNED_IN=1)
  restore "$home" "$home/../manifest" op ${vars[@]+"${vars[@]}"}
  is "restore-existing-$state-calls-no-op" "0 '' ''" "$(rc) '$(op_calls)' '$(err)'"
done
is restore-existing-file-untouched "mine -rw-r--r--" "$(cat "$home/file.txt") $(mode_of "$home/file.txt")"
is restore-existing-directory-untouched "" "$(listing "$home/dir")"
is restore-existing-link-untouched "decoy -rw-r--r-- decoy" "$(cat "$home/decoy") $(mode_of "$home/decoy") $(readlink "$home/link-to-file")"
is restore-existing-link-to-directory-untouched "" "$(listing "$home/elsewhere")"

# A dangling link is replaced by the file, as ghtkn-render replaces one; what
# it pointed at is never created.
home=$(new_case restore-dangling)
ln -s nowhere "$home/cfg.yaml"
write_manifest "$home/../manifest" "$title\tcfg.yaml"
restore "$home" "$home/../manifest" op STUB_OP_SIGNED_IN=1
dangling_kind=regular
[[ -L $home/cfg.yaml ]] && dangling_kind=link
is restore-dangling-link-replaced "0 contents-of-$title regular" "$(rc) $(cat "$home/cfg.yaml" 2>&1) $dangling_kind"
is restore-dangling-link-not-followed "none" "$([[ -e $home/nowhere ]] && echo created || echo none)"

# A target that appears while op fetches, or that an earlier line of the same
# manifest put there, is kept with a warning naming the title; no temporary file
# is left.
home=$(new_case restore-appears)
write_manifest "$home/../manifest" "first\tcfg/a.txt"
restore "$home" "$home/../manifest" op STUB_OP_SIGNED_IN=1 STUB_OP_GET_CREATES="$home/cfg/a.txt"
is restore-keeps-target-made-meanwhile "0 user-edit a.txt" "$(rc) $(cat "$home/cfg/a.txt" 2>&1) $(listing "$home/cfg")"
if grep -qF "'first' appeared" "$work_dir/run.err"; then ok restore-meanwhile-names-title; else fail restore-meanwhile-names-title "stderr: $(err)"; fi
home=$(new_case restore-same-path)
write_manifest "$home/../manifest" "first\tcfg/a.txt" "second\tcfg/a.txt"
restore "$home" "$home/../manifest" op STUB_OP_SIGNED_IN=1
is restore-same-path-keeps-first "0 contents-of-first a.txt" "$(rc) $(cat "$home/cfg/a.txt" 2>&1) $(listing "$home/cfg")"
if grep -qF "'second' appeared" "$work_dir/run.err"; then ok restore-same-path-names-second; else fail restore-same-path-names-second "stderr: $(err)"; fi

# Without op, or signed out, it warns, exits 0, and writes nothing, not even
# the directory; with 1Password signed out it asks only who it is.
home=$(new_case restore-no-op)
write_manifest "$home/../manifest" "$title\tcfg/homelab.yaml"
restore "$home" "$home/../manifest" no-such-op STUB_OP_SIGNED_IN=1
is restore-without-op "0 true ''" "$(rc) $(grep -qF "no-such-op is not installed" "$work_dir/run.err" && echo true || echo false) '$(listing "$home")'"
restore "$home" "$home/../manifest" op
is restore-signed-out "0 true '' whoami" "$(rc) $(grep -qF "1Password is not signed in" "$work_dir/run.err" && echo true || echo false) '$(listing "$home")' $(op_calls)"

# Each failure warns with the title and nothing of the document, exits 0, and
# the next line is still restored; a failed fetch leaves no partial file.
home=$(new_case restore-failures)
: >"$home/blocked"
mkdir "$home/read-only"
chmod 500 "$home/read-only"
write_manifest "$home/../manifest" "title-blocked\tblocked/f.txt" "title-read-only\tread-only/f.txt" \
  "title-get-fails\tget/f.txt" "title-ok\tok/f.txt"
restore "$home" "$home/../manifest" op STUB_OP_SIGNED_IN=1 STUB_OP_GET_FAILS=title-get-fails
chmod 700 "$home/read-only"
is restore-continues-after-failures "0 contents-of-title-ok" "$(rc) $(cat "$home/ok/f.txt" 2>&1)"
for entry in blocked:mkdir read-only:mktemp get-fails:get; do
  if grep -qF "'title-${entry%%:*}'" "$work_dir/run.err"; then
    ok "restore-${entry#*:}-failed-names-title"
  else
    fail "restore-${entry#*:}-failed-names-title" "stderr: $(err)"
  fi
done
is restore-read-only-writes-nothing "" "$(listing "$home/read-only")"
is restore-get-failed-leaves-no-temp "" "$(listing "$home/get")"
if grep -qF partial-contents "$work_dir/run.err"; then
  fail restore-warnings-hold-no-contents "stderr: $(err)"
else
  ok restore-warnings-hold-no-contents
fi

# A signal to the process group in the middle of a fetch, as Ctrl-C sends,
# leaves no partial file. perl gives the step a group of its own and undoes the
# ignored SIGINT a background job gets.
home=$(new_case restore-killed)
write_manifest "$home/../manifest" "$title\tcfg/homelab.yaml"
for signal in INT TERM HUP; do
  rm -f "$op_ready"
  (cd "$work_dir" && exec perl -e 'setpgrp(0, 0); $SIG{INT} = "DEFAULT"; exec @ARGV or die "exec: $!"' \
    env -i HOME="$home" PATH="$stub_dir:/usr/bin:/bin" STUB_OP_LOG="$op_log" STUB_OP_READY="$op_ready" \
    STUB_OP_SIGNED_IN=1 STUB_OP_GET_HANGS="$title" \
    "$restore_bin" "$home/../manifest" "$home" op </dev/null >/dev/null 2>&1) &
  pid=$!
  for ((i = 0; i < 100; i++)); do
    [[ -e $op_ready ]] && break
    sleep 0.1
  done
  kill -"$signal" -- -"$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  is "restore-killed-by-$signal" "'' none" "'$(listing "$home/cfg")' $([[ -e $home/cfg/homelab.yaml ]] && echo restored || echo none)"
  rm -rf "$home/cfg"
done

# An absolute path, or one with .. anywhere, is refused with a warning naming
# the title and nothing is written; the next line is still restored.
home=$(new_case restore-refused)
write_manifest "$home/../manifest" "title-absolute\t$work_dir/restore-refused/absolute.txt" \
  "title-parent\t../parent.txt" "title-inner-parent\tcfg/../inner.txt" "title-empty-path\t" "title-ok\tok.txt"
restore "$home" "$home/../manifest" op STUB_OP_SIGNED_IN=1
is restore-refuses-bad-paths "0 contents-of-title-ok 'whoami|document get title-ok --vault Dotfiles'" \
  "$(rc) $(cat "$home/ok.txt" 2>&1) '$(op_calls)'"
is restore-refused-writes-nothing "ok.txt" "$(listing "$home")"
is restore-refused-writes-nothing-above "home manifest" "$(listing "$home/..")"
for refused in absolute parent inner-parent empty-path; do
  if grep -qF "'title-$refused' has a path" "$work_dir/run.err"; then
    ok "restore-refuses-$refused-names-title"
  else
    fail "restore-refuses-$refused-names-title" "stderr: $(err)"
  fi
done

home=$(new_case restore-usage)
restore "$home" "$home/../manifest" op
run "$home" "$restore_bin" -- one two
is restore-usage 2 "$(rc)"

# The store half. It lists the vault once, then for each line skips a title the
# vault has, reports a missing file, or creates the document.
store() { # <home> <manifest> [<VAR=value>...]
  local home=$1 manifest=$2
  shift 2
  run "$home" "$store_script" ${@+"$@"} -- "$manifest"
}

home=$(new_case store-stores)
mkdir -p "$home/cfg"
printf %s file-body-marker >"$home/cfg/homelab.yaml"
write_manifest "$home/../manifest" "# a comment\tcommented.txt" "" "$title\tcfg/homelab.yaml"
store "$home" "$home/../manifest" STUB_OP_SIGNED_IN=1 STUB_OP_TITLES="$title backup"
is store-stores "0 'stored: $title stubid' ''" "$(rc) '$(out)' '$(err)'"
is store-asks-op "item list --vault Dotfiles --format json|document create $home/cfg/homelab.yaml --title $title --vault Dotfiles --tags dotfiles --format json" "$(op_calls)"
if grep -qF file-body-marker "$work_dir/run.out" "$work_dir/run.err"; then
  fail store-prints-no-contents "$(out) $(err)"
else
  ok store-prints-no-contents
fi

# A title the vault has is skipped even when its file is gone, and creates nothing.
home=$(new_case store-skips)
write_manifest "$home/../manifest" "$title\tcfg/homelab.yaml"
store "$home" "$home/../manifest" STUB_OP_SIGNED_IN=1 STUB_OP_TITLES="$title"
is store-skips-existing-title "0 'skip: $title' 'item list --vault Dotfiles --format json'" "$(rc) '$(out)' '$(op_calls)'"

# Only an item's title counts: a title equal to a key, a tag or the vault's name
# is stored, and so is one with a quote.
home=$(new_case store-matches-title-only)
for name in title dotfiles Dotfiles id quoted; do echo x >"$home/$name.txt"; done
write_manifest "$home/../manifest" "title\ttitle.txt" "dotfiles\tdotfiles.txt" "Dotfiles\tDotfiles.txt" \
  "id\tid.txt" "quoted \"title\"\tquoted.txt"
store "$home" "$home/../manifest" STUB_OP_SIGNED_IN=1
is store-matches-title-only "0 stored: title stubid|stored: dotfiles stubid|stored: Dotfiles stubid|stored: id stubid|stored: quoted \"title\" stubid" \
  "$(rc) $(out | tr '\n' '|' | sed 's/|$//')"

# A title listed twice is stored once and the second line is refused, even when
# the vault already has it.
home=$(new_case store-duplicate-title)
echo one >"$home/one.txt"
echo two >"$home/two.txt"
write_manifest "$home/../manifest" "same\tone.txt" "same\ttwo.txt" "other\ttwo.txt"
store "$home" "$home/../manifest" STUB_OP_SIGNED_IN=1
is store-refuses-duplicate-title "1 'stored: same stubid|refused: same|stored: other stubid' 2" \
  "$(rc) '$(out | tr '\n' '|' | sed 's/|$//')' $(grep -c 'document create' "$op_log")"
store "$home" "$home/../manifest" STUB_OP_SIGNED_IN=1 STUB_OP_TITLES=same
is store-refuses-duplicate-title-of-skipped "1 'skip: same|refused: same|stored: other stubid'" \
  "$(rc) '$(out | tr '\n' '|' | sed 's/|$//')'"

# An op that reads its stdin does not swallow the rest of the manifest.
home=$(new_case store-stdin)
for name in one two three; do echo x >"$home/$name.txt"; done
write_manifest "$home/../manifest" "one\tone.txt" "two\ttwo.txt" "three\tthree.txt"
store "$home" "$home/../manifest" STUB_OP_SIGNED_IN=1 STUB_OP_READS_STDIN=1
is store-op-does-not-read-the-manifest "0 'stored: one stubid|stored: two stubid|stored: three stubid'" \
  "$(rc) '$(out | tr '\n' '|' | sed 's/|$//')'"

home=$(new_case store-missing)
write_manifest "$home/../manifest" "$title\tcfg/homelab.yaml" "other\tother.txt"
echo present >"$home/other.txt"
store "$home" "$home/../manifest" STUB_OP_SIGNED_IN=1
is store-reports-missing-file "1 'missing: $title|stored: other stubid'" "$(rc) '$(out | tr '\n' '|' | sed 's/|$//')'"
if grep -qF "document create $home/cfg" "$op_log"; then fail store-missing-file-creates-nothing "$(op_calls)"; else ok store-missing-file-creates-nothing; fi

home=$(new_case store-fails)
echo one >"$home/one.txt"
echo two >"$home/two.txt"
write_manifest "$home/../manifest" "first\tone.txt" "second\ttwo.txt"
store "$home" "$home/../manifest" STUB_OP_SIGNED_IN=1 STUB_OP_CREATE_FAILS=1
is store-create-failed "1 'failed: first|failed: second' ''" "$(rc) '$(out | tr '\n' '|' | sed 's/|$//')' '$(err)'"

home=$(new_case store-signed-out)
write_manifest "$home/../manifest" "$title\tcfg/homelab.yaml"
store "$home" "$home/../manifest"
is store-signed-out "1 '' item" "$(rc) '$(out)' $(op_calls | cut -c1-4)"

home=$(new_case store-refuses)
echo x >"$home/x.txt"
write_manifest "$home/../manifest" "title-absolute\t$home/x.txt" "title-parent\t../x.txt"
store "$home" "$home/../manifest" STUB_OP_SIGNED_IN=1
is store-refuses-bad-lines "1 'refused: title-absolute|refused: title-parent' item" \
  "$(rc) '$(out | tr '\n' '|' | sed 's/|$//')' $(op_calls | cut -c1-4)"

# With no argument it reads the committed manifest: every title there is skipped.
home=$(new_case store-default-manifest)
committed_titles=$(grep -vE '^(#|$)' "$repo_dir/home/.config/dots/op-documents.personal.tsv" | cut -f1)
want_out=$(sed 's/^/skip: /' <<<"$committed_titles")
run "$home" "$store_script" STUB_OP_SIGNED_IN=1 STUB_OP_TITLES="$committed_titles" --
is store-reads-committed-manifest "0 $want_out" "$(rc) $(out)"

# The committed manifest: a title, a tab and a path under HOME on every line.
bad_lines=$(awk -F'\t' '/^#/ || !NF { next } NF != 2 || $1 == "" || $2 ~ /^\// || $2 ~ /\.\./' \
  "$repo_dir/home/.config/dots/op-documents.personal.tsv")
is manifest-lines-are-title-tab-relative-path "" "$bad_lines"

echo "summary: $checks checks, $failures failed (repo $repo_dir)"
((failures == 0))
