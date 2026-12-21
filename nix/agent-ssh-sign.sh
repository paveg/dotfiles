# git's gpg.ssh.program for agents (docs/adr/0005-commit-signing.md).
# nix/agent-signing.nix prepends fingerprint and ssh_keygen.
# A signature is made only with the key whose fingerprint is pinned, read
# from the private file itself, never from a .pub beside it.
key=''
prev=''
for arg; do
  if [[ $prev == -f ]]; then key=$arg; fi
  prev=$arg
done
if [[ " $* " == *" -Y sign "* ]]; then
  got=
  read -r _ got _ < <("$ssh_keygen" -y -f "$key" 2>/dev/null | "$ssh_keygen" -l -f - 2>/dev/null) || :
  if [[ $got != "$fingerprint" ]]; then
    echo "agent-ssh-sign: '$key' is not the agent signing key $fingerprint" >&2
    exit 1
  fi
fi
SSH_SK_PROVIDER=/usr/lib/ssh-keychain.dylib exec "$ssh_keygen" "$@"
