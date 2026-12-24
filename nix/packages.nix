{ lib, pkgs, host, ... }:
let
  # Agent CLIs that sign with the agent key on a host that has one (ADR 0005).
  agents = [
    "claude-code"
    "codex"
  ];
  agentSigning = import ./agent-signing.nix {
    inherit pkgs;
    fingerprint = host.agentSigningKey;
  };
  forAgents =
    drv: if host ? agentSigningKey && builtins.elem (lib.getName drv) agents then agentSigning.wrap drv else drv;
in
{
  # The global CLI set and the zsh plugins, from docs/design.md "Packages",
  # then the host's own. `gh` is absent on purpose: nix/vaults.nix installs the
  # executable wrapper around ghtkn under that name.
  home.packages = map forAgents (with pkgs; [
    (import ./claude.nix { inherit pkgs; })
    git
    ghq
    fzf
    ripgrep
    fd
    bat
    eza
    zoxide
    zsh-autosuggestions
    zsh-syntax-highlighting
    zsh-powerlevel10k
    jq
    neovim
    just
    lazygit
    herdr
    lefthook
    gitleaks
    kubectl
    k9s
    stern
    kubectx
    aqua
    ghtkn
    mise
    uv
    rustup
    elan
    sops
    argocd
    renmen
    atuin
  ]
  ++ host.packages pkgs);
}
