# Switch this host, with the host scripts/bootstrap.sh recorded (design: Bootstrap).
switch:
    #!/usr/bin/env bash
    set -euo pipefail
    host_file=${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/host
    host=$(cat "$host_file" 2>/dev/null) || host=
    case $host in
    personal-mac | work-mac) sudo darwin-rebuild switch --flake ".#$host" ;;
    wsl)
        # No profile holds the home-manager CLI, so run it from the flake, as
        # scripts/bootstrap.sh does.
        user=$(nix eval --raw --file hosts/wsl.nix user)
        nix run --inputs-from . home-manager -- switch --flake ".#$user@wsl"
        ;;
    '')
        echo "just: $host_file records no host; run scripts/bootstrap.sh <host> first" >&2
        exit 2
        ;;
    *)
        echo "just: $host_file records '$host'; it must hold personal-mac, work-mac or wsl" >&2
        exit 2
        ;;
    esac

# Move every flake input but nixpkgs-agents, pinned in flake.nix (ADR 0019), to its newest commit; the next switch builds it.
update:
    nix flake update

# The checks that need neither a switch nor a Nix build (design: CI runs the rest).
check:
    nix flake check
    tests/gitleaks.sh
    tests/deny-paths.sh
