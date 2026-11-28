#!/usr/bin/env bash
# Store each file the manifest lists in the Dotfiles vault as a 1Password
# document, for the next switch on a personal host to put back
# (docs/design.md "1Password documents"). Run it by hand before a
# wipe, with 1Password signed in. A title already in the vault is left alone,
# and only titles and item IDs are printed, never a file's contents or op's
# own output.
# Usage: scripts/op-documents-store.sh [manifest]
#        (default: home/.config/dots/op-documents.personal.tsv in this checkout)
# Exit:  0 every line was stored or already there; 1 a file is missing, a
#        path or title is refused, or op failed, for at least one line.
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
manifest=${1:-$repo_dir/home/.config/dots/op-documents.personal.tsv}
vault=Dotfiles
failures=0
# Newline-delimited titles already seen in the manifest.
seen_titles=$'\n'

if ! existing_titles=$(op item list --vault "$vault" --format json | jq -r '.[].title'); then
  echo "op-documents-store: could not list the $vault vault; is 1Password signed in?" >&2
  exit 1
fi

while IFS=$'\t' read -r title path || [[ -n $title ]]; do
  if [[ -z $title || $title == '#'* ]]; then
    continue
  fi
  if [[ -z $path || $path == /* || $path == *..* ]]; then
    echo "refused: $title"
    failures=$((failures + 1))
    continue
  fi
  # op creates a second document under a title that is already there.
  if [[ $seen_titles == *$'\n'"$title"$'\n'* ]]; then
    echo "refused: $title"
    failures=$((failures + 1))
    continue
  fi
  seen_titles+=$title$'\n'
  if grep -qxF -- "$title" <<<"$existing_titles"; then
    echo "skip: $title"
    continue
  fi
  if [[ ! -f $HOME/$path ]]; then
    echo "missing: $title"
    failures=$((failures + 1))
    continue
  fi
  # Whatever else op prints on stdout is dropped: create can echo fields. Its
  # stdin is closed, since here that is the manifest.
  if ! created=$(op document create "$HOME/$path" --title "$title" --vault "$vault" --tags dotfiles --format json </dev/null); then
    echo "failed: $title"
    failures=$((failures + 1))
    continue
  fi
  id='(item id not found in the reply)'
  # "uuid" first: an "id" may be the vault's.
  for key in uuid id; do
    id_pattern="\"$key\"[[:space:]]*:[[:space:]]*\"([^\"]+)\""
    if [[ $created =~ $id_pattern ]]; then
      id=${BASH_REMATCH[1]}
      break
    fi
  done
  echo "stored: $title $id"
done <"$manifest"

((failures == 0))
