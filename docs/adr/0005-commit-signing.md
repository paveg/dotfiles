# ADR 0005: Commit signing with 1Password, decided by measurement

- Status: Accepted, with a measurement gate; amended 2026-11-30 (commits made while nobody is at the desk) and 2026-12-22 (agents sign with a Secure Enclave key on `personal-mac`)
- Date: 2026-11-25

## Context

Commits are signed with an SSH key held in 1Password. By default, the 1Password SSH agent asks for approval per key and per application. An approval lasts until 1Password locks or quits; only an approval given for a set time survives a lock, and then only unlocking is asked again. Running many agents in parallel opens many terminals, so approvals could become frequent. Keeping the signing key on disk would remove prompts but contradicts the goal of keeping secrets off disk.

## Decision

- Sign with 1Password. No signing key on disk.
- Reduce prompts: unlock with Touch ID, limit offered keys with `agent.toml`, reuse SSH connections with `ControlMaster` / `ControlPersist`, never call `op` at shell start-up, and use ghtkn tokens for GitHub API work.
- Measure: run 5 agents in parallel in Orca for an hour and count 1Password prompts.
- If the count is unacceptable, switch to the fallback: agents commit unsigned in their worktrees, and the commits are re-signed before they reach a pull request. GitHub's squash merge cannot replace re-signing: with "require signed commits" on the default branch, unsigned commits on the head branch can block the squash merge even though GitHub would sign the final commit, and the documented fix is to rewrite and sign them. That change also relaxes the `--no-gpg-sign` deny rule for agent worktrees, and keeps "require signed commits" on the default branch (see ADR 0007). The same fallback covers commits made while the host is unattended and 1Password is locked.
- If re-signing at the desk becomes the bottleneck for unattended work, add a second key used only for those commits: created in the Secure Enclave (Secretive), so it cannot be exported, and registered on GitHub as a signing key only, so it cannot authenticate or push. Adopt it only after measuring that it signs while the screen is locked.

- Amendment, 2026-11-30: a commit made while nobody is at the desk to approve a 1Password signature goes through `scripts/remote-commit.sh`, which commits the staged changes with GraphQL `createCommitOnBranch`, so GitHub signs it, instead of the unsigned-then-re-signed fallback above. It came up when a commit failed with `1Password: failed to fill whole buffer` and the owner was away. The objection that kept this alternative out, that local git hooks do not run, is met by running them: the script runs `git hook run` for `pre-commit` and `commit-msg` before it sends anything, and then runs `gitleaks git --staged` itself and refuses when gitleaks is missing, because a clone without `lefthook install` has no pre-commit hook and the repository is public the moment GitHub has the commit. It refuses what the mutation cannot express (a new executable file, a mode change, a symlink or submodule) and the default branch, and moves HEAD to the new commit only when its tree is the index's. A GitHub-signed commit shows only that the holder of a ghtkn token made it, not that the owner approved it, so the gate to `main` is the merge of a pull request: paveg/gh-infra#55 adds a `pull_request` rule to the default-branch ruleset, so that a signed commit whose checks passed cannot be fast-forwarded onto `main` with a ref update.

- Amendment, 2026-12-22: on `personal-mac`, agents sign with a second key held in the Secure Enclave, the stage the decision above reserved for when signing at the desk holds up unattended work; people keep the 1Password key.
  - Stage 1, the hour of five agents counting prompts, was skipped: unattended signing had already failed (`failed to fill whole buffer`, above), and once agents use their own key they never reach 1Password, so the count could not change the choice.
  - The key is made by macOS itself, not Secretive, so the signing path has no third-party software: `sc_auth create-ctk-identity -l agent-signing -k p-256-ne -t none`, then `ssh-keygen -w /usr/lib/ssh-keychain.dylib -K` writes a handle to `~/.config/git/agent-signing/id_ecdsa_sk_rk_agent-signing`. `sc_auth`, `/usr/lib/ssh-keychain.dylib` and `/usr/bin/ssh-keygen` sit on the sealed system volume (measured on macOS 27.3, OpenSSH_10.6p1). There is no agent socket, so the key signs only for a process that names the handle; Secretive runs an ssh-agent that any holder of `SSH_AUTH_SOCK` could also authenticate with.
  - Measured on `personal-mac`: `sc_auth export-ctk-identity` refuses the key ("hardware bounded and cannot be exported"), and with the screen locked 17 probes over 8 minutes each signed, committed and passed `git verify-commit`, with no prompt. Display sleep was not told apart from the lock.
  - Cost: `sc_auth`'s use for SSH is thinly documented, and a macOS update could change it. So the signer fails closed, and `scripts/remote-commit.sh` stays the fallback.
  - Selection is by actor, not directory: `includeIf "gitdir:"` cannot tell an agent's worktree from a person's, because a linked worktree's git directory is the main checkout's `.git/worktrees/<name>` (measured). Claude Code's settings and Codex's `[shell_environment_policy]` set `GIT_CONFIG_COUNT=1`, `include.path=~/.config/git/agent.gitconfig`, which sets `user.signingkey` to the handle and `gpg.ssh.program` to the signer together. Neither setting can append to an existing `GIT_CONFIG_COUNT`; none is set today.
  - The signer (`nix/agent-ssh-sign.sh`) signs only with the key whose fingerprint `hosts/personal-mac.nix` pins (`agentSigningKey`), read from the private file, not a `.pub` beside it. It guards against a wrong or missing key, not against an agent, which can call `ssh-keygen` itself.
  - The routing is a convention, not a boundary: an agent that drops the environment or passes `-c` gets the 1Password key, which still needs Touch ID. Any process of the owner's can sign with the Secure Enclave key without a prompt, so a Verified commit from it shows that a process on `personal-mac` made it, as a commit from `remote-commit.sh` shows that a ghtkn token holder did; the gate to `main` stays the pull request.
  - GitHub registers the key as a Signing key only, titled `agent-signing personal-mac`, never as an authentication key; GitHub accepts one key in both roles, so `/user/keys` must not list it. GitHub transport stays HTTPS with ghtkn (ADR 0004), and the key is in no `authorized_keys`.
  - Key loss or rotation (a reinstall or a new Mac loses the Secure Enclave key): create a new identity and handle as above, put its fingerprint in `agentSigningKey`, switch, register the new public key as a Signing key, then delete the old one on GitHub. Until then the signer refuses and agents fall back to `remote-commit.sh`.

## Consequences

- The signing key never leaves 1Password.
- Agents on `personal-mac` sign unattended with a second key that macOS keeps in the Secure Enclave; a reinstall loses it, and the signer then refuses until a new key is pinned (amendment 2026-12-22).
- `op-ssh-sign` needs the GUI to unlock, so headless sessions cannot sign.
- Whether each signature prompts or reuses the agent approval is not documented; the measurement answers it in practice.

## Alternatives considered

- **Signing key on disk**: no prompts, but contradicts keeping secrets off disk. Rejected.
- **Signing key in an environment variable**: every process the agent starts inherits it, and one `env` prints it. A leaked key signs from anywhere until it is removed from GitHub. An agent socket (`SSH_AUTH_SOCK`) is different: the agent can ask for a signature but cannot read the key. Rejected.
- **Secure Enclave key registered for authentication as well as signing**: any agent on the host could then also authenticate and push with it, with no approval. Rejected in favour of the signing-only key above.
- **Commits through GitHub's API, signed by GitHub**: GraphQL `createCommitOnBranch` commits are signed by GitHub "if supported", as the authenticated user, user tokens included; REST commits are signed only when authenticated as a GitHub App or bot. Either way the agent sends file contents to the API instead of running `git commit`, so local git hooks do not run. Not pursued at first; adopted for commits made while nobody is at the desk, with the hooks run by the script (see the amendment above).
- **Unsigned agent commits from day one**: needs a change to the `--no-gpg-sign` deny rule and to review habits before there is evidence that prompts are a problem. Deferred to the fallback.
