#!/usr/bin/env bash
# Break one condition of nix/ssh_config, ucg-askpass or the ssh function in
# .config/zsh/.zshenv at a time and require the checks in
# tests/ssh.sh that cover it to fail. A surviving mutant means those checks
# prove nothing. Moving the pve block after Host * changes nothing ssh -G
# prints while no key is set in both, so that move has no mutant.
# Env: SSH_BIN is passed through to tests/ssh.sh.
set -euo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)

# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

copied=(nix/ssh_config home/.local/bin/ucg-askpass home/.config/zsh/.zshenv)
run_mutant() { # <dir> <check>... <file> <old> <new>
  local dir=$1 checks=$2 file=$3 old=$4 new=$5 path out
  for path in "${copied[@]}"; do
    mkdir -p "$dir/$(dirname "$path")"
    cp -p "$repo_dir/$path" "$dir/$path"
  done
  mutate_apply "$dir/$file" "$old" "$new" || return
  out=$("$repo_dir/tests/ssh.sh" "$dir" 2>&1) || true
  mutate_has_summary "$out" || return
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

expect_caught() { # <check>... <description> <old> <new>, in nix/ssh_config
  mutant "$2" run_mutant "$1" nix/ssh_config "$3" "$4"
}

expect_caught_in() { # <file> <check>... <description> <old> <new>
  mutant "$3" run_mutant "$2" "$1" "$4" "$5"
}

socket='"~/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"'

# The file is macOS's ssh config, read by macOS's own ssh, so every mutant runs
# there too.
mutate_runs_on='linux macos'

mutate_inputs nix/ssh_config tests/ssh.sh tests/mutate-ssh.sh tests/lib/ home/.local/bin/ucg-askpass home/.config/zsh/.zshenv
mutate_baseline 'the files as committed' "$repo_dir/tests/ssh.sh"

expect_caught 'identity-agent-github identity-agent-any-host pve-identity-agent' \
  'ssh uses whatever agent SSH_AUTH_SOCK names' \
  "  IdentityAgent $socket"$'\n' ''

expect_caught 'identity-agent-github identity-agent-any-host pve-identity-agent' 'the socket is the Linux 1Password one' \
  "$socket" '~/.1password/agent.sock'

expect_caught 'identity-agent-github identity-agent-any-host pve-identity-agent' \
  'the path loses its quotes and splits at the space' \
  "$socket" '~/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock'

expect_caught 'identity-agent-any-host pve-identity-agent' 'only GitHub goes through 1Password' \
  $'Host *\n' $'Host github.com\n'

expect_caught pve-identity-agent 'pve turns the agent off, and its value comes first' \
  $'  User root\n  IdentityFile' $'  User root\n  IdentityAgent none\n  IdentityFile'

expect_caught 'github-hostname github-no-host-key-alias github-not-forced-root' \
  'the pve block also matches github.com' \
  'Host pve' 'Host pve github.com'

expect_caught pve-hostname 'pve resolves to another address' '192.168.10.5' '192.168.10.6'
expect_caught pve-user 'pve logs in as the local user' $'  User root\n  IdentityFile' '  IdentityFile'
expect_caught pve-identity-file 'pve offers ssh'"'"'s default key files' $'  IdentityFile ~/.ssh/pve_ed25519.pub\n' ''
expect_caught pve-identities-only 'pve may be offered every key the agent holds' \
  'IdentitiesOnly yes' 'IdentitiesOnly no'
expect_caught pve-forward-agent 'pve gets the 1Password agent forwarded' 'ForwardAgent no' 'ForwardAgent yes'
expect_caught pve-host-key-alias 'the host key is pinned under the address, which another machine can take' \
  $'  HostKeyAlias pve\n' ''
expect_caught pve-strict-host-key-checking 'an unknown host key is offered for acceptance' \
  'StrictHostKeyChecking yes' 'StrictHostKeyChecking ask'

expect_caught ucg-hostname 'ucg resolves to another address' '192.168.10.1' '192.168.10.2'
expect_caught ucg-user 'ucg logs in as the local user' $'  User root\n  PubkeyAuthentication' '  PubkeyAuthentication'
expect_caught ucg-pubkey-authentication 'ucg is offered keys before the password' \
  $'  PubkeyAuthentication no\n' ''
expect_caught ucg-preferred-authentications 'ucg tries publickey first' \
  'PreferredAuthentications keyboard-interactive,password' 'PreferredAuthentications publickey,keyboard-interactive,password'
expect_caught ucg-identity-agent 'ucg asks the 1Password agent' $'  IdentityAgent none\n' ''

askpass=home/.local/bin/ucg-askpass
expect_caught_in "$askpass" ucg-askpass-password-prompt 'ucg-askpass reads another item' \
  'UCG Fiber SSH/password' 'UCG Fiber SSH/username'
expect_caught_in "$askpass" ucg-askpass-ignores-other-prompts 'ucg-askpass answers every prompt with the password' \
  '*assword*)' '*)'
expect_caught_in "$askpass" ucg-askpass-capital-prompt 'ucg-askpass misses the keyboard-interactive Password: prompt' \
  '*assword*)' "*'password:'*)"

zshenv=home/.config/zsh/.zshenv
expect_caught_in "$zshenv" ucg-wrapper-sets-askpass 'ssh ucg runs without the askpass' \
  'SSH_ASKPASS=ucg-askpass SSH_ASKPASS_REQUIRE=force command ssh' 'command ssh'
expect_caught_in "$zshenv" ucg-wrapper-sets-askpass 'ssh asks on the terminal when it has one' \
  'SSH_ASKPASS_REQUIRE=force' 'SSH_ASKPASS_REQUIRE=prefer'
expect_caught_in "$zshenv" ucg-wrapper-other-host-untouched 'every host gets the ucg password' \
  '[[ ${1-} == ucg ]]' '[[ -n ${1-} ]]'

mutate_finish
