# Agent commit signing on a host with agentSigningKey (docs/adr/0005-commit-signing.md):
# the signer agent.gitconfig names, Apple's ssh-keygen with the Secure Enclave
# provider for the pinned key alone, and wrap, which runs an agent CLI with
# agent.gitconfig included. Claude Code gets it from a hook in settings.json.
{ pkgs, fingerprint }:
{
  signer = pkgs.writeShellApplication {
    name = "agent-ssh-sign";
    inheritPath = false;
    text = ''
      fingerprint=${pkgs.lib.escapeShellArg fingerprint}
      ssh_keygen=/usr/bin/ssh-keygen
    ''
    + builtins.readFile ./agent-ssh-sign.sh;
  };

  # The package under its own name and licence, with its main program replaced.
  wrap =
    drv:
    let
      exe = pkgs.lib.getExe drv;
      launcher = pkgs.writeShellApplication {
        name = baseNameOf exe;
        text = ''
          real=${exe}
        ''
        + builtins.readFile ./agent-git-env.sh
        + ''
          exec "$real" "$@"
        '';
      };
    in
    pkgs.symlinkJoin {
      inherit (drv) name meta;
      paths = [
        launcher
        drv
      ];
    };
}
