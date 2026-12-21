# managedSettings is the macOS drop-in's path, or null where there is none (wsl).
# linkHome links a path under home/ from the checkout (nix/home.nix).
{ lib, pkgs, config, host, managedSettings, linkHome, ... }:
let
  agents = import ./agents.nix { inherit pkgs; };
  claudeSource = ../home/.claude;

  # Only what the repository holds is linked, one entry at a time, never the
  # whole of ~/.claude, which also holds Claude Code's runtime state.
  entries = lib.filter (entry: builtins.pathExists (claudeSource + "/${entry}")) [
    "CLAUDE.md"
    "rules"
    "agents"
    "references"
    "statusline.sh"
  ];

  skillsOf =
    profile:
    let
      dir = claudeSource + "/skills/${profile}";
    in
    lib.optionals (builtins.pathExists dir) (
      lib.attrNames (lib.filterAttrs (_: type: type == "directory") (builtins.readDir dir))
    );
  skills = lib.genAttrs (skillsOf "common") (_: "common") // lib.genAttrs (skillsOf host.profile) (_: host.profile);
  claude = lib.mapAttrs (name: profile: ".claude/skills/${profile}/${name}") skills;
  portableDir = ../home/agents/skills;
  portable = lib.mapAttrs (name: _: "agents/skills/${name}") (
    lib.filterAttrs
      (name: type: type == "directory" && builtins.pathExists (portableDir + "/${name}/SKILL.md"))
      (builtins.readDir portableDir)
  );
  portableClashes = lib.intersectLists (lib.attrNames claude) (lib.attrNames portable);
  links = root: sources: lib.mapAttrs' (
    name: rel: lib.nameValuePair "${root}/skills/${name}" { source = linkHome rel; }
  ) sources;
  clashes = lib.intersectLists (skillsOf "common") (skillsOf host.profile);
  # This host's 1Password CLI by absolute path, which the generator puts in
  # place of a bare `op` in the local file's plugin options. As in
  # nix/vaults.nix: /usr/local/bin/op on macOS, and on wsl op.exe, looked up on
  # the Windows PATH the activation keeps; the generator's own PATH is fixed.
  opCli = if pkgs.stdenv.hostPlatform.isDarwin then "/usr/local/bin/op" else "\"$(command -v op.exe || echo op.exe)\"";
in
{
  home.file =
    lib.throwIf (clashes != [ ])
      "home/.claude/skills: ${lib.concatStringsSep ", " clashes} is in both common and ${host.profile}"
      (lib.throwIf (portableClashes != [ ])
        "Portable skills overlap Claude skills: ${lib.concatStringsSep ", " portableClashes}" (
          lib.listToAttrs (map (entry: lib.nameValuePair ".claude/${entry}" { source = linkHome ".claude/${entry}"; }) entries)
          // links ".claude" (claude // portable)
          // links ".agents" portable
          // lib.genAttrs [ ".codex/AGENTS.md" ".gemini/config/AGENTS.md" ] (_: {
            source = linkHome ".claude/rules/verification.md";
          })
        ));

  # The excalidraw-diagram skill's renderer drives the installed Google Chrome,
  # which only the Macs have (docs/design.md "Diagram renderer").
  home.packages =
    lib.optional (skills ? excalidraw-diagram && pkgs.stdenv.hostPlatform.isDarwin) (
      import ./excalidraw-renderer.nix { inherit pkgs; }
    )
    ++ lib.optional (skills ? print3d) (import ./print3d.nix { inherit pkgs; });

  # A regular file, not a home.file link: Claude Code and Orca write to it.
  # After opDocuments, so a wiped personal host merges the settings.local.json
  # that step restores in the same switch; work-mac has no such step.
  home.activation.claudeSettings = lib.hm.dag.entryAfter [ "writeBoundary" "opDocuments" ] ''
    run ${lib.optionalString (host.profile == "personal") "env DOTFILES_OP=${opCli} "}${lib.optionalString (host ? agentSigningKey) "env DOTFILES_AGENT_SIGNING_JSON=${../home/.claude/settings.agent-signing.json} "}${lib.getExe agents.claude-settings} settings ${host.profile} ${lib.escapeShellArg config.home.homeDirectory}${
      lib.optionalString (managedSettings != null) " ${lib.escapeShellArg managedSettings}"
    }
  '';

  home.activation.codexEnv = lib.mkIf (host ? agentSigningKey) (
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${agents.codex-env}/bin/codex-env ${../home/.claude/settings.agent-signing.json} ${lib.escapeShellArg "${config.home.homeDirectory}/.codex/config.toml"}
    ''
  );
}
