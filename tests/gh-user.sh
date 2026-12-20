#!/usr/bin/env bash
set -euo pipefail
repo=$(cd "${1:-$(dirname "$0")/..}" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
original_path=$PATH
export HOME=$work XDG_CONFIG_HOME=$work/.config GIT_CONFIG_NOSYSTEM=1
cd "$work"
mkdir -p .config/gh
echo fixture >.config/gh/hosts.yml
git init -q
git remote add origin https://github.com/other/project
cp .git/config before
cp -R .config state
cat >op <<'OP'
#!/usr/bin/env bash
echo "op $*" >>calls
[[ $PATH == "$EXPECTED_PATH" ]] || exit 1
[[ $# == 2 && $1 == read && $2 == op://Dotfiles/github-public-repo/credential ]] || exit 1
[[ ! ${GH_TOKEN+x} && ! ${GITHUB_TOKEN+x} ]] || exit 1
echo fake-private-value >&2
case $MODE in
  cancel) exit 130 ;;
  missing) exit 1 ;;
  blank) echo ' ' ;;
  *) echo fake-private-value ;;
esac
OP
cat >gh <<'GH'
#!/usr/bin/env bash
echo "gh $*" >>calls
[[ $PATH == "$EXPECTED_PATH" ]] || exit 1
[[ $# == 6 && $* == 'api --hostname github.com user --jq .login' ]] || exit 1
[[ $GH_TOKEN == fake-private-value && ! ${GITHUB_TOKEN+x} && ! ${GH_REPO+x} && ! ${GH_HOST+x} && ! ${GH_DEBUG+x} ]] || exit 1
echo "$GH_TOKEN" >&2
case $MODE in
  fail) exit 1 ;;
  leak) echo "$GH_TOKEN" ;;
  *) echo paveg ;;
esac
GH
chmod +x gh op
{
  echo 'set -euo pipefail'
  echo 'gh=./gh op=./op'
  cat "$repo/nix/gh-user.sh"
} >command
check() {
  local mode=$1 expected=$2 count=$3 status=0
  shift 3
  : >calls
  env -i HOME="$HOME" PATH="$PATH" EXPECTED_PATH="$original_path" GH_TOKEN=wrong GITHUB_TOKEN=other GH_DEBUG=api \
    GH_HOST=other.example GH_REPO=another/repo MODE="$mode" bash command "$@" >out 2>err || status=$?
  if grep -qF fake-private-value out err calls; then exit 1; fi
  [[ $status == "$expected" && $(wc -l <calls) -eq $count ]]
  case $mode in
    usage) [[ $(cat out) == 'usage: gh-user whoami' && ! -s err ]] ;;
    ok) [[ $(cat out) == paveg && ! -s err ]] ;;
    *) [[ ! -s out && -s err ]] ;;
  esac
  echo "ok: $mode $*"
}
check usage 0 0
check reject 2 0 auth token
check reject 2 0 whoami --hostname elsewhere
check reject 2 0 ''
check ok 0 2 whoami
for mode in cancel missing blank; do check "$mode" 1 1 whoami; done
for mode in fail leak; do check "$mode" 1 2 whoami; done
cmp before .git/config
diff -r state .config
[[ $PATH == "$original_path" ]]
echo 'ok: unchanged PATH, Git and gh state'
