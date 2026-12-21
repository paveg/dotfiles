# The signer agents name in gpg.ssh.program (docs/adr/0005-commit-signing.md):
# Apple's ssh-keygen with the Secure Enclave provider, for the pinned key alone.
{ pkgs, fingerprint }:
pkgs.writeShellApplication {
  name = "agent-ssh-sign";
  inheritPath = false;
  text = ''
    fingerprint=${pkgs.lib.escapeShellArg fingerprint}
    ssh_keygen=/usr/bin/ssh-keygen
  ''
  + builtins.readFile ./agent-ssh-sign.sh;
}
