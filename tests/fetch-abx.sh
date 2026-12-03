#!/usr/bin/env bash
# Fetch the abx release that flake.lock pins, for the checks that run without
# Nix (tests/shell.sh and tests/mutate.sh on CI): the release archive for this
# system, checked against the release's checksum file, unpacked into <dir>.
# Links <dir>/abx.plugin.zsh to its abx.plugin.zsh, which sits next to its abx,
# as in the Nix package, and prints that path; tests/shell.sh takes it as
# ABX_PLUGIN.
# Usage: tests/fetch-abx.sh <dir>
set -euo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
dir=${1:?usage: tests/fetch-abx.sh <dir>}

# The flake input names a tag (flake.nix), which flake.lock keeps as the ref.
tag=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["nodes"]["abx"]["original"]["ref"])' \
  "$repo_dir/flake.lock")
if [[ $tag != v[0-9]* ]]; then
  echo "fetch-abx: flake.lock pins abx to '$tag', not a release tag such as v0.2.1" >&2
  exit 1
fi
version=${tag#v}

case $(uname -s) in
Darwin) os=darwin ;;
Linux) os=linux ;;
*) echo "fetch-abx: no abx release for $(uname -s)" >&2; exit 1 ;;
esac
case $(uname -m) in
arm64 | aarch64) arch=arm64 ;;
x86_64 | amd64) arch=amd64 ;;
*) echo "fetch-abx: no abx release for $(uname -m)" >&2; exit 1 ;;
esac

name=abx_${version}_${os}_${arch}
base=https://github.com/paveg/abx/releases/download/$tag
mkdir -p "$dir"
# Absolute, so the path printed below still resolves from the temporary HOME
# that tests/shell.sh links it into.
dir=$(cd "$dir" && pwd)
curl -fsSL --retry 3 -o "$dir/$name.tar.gz" "$base/$name.tar.gz"
curl -fsSL --retry 3 -o "$dir/checksums.txt" "$base/abx_${version}_checksums.txt"

want=$(awk -v f="$name.tar.gz" '$2 == f { print $1 }' "$dir/checksums.txt")
if command -v sha256sum >/dev/null; then
  got=$(sha256sum "$dir/$name.tar.gz" | awk '{ print $1 }')
else
  got=$(shasum -a 256 "$dir/$name.tar.gz" | awk '{ print $1 }')
fi
if [[ -z $want || $got != "$want" ]]; then
  echo "fetch-abx: $name.tar.gz has sha256 $got, the release lists '${want}'" >&2
  exit 1
fi

tar -xzf "$dir/$name.tar.gz" -C "$dir"
plugin=$dir/$name/abx.plugin.zsh
if [[ ! -r $plugin || ! -x $dir/$name/abx ]]; then
  echo "fetch-abx: $name.tar.gz holds no abx.plugin.zsh next to an abx" >&2
  exit 1
fi
ln -sfn "$name/abx.plugin.zsh" "$dir/abx.plugin.zsh"
echo "$dir/abx.plugin.zsh"
