# git's gpg.ssh.program for agents (docs/adr/0005-commit-signing.md).
# nix/agent-signing.nix prepends fingerprint and ssh_keygen.
# Only the argument forms git uses run, with no ssh-agent. A signature is made
# only with the key whose fingerprint is pinned, read from the private file
# itself, never from a .pub beside it, and only signing gets the provider.
refuse() {
  echo "agent-ssh-sign: refused: $1" >&2
  exit 1
}
unset SSH_AUTH_SOCK SSH_SK_PROVIDER
time_opt='^-Overify-time=[0-9]+$'

# The key and the payload must be files: ssh-keygen reads "-" as stdin, and
# git passes neither as an option.
if [[ $# == 7 && $1 == -Y && $2 == sign && $3 == -n && $4 == git && $5 == -f && $6 != -* && $7 != -* ]]; then
  got=''
  read -r _ got _ < <("$ssh_keygen" -y -f "$6" 2>/dev/null | "$ssh_keygen" -l -f - 2>/dev/null) || :
  [[ $got == "$fingerprint" ]] || refuse "the key's fingerprint is '$got', not $fingerprint"
  SSH_SK_PROVIDER=/usr/lib/ssh-keychain.dylib exec "$ssh_keygen" "$@"
fi
if [[ $# == 7 && $1 == -Y && $2 == find-principals && $3 == -f && $5 == -s && $7 =~ $time_opt ]] ||
  [[ $# == 7 && $1 == -Y && $2 == check-novalidate && $3 == -n && $4 == git && $5 == -s && $7 =~ $time_opt ]] ||
  [[ ($# == 11 || ($# == 13 && ${12-} == -r)) && $1 == -Y && $2 == verify && $3 == -n && $4 == git &&
    $5 == -f && $7 == -I && $9 == -s && ${11} =~ $time_opt ]]; then
  exec "$ssh_keygen" "$@"
fi
refuse "not a form git uses"
