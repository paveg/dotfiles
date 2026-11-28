# The step that puts hand-made files back from 1Password documents on personal
# hosts (docs/design.md "Unattended host (Orca mobile)"), built here so that CI
# tests the same derivation the switch runs.
{ pkgs }:
{
  # No op in runtimeInputs: the caller names it (nix/vaults.nix).
  op-documents-restore = pkgs.writeShellApplication {
    name = "op-documents-restore";
    runtimeInputs = [ pkgs.coreutils ];
    text = builtins.readFile ./op-documents-restore.sh;
  };
}
