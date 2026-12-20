set +x
if (( $# == 0 )); then
  echo 'usage: gh-user whoami'
  exit 0
fi
if (( $# != 1 )) || [[ $1 != whoami ]]; then
  echo 'usage: gh-user whoami' >&2
  exit 2
fi

unset GH_TOKEN GITHUB_TOKEN GH_REPO GH_HOST GH_DEBUG DEBUG value login
unavailable() {
  echo 'gh-user: identity unavailable' >&2
  exit 1
}

value=$("$op" read 'op://Dotfiles/github-public-repo/credential' 2>/dev/null) || unavailable
value=${value%$'\r'}
[[ -n $value && $value != *[[:space:]]* ]] || unavailable
login=$(GH_TOKEN="$value" GH_PROMPT_DISABLED=1 GH_NO_UPDATE_NOTIFIER=1 \
  "$gh" api --hostname github.com user --jq .login 2>/dev/null) || unavailable
[[ $login =~ ^[a-zA-Z0-9-]+$ && $login != *"$value"* ]] || unavailable
printf '%s\n' "$login"
