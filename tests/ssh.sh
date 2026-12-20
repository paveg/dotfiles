#!/usr/bin/env bash
# Check <config> (default nix/ssh_config), which nix/home.nix installs as
# ~/.ssh/config on macOS, with no Nix switch: ssh to GitHub goes through the
# 1Password agent's socket, and pve and ucg get their own blocks. On wsl git hands ssh to Windows instead, which
# tests/git.sh checks. OpenSSH expands ~ from the passwd entry, not $HOME, so
# a temporary HOME cannot stand in for the real one: the file is passed with
# -F, which also keeps /etc/ssh/ssh_config out, and the socket is expected
# under the passwd home. ssh -G only parses; nothing connects. Then ucg's
# password, with a stub ssh and op: the ssh function in .config/zsh/.zshenv
# sets SSH_ASKPASS to ucg-askpass for ucg alone, and ucg-askpass prints what op
# reads for a password prompt and answers no other prompt.
# tests/packages.sh checks that the built configuration installs the file.
# Usage: tests/ssh.sh [repo-dir]   (default: this checkout)
# Env: SSH_BIN overrides the ssh to test.
set -uo pipefail

repo_dir=$(cd "${1:-$(dirname "$0")/..}" && pwd)
config=$repo_dir/nix/ssh_config
ssh_bin=${SSH_BIN:-$(command -v ssh)}
passwd_home=$(python3 -c 'import os, pwd; print(pwd.getpwuid(os.getuid()).pw_dir)')
socket="$passwd_home/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"

work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

checks=0
failures=0

ok() { # <name>
  checks=$((checks + 1))
  echo "ok: $1"
}

fail() { # <name> <detail>
  checks=$((checks + 1))
  failures=$((failures + 1))
  echo "FAIL: $1: $2"
}

is() { # <name> <want> <got>
  if [[ $3 == "$2" ]]; then ok "$1"; else fail "$1" "want '$2', got '$3'"; fi
}

resolved() { # <host> <key>
  local out
  out=$(env -i HOME="$work_dir" PATH=/usr/bin:/bin "$ssh_bin" -F "$config" -G "$1" 2>&1) ||
    { tr '\n' ' ' <<<"$out" | cut -c1-200; return; }
  sed -n "s/^$2 //p" <<<"$out"
}

is identity-agent-github "$socket" "$(resolved github.com identityagent)"
# Every host, as 1Password's docs give it, not GitHub alone.
is identity-agent-any-host "$socket" "$(resolved host.example.invalid identityagent)"
# The pve block stays on pve.
is github-hostname github.com "$(resolved github.com hostname)"
is github-no-host-key-alias "" "$(resolved github.com hostkeyalias)"
is github-not-forced-root "$(id -un)" "$(resolved github.com user)"

# The Proxmox host on the LAN: only the 1Password key whose public half the
# IdentityFile names, no agent forwarding, and a host key pinned under its
# alias, so another machine at that address fails closed.
is pve-hostname 192.168.10.5 "$(resolved pve hostname)"
is pve-user root "$(resolved pve user)"
is pve-identity-agent "$socket" "$(resolved pve identityagent)"
# ssh -G prints the path as written, unexpanded.
is pve-identity-file '~/.ssh/pve_ed25519.pub' "$(resolved pve identityfile)"
is pve-identities-only yes "$(resolved pve identitiesonly)"
is pve-forward-agent no "$(resolved pve forwardagent)"
is pve-host-key-alias pve "$(resolved pve hostkeyalias)"
is pve-strict-host-key-checking true "$(resolved pve stricthostkeychecking)"

# The UniFi gateway takes a password only: no key is offered and the
# 1Password agent is not asked, so password auth is reached before the
# gateway's MaxAuthTries runs out.
is ucg-hostname 192.168.10.1 "$(resolved ucg hostname)"
is ucg-user root "$(resolved ucg user)"
is ucg-pubkey-authentication false "$(resolved ucg pubkeyauthentication)"
is ucg-preferred-authentications keyboard-interactive,password "$(resolved ucg preferredauthentications)"
is ucg-identity-agent none "$(resolved ucg identityagent)"

# The stub op prints a fake password, which shows where the answer comes from
# without a real one; the stub ssh prints what it was handed.
stub_dir=$work_dir/stub
mkdir -p "$stub_dir"
cat >"$stub_dir/op" <<'STUB'
#!/bin/sh
echo "op $*" >>"$STUB_LOG"
echo stub-password
STUB
cat >"$stub_dir/ssh" <<'STUB'
#!/bin/sh
echo "askpass=${SSH_ASKPASS-} require=${SSH_ASKPASS_REQUIRE-} args=$*"
STUB
chmod +x "$stub_dir/op" "$stub_dir/ssh"

askpass_run() { # <prompt>: stdout|exit status|op's calls
  local out status
  : >"$work_dir/op.log"
  out=$(env -i HOME="$work_dir" PATH="$stub_dir:/usr/bin:/bin" STUB_LOG="$work_dir/op.log" \
    "$repo_dir/home/.local/bin/ucg-askpass" "$1" 2>/dev/null)
  status=$?
  echo "$out|$status|$(cat "$work_dir/op.log")"
}

is ucg-askpass-password-prompt 'stub-password|0|op read op://Dotfiles/UCG Fiber SSH/password' \
  "$(askpass_run "root@192.168.10.1's password: ")"
is ucg-askpass-capital-prompt 'stub-password|0|op read op://Dotfiles/UCG Fiber SSH/password' \
  "$(askpass_run 'Password: ')"
is ucg-askpass-ignores-other-prompts '|1|' \
  "$(askpass_run 'Are you sure you want to continue connecting (yes/no/[fingerprint])? ')"

wrapped() { # <arg>...: what the ssh function hands ssh
  # shellcheck disable=SC2016 # zsh expands these, not bash
  env -i HOME="$work_dir" PATH=/usr/bin:/bin zsh -fc \
    'source "$1"; path=("$2" $path); shift 2; ssh "$@"' \
    zsh "$repo_dir/home/.config/zsh/.zshenv" "$stub_dir" "$@" 2>&1
}

is ucg-wrapper-sets-askpass \
  "askpass=ucg-askpass require=force args=ucg conntrack -L" \
  "$(wrapped ucg conntrack -L)"
is ucg-wrapper-other-host-untouched 'askpass= require= args=pve uptime' "$(wrapped pve uptime)"

echo "summary: $checks checks, $failures failed ($("$ssh_bin" -V 2>&1), config $config)"
if ((failures > 0)); then exit 1; fi
