# Put back the hand-made files the manifest lists, from 1Password documents in
# the Dotfiles vault (docs/design.md "1Password documents"). A target
# that exists is never touched, and with none missing op is never called, so a
# switch on a settled host raises no prompt. Every other outcome warns, names
# the title and never the contents, and exits 0, so the switch goes on and the
# next one tries again.
# Usage: op-documents-restore <manifest> <home> <op-command>

if (($# != 3)); then
  echo "usage: op-documents-restore <manifest> <home> <op-command>" >&2
  exit 2
fi
manifest=$1
home=$2
op=$3
vault=Dotfiles
# Every file and directory made below is its owner's alone.
umask 077

warn() { # <message>
  echo "op-documents-restore: warning: $1" >&2
}

titles=()
targets=()
while IFS=$'\t' read -r title path || [[ -n $title ]]; do
  if [[ -z $title || $title == '#'* ]]; then
    continue
  fi
  if [[ -z $path || $path == /* || $path == *..* ]]; then
    warn "'$title' has a path that is empty, absolute or contains '..', so it is not restored"
    continue
  fi
  # A dangling link counts as absent, as in ghtkn-render: it is removed at
  # placement and never written through.
  if [[ ! -e $home/$path ]]; then
    titles+=("$title")
    targets+=("$home/$path")
  fi
done <"$manifest"

if ((${#titles[@]} == 0)); then
  exit 0
fi
if ! command -v "$op" >/dev/null; then
  warn "$op is not installed, so the missing files are not restored; the next switch tries again"
  exit 0
fi
# Unverified: that whoami asks the app without raising a prompt (design.md).
if ! "$op" whoami >/dev/null 2>&1; then
  warn "1Password is not signed in, so the missing files are not restored; the next switch tries again"
  exit 0
fi

# The document comes on stdout: op.exe on wsl cannot open a Linux path. mktemp
# creates the file 0600, in the target's directory, so the hard link that
# places it carries that mode. Unlike mv, ln fails on a target that appeared
# since the check above, and then it is kept. An exit on the way removes the
# temporary file, with whatever part of a document it holds.
tmp=
trap '[[ -z $tmp ]] || rm -f -- "$tmp"' EXIT
for i in "${!titles[@]}"; do
  title=${titles[$i]}
  target=${targets[$i]}
  mkdir -p "$(dirname "$target")" || {
    warn "the directory of '$title' could not be created, so it is not restored"
    continue
  }
  tmp=$(mktemp "$target.XXXXXX") || {
    tmp=
    warn "no temporary file could be created for '$title', so it is not restored"
    continue
  }
  if ! "$op" document get "$title" --vault "$vault" >"$tmp"; then
    warn "'$title' could not be fetched, so it is not restored"
  else
    if [[ -L $target && ! -e $target ]]; then
      rm -f -- "$target"
    fi
    if ln -T -- "$tmp" "$target" 2>/dev/null; then
      :
    elif [[ -e $target || -L $target ]]; then
      warn "'$title' appeared while it was fetched, so the existing one is kept"
    else
      warn "'$title' could not be moved into place, so it is not restored"
    fi
  fi
  rm -f -- "$tmp"
  tmp=
done
