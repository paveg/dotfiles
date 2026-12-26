#!/usr/bin/env bash
# Break one condition of the git files at a time and require the checks in
# tests/git.sh that cover it to fail. A surviving mutant means those checks
# prove nothing. Every check has a mutant here except setup-repositories,
# which guards this harness, and the no-profile checks, whose subject is git
# ignoring a missing include. Mutants of profiles/work.example/ stand for a
# work profile written the wrong way.
# Env: GIT_BIN is passed through to tests/git.sh.
set -euo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)

# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

# <file> is relative to a copy holding home/, profile/ (the work profile) and
# nix/agent-ssh-sign.sh and nix/agent-git-env.sh.
run_mutant() { # <dir> <check>... <file> <old> <new>
  local dir=$1 checks=$2 file=$3 old=$4 new=$5 out
  cp -R "$repo_dir/home" "$dir/home"
  cp -R "$repo_dir/profiles/work.example" "$dir/profile"
  mkdir -p "$dir/nix"
  cp "$repo_dir/nix/agent-ssh-sign.sh" "$repo_dir/nix/agent-git-env.sh" "$dir/nix/"
  mutate_apply "$dir/$file" "$old" "$new" || return
  out=$(AGENT_SIGN_SH="$dir/nix/agent-ssh-sign.sh" AGENT_GIT_ENV_SH="$dir/nix/agent-git-env.sh" "$repo_dir/tests/git.sh" "$dir/home" "$dir/profile" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

# macOS's file system folds case and its temporary directory sits behind a
# symlink, so the mutants graded by the case and symlink checks run there too.
expect_caught() { # <check>... <description> <file> <old> <new>
  if [[ $1 =~ other-case|behind-symlink ]]; then
    local mutate_runs_on='linux macos'
  fi
  mutant "$2" run_mutant "$1" "$3" "$4" "$5"
}

config=home/.config/git/config
include=profile/git/include.gitconfig
work_include=$'[include]\n  path = ~/.config/dots-work/git/include.gitconfig\n'
personal_include=$'[include]\n  path = ~/.config/git/personal.gitconfig\n'
platform_include=$'[include]\n  path = ~/.config/git/platform.gitconfig\n'
condition='"gitdir/i:github.com/example-org/"'

# tests/git.sh reads each identity four ways; a mutant must fail all of them.
all_modes() { # <check>...
  local check
  for check; do printf '%s ' "$check" "$check-pwd" "$check-C" "$check-C-pwd"; done
}

# tests/git.sh reaches the mixed-case org directory under the pattern's
# spelling only where the file system ignores case.
mkdir "$mutate_dir/Fold"
folded_never_included= folded_key_missing= folded_case_kept=
if [[ -d $mutate_dir/fold ]]; then
  folded_never_included=$(all_modes org-dir-other-case-reached-as-pattern-name org-dir-other-case-reached-as-pattern-email)
  folded_key_missing=$(all_modes org-dir-other-case-reached-as-pattern-signing-key)
  # git matches the pattern's spelling when PWD names it.
  folded_case_kept='org-dir-other-case-reached-as-pattern-email org-dir-other-case-reached-as-pattern-email-C
    org-dir-other-case-reached-as-pattern-email-C-pwd'
fi

mutate_inputs home profiles/work.example nix/agent-ssh-sign.sh nix/agent-git-env.sh tests/git.sh tests/mutate-git.sh tests/lib/
mutate_baseline 'the files as committed' "$repo_dir/tests/git.sh"

expect_caught "$(all_modes personal-repo-name personal-repo-email personal-worktree-in-org-dir-name \
  outside-any-repo-name outside-any-repo-email no-profile-org-repo-name no-profile-org-repo-email \
  personal-worktree-in-org-dir-signing-key outside-any-repo-signing-key no-profile-org-repo-signing-key)" \
  'the personal identity is never included' \
  "$config" "$personal_include" ''

expect_caught personal-identity-set 'the personal identity has no email' \
  home/.config/git/personal.gitconfig '  email = pavegy@gmail.com' ''

expect_caught work-identity-set 'the example work identity is the personal one' \
  profile/git/work.gitconfig 'email = work@example.com' 'email = pavegy@gmail.com'

expect_caught "work-signing-key-set $(all_modes work-repo-signing-key work-worktree-inside-signing-key \
  work-worktree-outside-signing-key org-dir-other-case-signing-key repos-behind-symlink-signing-key) \
  $folded_key_missing" \
  'the example work profile sets no signing key, so work commits are signed with the personal one' \
  profile/git/work.gitconfig '  signingkey = ssh-ed25519 AAAAPLACEHOLDER-work-signing-public-key' ''

expect_caught "$(all_modes work-repo-name work-repo-email work-worktree-inside-name work-worktree-inside-email \
  work-worktree-outside-name work-worktree-outside-email org-dir-other-case-name org-dir-other-case-email \
  repos-behind-symlink-name repos-behind-symlink-email) $folded_never_included" \
  'the work profile is never included' \
  "$config" "$work_include" ''

expect_caught "$(all_modes work-repo-email work-worktree-inside-email work-worktree-outside-email \
  work-repo-signing-key)" \
  'the work profile is included before the personal identity, which then wins' \
  "$config" "$personal_include$platform_include$work_include" "$work_include$personal_include$platform_include"

expect_caught "$(all_modes work-repo-email work-worktree-outside-email)" \
  'the work profile is included from a path the profile does not use' \
  "$config" '~/.config/dots-work/git/include.gitconfig' '~/.config/dots-work/include.gitconfig'

expect_caught "$(all_modes personal-repo-email personal-worktree-in-org-dir-email outside-any-repo-email \
  personal-repo-signing-key personal-worktree-in-org-dir-signing-key outside-any-repo-signing-key)" \
  'the work identity is included for every repository' \
  "$config" '~/.config/dots-work/git/include.gitconfig' '~/.config/dots-work/git/work.gitconfig'

expect_caught "$(all_modes work-repo-email work-worktree-inside-email work-worktree-outside-email)" \
  'the org directory pattern has no trailing slash, so it matches no repository below it' \
  "$include" 'example-org/"]' 'example-org"]'

expect_caught "$(all_modes work-worktree-inside-email work-worktree-outside-email)" \
  'the condition matches only a main checkout'"'"'s .git, which no linked worktree has as its gitdir' \
  "$include" "$condition" '"gitdir/i:github.com/example-org/*/.git"'

expect_caught "$(all_modes work-repo-email work-worktree-inside-email work-worktree-outside-email)" \
  'the condition is a branch name, which says nothing about where a repository lives' \
  "$include" "$condition" '"onbranch:example-org/"'

expect_caught "$(all_modes org-dir-other-case-name org-dir-other-case-email) $folded_case_kept" \
  'the condition keeps case, so an org directory cloned as Example-Org stays personal' \
  "$include" "$condition" '"gitdir:github.com/example-org/"'

# With PWD naming ~/repos, git matches the anchored pattern on that path.
expect_caught 'repos-behind-symlink-email repos-behind-symlink-email-C repos-behind-symlink-email-C-pwd' \
  'the condition is anchored at ~/repos, which git -C and a run without PWD see only as its physical path' \
  "$include" "$condition" '"gitdir/i:~/repos/github.com/example-org/"'

expect_caught ignore-claude-worktrees 'the global ignore leaves agent worktrees in git status' \
  home/.config/git/ignore $'.claude/worktrees/\n' ''

expect_caught ignore-claude-worktrees 'the global ignore is read from somewhere else' \
  "$config" 'excludesFile = ~/.config/git/ignore' 'excludesFile = ~/.config/git/ignore.missing'

expect_caught ignore-os-editor-files-.DS_Store 'the global ignore leaves .DS_Store in git status' \
  home/.config/git/ignore $'.DS_Store\n' ''
expect_caught ignore-os-editor-files-file~ 'the global ignore leaves editor backups in git status' \
  home/.config/git/ignore $'*~\n' ''
expect_caught ignore-os-editor-files-xcuserdata/file 'the global ignore leaves Xcode user state in git status' \
  home/.config/git/ignore $'xcuserdata/\n' ''
expect_caught default-rebase.autoStash 'a rebase stops on a dirty tree' \
  "$config" '  autoStash = true' '  autoStash = false'
expect_caught default-pull.ff 'a pull may make a merge commit of its own' \
  "$config" '  ff = only' '  ff = true'
expect_caught default-merge.conflictStyle 'conflicts show no base' \
  "$config" '  conflictStyle = zdiff3' '  conflictStyle = merge'
expect_caught ghq-root 'ghq clones somewhere other than ~/repos' \
  "$config" 'root = ~/repos' 'root = ~/ghq'

darwin=home/.config/git/darwin.gitconfig
wsl=home/.config/git/wsl.gitconfig

expect_caught 'signing-format-darwin signing-format-wsl' 'git signs with gpg rather than an SSH key' \
  "$config" $'[gpg]\n  format = ssh\n' ''

expect_caught 'signing-commits-darwin signing-commits-wsl' 'commits are not signed unless asked' \
  "$config" 'gpgsign = true' 'gpgsign = false'

expect_caught 'signing-key-is-public-key-darwin signing-key-is-public-key-wsl' \
  'the signing key is a key file on disk' \
  home/.config/git/personal.gitconfig \
  'signingkey = ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC3c+G4Y5+gaeYYtfSQUE/7p4RtsQdfrKi4a8aRiN4Wn' \
  'signingkey = ~/.ssh/id_ed25519.pub'

expect_caught 'signing-program-darwin signing-program-darwin-work-repo signing-program-wsl ssh-command-wsl' \
  'the platform file is never included' \
  "$config" "$platform_include" ''

expect_caught 'signing-program-darwin signing-program-darwin-work-repo' 'macOS signs with plain ssh-keygen instead of the 1Password signer' \
  "$darwin" 'program = /Applications/1Password.app/Contents/MacOS/op-ssh-sign' 'program = ssh-keygen'

expect_caught signing-program-wsl 'wsl signs with the Linux side, where 1Password has no agent' \
  "$wsl" '  program = op-ssh-sign-wsl.exe' ''

expect_caught ssh-command-wsl 'wsl runs the Linux ssh, which cannot reach 1Password on Windows' \
  "$wsl" '  sshCommand = ssh.exe' ''

expect_caught ssh-command-darwin 'macOS hands ssh to a Windows binary' \
  "$darwin" '[gpg "ssh"]' $'[core]\n  sshCommand = ssh.exe\n[gpg "ssh"]'

expect_caught 'work-credential-from-ghtkn work-credential-sends-owner work-credential-drops-system-helper
    personal-credential-from-ghtkn personal-credential-sends-owner personal-credential-drops-system-helper
    no-profile-credential-from-ghtkn' \
  'no repository gets a credential helper' \
  "$config" $'  helper = !ghtkn git-credential\n' ''

expect_caught 'work-credential-drops-system-helper personal-credential-drops-system-helper' \
  'an earlier helper, such as osxkeychain, answers before ghtkn' \
  "$config" $'  helper =\n  helper = !ghtkn' '  helper = !ghtkn'

expect_caught 'work-credential-sends-owner personal-credential-sends-owner' \
  'ghtkn never learns the owner, so work pushes get the read app' \
  "$config" $'  useHttpPath = true\n' ''

expect_caught 'work-credential-other-host-skips-ghtkn personal-credential-other-host-skips-ghtkn' \
  'ghtkn is asked for a host other than GitHub' \
  "$config" '[credential "https://github.com"]' '[credential]'

expect_caught 'work-ghtkn-gh-app-defined work-ghtkn-push-app' 'gh-app names an app ghtkn.yaml does not define' \
  profile/ghtkn/gh-app 'example-org/write' 'example-org/writer'

expect_caught work-ghtkn-push-app 'no app claims the work org, so pushes get the default app' \
  profile/ghtkn/ghtkn.yaml $'    git_owners:\n      - example-org\n' ''

agent_commit='agent-commit-signed agent-signer-sign-env agent-commit-verifies'
agent_selects='agent-signing-key-dotfiles agent-signing-program-dotfiles agent-signing-key-app agent-signing-program-app'
expect_caught "$agent_selects $agent_commit" \
  'the launcher includes no file' nix/agent-git-env.sh '"GIT_CONFIG_KEY_$agent_git_n=include.path"' '"GIT_CONFIG_KEY_$agent_git_n=include.pathx"'

expect_caught 'agent-env-keeps-caller-entries-dotfiles agent-env-keeps-caller-entries-app' \
  'the launcher writes slot 0 over the caller'"'"'s entries' nix/agent-git-env.sh 'agent_git_n=${GIT_CONFIG_COUNT:-0}' 'agent_git_n=0'

expect_caught 'agent-env-count-02 agent-env-count-08 agent-env-count-010' \
  'the launcher indexes the count as written' nix/agent-git-env.sh 'agent_git_n=$((10#$agent_git_n))' ':'

expect_caught 'agent-env-count-08 agent-env-count-010' 'the launcher reads a leading 0 as octal' \
  nix/agent-git-env.sh 'agent_git_n=$((10#$agent_git_n))' 'agent_git_n=$((agent_git_n))'

expect_caught agent-env-refuses-count-2147483647 'the launcher appends past the last slot git reads' \
  nix/agent-git-env.sh ' || ((10#$agent_git_n >= 2147483647))' ''

expect_caught 'agent-env-refuses-count-2147483647 agent-env-refuses-count-99999999999' \
  'the launcher runs the CLI with any count' \
  nix/agent-git-env.sh 'if [[ ! $agent_git_n =~ ^[0-9]{1,10}$ ]] || ((10#$agent_git_n >= 2147483647)); then' 'if false; then'

expect_caught "$agent_selects $agent_commit" 'the launcher fills a slot but does not count it' \
  nix/agent-git-env.sh '"GIT_CONFIG_COUNT=$((agent_git_n + 1))"' '"GIT_CONFIG_COUNT=$agent_git_n"'

expect_caught "agent-signing-key-dotfiles agent-signing-key-app $agent_commit" \
  'agent.gitconfig names a key that is not the handle' \
  home/.config/git/agent.gitconfig 'id_ecdsa_sk_rk_agent-signing' 'id_ecdsa_sk'

expect_caught "agent-signing-program-dotfiles agent-signing-program-app $agent_commit" \
  'agent.gitconfig selects the key but leaves the 1Password signer' \
  home/.config/git/agent.gitconfig $'[gpg "ssh"]\n  program = ~/.local/bin/agent-ssh-sign\n' ''

expect_caught 'agent-signer-refuses-other-key agent-signer-refuses-missing-key' \
  'the signer signs with any key' \
  nix/agent-ssh-sign.sh '[[ $got == "$fingerprint" ]] || refuse' ': || refuse'

expect_caught agent-signer-refuses-other-key 'the signer trusts the .pub beside the key' \
  nix/agent-ssh-sign.sh '-y -f "$6" 2>/dev/null | "$ssh_keygen" -l -f -' '-l -f "$6"'

expect_caught agent-signer-sign-env 'the signer runs ssh-keygen without the Secure Enclave provider' \
  nix/agent-ssh-sign.sh 'SSH_SK_PROVIDER=/usr/lib/ssh-keychain.dylib exec' 'exec'

expect_caught 'agent-signer-refuses-compact-mode agent-signer-refuses-literal-key agent-signer-refuses-other-namespace
  agent-signer-refuses-extra-option agent-signer-refuses-other-mode agent-signer-refuses-verify-without-time
  agent-signer-refuses-stdin-payload agent-signer-refuses-dash-payload agent-signer-refuses-stdin-key
  agent-signer-refuses-path-as-mode' \
  'the signer passes any other form to ssh-keygen' \
  nix/agent-ssh-sign.sh 'refuse "not a form git uses"' 'exec "$ssh_keygen" "$@"'

expect_caught 'agent-signer-refuses-stdin-payload agent-signer-refuses-dash-payload' \
  'the signer signs stdin when the payload is an option or "-"' \
  nix/agent-ssh-sign.sh ' && $7 != -* ]]' ' ]]'

expect_caught agent-signer-refuses-stdin-key 'the signer reads the key from stdin' \
  nix/agent-ssh-sign.sh ' && $6 != -* &&' ' &&'

expect_caught agent-signer-refusals-name-no-path 'a refusal echoes the arguments it was given' \
  nix/agent-ssh-sign.sh 'refuse "not a form git uses"' 'refuse "not a form git uses: $*"'

expect_caught 'agent-signer-sign-env agent-signer-verify-env agent-signer-check-env' \
  'the signer keeps the caller'"'"'s ssh-agent' \
  nix/agent-ssh-sign.sh 'unset SSH_AUTH_SOCK SSH_SK_PROVIDER' 'unset SSH_SK_PROVIDER'

expect_caught 'agent-signer-verify-env agent-signer-check-env' \
  'verification gets the caller'"'"'s provider' \
  nix/agent-ssh-sign.sh 'unset SSH_AUTH_SOCK SSH_SK_PROVIDER' 'unset SSH_AUTH_SOCK'

expect_caught agent-signer-refusal-names-no-path 'a refusal names the key'"'"'s path' \
  nix/agent-ssh-sign.sh 'refuse "the key'"'"'s fingerprint is '"'"'$got'"'"', not $fingerprint"' 'refuse "$6 is not $fingerprint"'

mutate_finish
