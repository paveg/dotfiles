#!/usr/bin/env bash
# Check the git files in <home-dir> (default home/) in a temporary HOME, with no
# Nix switch: a repository resolves the personal identity and signing key, and
# one under the work org's directory, spelled in either case or reached through
# a symlinked ~/repos, or a linked worktree of one wherever it lives, resolves
# the work profile's, and commits are signed through 1Password's signer for
# the OS. Every repository, personal or work, asks ghtkn for HTTPS credentials
# on GitHub and no other host, with the repository owner, ahead of any system
# helper, and the work ghtkn.yaml defines the app gh-app names and gives it
# the work org's pushes.
# The work side comes from <work-profile-dir> (default
# profiles/work.example/), placed where the work profile lives on work-mac.
# tests/packages.sh checks that the built configuration links these files.
# Repositories are set up with no global config, so only the queries read the
# files under test. git ships no switch for this, so the check without a work
# profile has no mutant: git itself is what ignores the missing include.
# On a host with an agent signing key, agents' git runs after
# nix/agent-git-env.sh, which includes agent.gitconfig in the next free
# GIT_CONFIG_* slot; that selects the key and the signer nix/agent-ssh-sign.sh,
# which runs only git's argument forms, refuses any other key, and keeps the
# ssh-agent and the provider out of every call but signing.
# Usage: tests/git.sh [home-dir] [work-profile-dir]
# Env: GIT_BIN overrides the git to test; AGENT_SIGN_SH and AGENT_GIT_ENV_SH
#      the signer and launcher scripts.
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
home_src=${1:-$repo_dir/home}
profile_src=${2:-$repo_dir/profiles/work.example}
git_bin=${GIT_BIN:-$(command -v git)}
agent_sign_sh=${AGENT_SIGN_SH:-$repo_dir/nix/agent-ssh-sign.sh}
agent_git_env_sh=${AGENT_GIT_ENV_SH:-$repo_dir/nix/agent-git-env.sh}
# The org directory that profiles/work.example/ names, and the same name in
# the other case that ghq keeps when the clone URL spells it that way.
work_org=example-org
work_org_other_case=Example-Org

# The physical path, as a real HOME is: on macOS mktemp's /var is a symlink,
# and git compares a PWD-named path with ~ resolved to the physical HOME.
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
work_dir=$(cd "$work_dir" && pwd -P)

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

# The git files that nix/home.nix links, under the names it links them to:
# <platform>.gitconfig (darwin or wsl) becomes platform.gitconfig.
new_home() { # <name> <platform>
  local home=$work_dir/$1 file
  mkdir -p "$home/.config/git"
  for file in config ignore personal.gitconfig agent.gitconfig; do
    cp "$home_src/.config/git/$file" "$home/.config/git/$file" 2>/dev/null || :
  done
  cp "$home_src/.config/git/$2.gitconfig" "$home/.config/git/platform.gitconfig" 2>/dev/null || :
  echo "$home"
}

add_work_profile() { # <home>
  mkdir -p "$1/.config/dots-work"
  cp -R "$profile_src/." "$1/.config/dots-work/"
}

# The files under test: the global config in <home>, nothing from /etc. With
# with_pwd set, PWD names the directory as reached, as an interactive shell
# sets it; git then matches includeIf against that path, not only the
# physical one.
git_at() { # <home> <dir> <git-arg>...
  local home=$1 dir=$2
  shift 2
  (cd "$dir" && env -i HOME="$home" PATH=/usr/bin:/bin GIT_CONFIG_NOSYSTEM=1 \
    ${with_pwd:+"PWD=$PWD"} ${agent_env[@]+"${agent_env[@]}"} "${git_run:-$git_bin}" "$@")
}

# Setup only: no global config at all, so creating a repository depends on
# none of the files under test.
git_setup() { # <dir> <git-arg>...
  local dir=$1
  shift
  (cd "$dir" && env -i HOME="$work_dir" PATH=/usr/bin:/bin GIT_CONFIG_NOSYSTEM=1 \
    GIT_CONFIG_GLOBAL=/dev/null "$git_bin" -c user.name=setup -c user.email=setup@example.invalid \
    "$@") >/dev/null 2>&1
}

make_repo() { # <dir>
  mkdir -p "$1"
  git_setup "$1" init -q && git_setup "$1" commit -q --allow-empty -m init
}

add_worktree() { # <repo> <worktree-dir> <branch>
  mkdir -p "$(dirname "$2")"
  git_setup "$1" worktree add -q -b "$3" "$2"
}

# Each identity is read four ways: from <dir> and through git -C from <home>,
# each without PWD (as env -i runs git) and with it, as a shell sets it.
identity_is() { # <name> <home> <dir> <want-name> <want-email> <want-signing-key>
  local name=$1 home=$2 dir=$3 suffix field got with_pwd
  local -a want=("$4" "$5" "$6") keys=(user.name user.email user.signingkey) labels=(name email signing-key)
  for suffix in '' -pwd -C -C-pwd; do
    with_pwd=
    [[ $suffix == *pwd ]] && with_pwd=1
    for field in 0 1 2; do
      if [[ $suffix == -C* ]]; then
        got=$(git_at "$home" "$home" -C "$dir" config --get "${keys[field]}" 2>&1)
      else
        got=$(git_at "$home" "$dir" config --get "${keys[field]}" 2>&1)
      fi
      is "$name-${labels[field]}$suffix" "${want[field]}" "$got"
    done
  done
}

file_value() { # <file> <key>
  "$git_bin" config --file "$1" --get "$2" 2>/dev/null
}

personal_name=$(file_value "$home_src/.config/git/personal.gitconfig" user.name)
personal_email=$(file_value "$home_src/.config/git/personal.gitconfig" user.email)
work_name=$(file_value "$profile_src/git/work.gitconfig" user.name)
work_email=$(file_value "$profile_src/git/work.gitconfig" user.email)
personal_key=$(file_value "$home_src/.config/git/personal.gitconfig" user.signingkey)
work_key=$(file_value "$profile_src/git/work.gitconfig" user.signingkey)
# An identity that is missing on both sides would compare equal.
if [[ -n $personal_name && -n $personal_email ]]; then
  ok personal-identity-set
else
  fail personal-identity-set "personal.gitconfig gives name '$personal_name', email '$personal_email'"
fi
if [[ -n $work_name && -n $work_email && $work_email != "$personal_email" ]]; then
  ok work-identity-set
else
  fail work-identity-set "work.gitconfig gives name '$work_name', email '$work_email'"
fi
# Without its own key, a work commit is signed with the personal key, which
# GitHub shows as Unverified when the work email belongs to another account.
if [[ -n $work_key && $work_key != "$personal_key" ]]; then
  ok work-signing-key-set
else
  fail work-signing-key-set "work.gitconfig gives user.signingkey '$work_key'"
fi

home=$(new_home work-host darwin)
add_work_profile "$home"
org_dir=$home/repos/github.com/$work_org
work_repo=$org_dir/app
personal_repo=$home/repos/github.com/paveg/dotfiles
make_repo "$work_repo"
make_repo "$personal_repo"
# Where Claude Code puts its worktrees, somewhere outside the org directory,
# and a personal repository's worktree that sits inside the org directory.
add_worktree "$work_repo" "$work_repo/.claude/worktrees/agent" agent
add_worktree "$work_repo" "$home/elsewhere/app-wt" outside
add_worktree "$personal_repo" "$org_dir/dotfiles-wt" stray
if [[ -d $work_repo/.claude/worktrees/agent && -d $home/elsewhere/app-wt && -d $org_dir/dotfiles-wt ]]; then
  ok setup-repositories
else
  fail setup-repositories "git could not create the repositories under $home"
fi

work=("$work_name" "$work_email" "$work_key")
personal=("$personal_name" "$personal_email" "$personal_key")
identity_is work-repo "$home" "$work_repo" "${work[@]}"
identity_is work-worktree-inside "$home" "$work_repo/.claude/worktrees/agent" "${work[@]}"
identity_is work-worktree-outside "$home" "$home/elsewhere/app-wt" "${work[@]}"
identity_is personal-repo "$home" "$personal_repo" "${personal[@]}"
# The include follows the repository, not the directory the worktree sits in.
identity_is personal-worktree-in-org-dir "$home" "$org_dir/dotfiles-wt" "${personal[@]}"
identity_is outside-any-repo "$home" "$home" "${personal[@]}"

# ghq keeps the clone URL's case, and GitHub org names ignore case, so the
# org directory on disk may differ in case from the profile's pattern.
mixed=$(new_home mixed-case-host darwin)
add_work_profile "$mixed"
make_repo "$mixed/repos/github.com/$work_org_other_case/app"
identity_is org-dir-other-case "$mixed" "$mixed/repos/github.com/$work_org_other_case/app" "${work[@]}"
# Where the file system ignores case (APFS by default), the same repository
# can also be reached under the pattern's spelling.
if [[ -d $mixed/repos/github.com/$work_org/app ]]; then
  identity_is org-dir-other-case-reached-as-pattern "$mixed" "$mixed/repos/github.com/$work_org/app" "${work[@]}"
fi

# ~/repos kept on another volume behind a symlink: without PWD, git sees only
# the physical path, which does not start with ~/repos.
linked=$(new_home symlinked-repos-host darwin)
add_work_profile "$linked"
mkdir -p "$work_dir/volume/repos"
ln -s "$work_dir/volume/repos" "$linked/repos"
make_repo "$work_dir/volume/repos/github.com/$work_org/app"
identity_is repos-behind-symlink "$linked" "$linked/repos/github.com/$work_org/app" "${work[@]}"

# Agent worktrees stay out of every repository's status.
if git_at "$home" "$personal_repo" check-ignore -q .claude/worktrees/agent/file; then
  ok ignore-claude-worktrees
else
  fail ignore-claude-worktrees "the global ignore does not cover .claude/worktrees/"
fi
for ignored in dir/.DS_Store dir/._file dir/file.swp dir/file~ dir/xcuserdata/file; do
  if git_at "$home" "$personal_repo" check-ignore -q "$ignored"; then
    ok "ignore-os-editor-files-${ignored#dir/}"
  else
    fail "ignore-os-editor-files-${ignored#dir/}" "the global ignore does not cover $ignored"
  fi
done
is ghq-root '~/repos' "$(git_at "$home" "$home" config --get ghq.root 2>&1)"
# The defaults every repository gets, from the global config alone.
for setting in init.defaultBranch=main fetch.prune=true push.autoSetupRemote=true pull.ff=only \
  rebase.autoSquash=true rebase.autoStash=true rerere.enabled=true merge.conflictStyle=zdiff3 \
  diff.algorithm=histogram diff.colorMoved=default; do
  is "default-${setting%%=*}" "${setting#*=}" "$(git_at "$home" "$home" config --get "${setting%%=*}" 2>&1)"
done

# A personal host has no work profile: the include of the missing file is
# ignored, and a repository under the org directory stays personal.
bare=$(new_home personal-host wsl)
make_repo "$bare/repos/github.com/$work_org/app"
identity_is no-profile-org-repo "$bare" "$bare/repos/github.com/$work_org/app" "${personal[@]}"
if out=$(git_at "$bare" "$bare" config --list 2>&1); then
  ok no-profile-config-reads
else
  fail no-profile-config-reads "$(tr '\n' ' ' <<<"$out" | cut -c1-200)"
fi

# Commits are signed with an SSH key that 1Password holds, through its signer:
# a program in the app on macOS, the Windows signer on wsl, which also hands
# ssh to Windows. Nothing is signed here; this reads what a commit would use.
config_at() { # <home> <dir> <key>
  git_at "$1" "$2" config --get "$3" 2>&1
}
for platform in darwin wsl; do
  case $platform in
  darwin) at=$home repo=$personal_repo ;;
  wsl) at=$bare repo=$bare/repos/github.com/$work_org/app ;;
  esac
  is "signing-format-$platform" ssh "$(config_at "$at" "$repo" gpg.format)"
  is "signing-commits-$platform" true "$(config_at "$at" "$repo" commit.gpgsign)"
  # The public key itself, which 1Password matches to its private key, rather
  # than the path of a key file on disk.
  key=$(config_at "$at" "$repo" user.signingkey)
  if [[ $key == "ssh-ed25519 "* ]]; then
    ok "signing-key-is-public-key-$platform"
  else
    fail "signing-key-is-public-key-$platform" "user.signingkey is '$key'"
  fi
done
is signing-program-darwin /Applications/1Password.app/Contents/MacOS/op-ssh-sign \
  "$(config_at "$home" "$personal_repo" gpg.ssh.program)"
is signing-program-darwin-work-repo /Applications/1Password.app/Contents/MacOS/op-ssh-sign \
  "$(config_at "$home" "$work_repo" gpg.ssh.program)"
# A bare name, so the path holds no Windows user name; that the Windows PATH
# finds it is Unverified (docs/design.md).
is signing-program-wsl op-ssh-sign-wsl.exe \
  "$(config_at "$bare" "$bare/repos/github.com/$work_org/app" gpg.ssh.program)"
is ssh-command-darwin "" "$(config_at "$home" "$personal_repo" core.sshCommand)"
is ssh-command-wsl ssh.exe "$(config_at "$bare" "$bare/repos/github.com/$work_org/app" core.sshCommand)"

# Agents: git run through the launcher, with two entries the caller set,
# selects the agent key and its signer together, in a work repository too, and
# keeps both entries; without the launcher the 1Password checks above hold.
script() { # <out> <assignments> <script> [<last-line>]
  { printf '#!/usr/bin/env bash\nset -euo pipefail\n%s\n' "$2"; cat "$3"; printf '%s\n' "${4-}"; } >"$1"
  chmod +x "$1"
}
script "$work_dir/agent-git" "real=$(printf %q "$git_bin")" "$agent_git_env_sh" 'exec "$real" "$@"'
git_run=$work_dir/agent-git
agent_env=(GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=user.name GIT_CONFIG_VALUE_0=caller
  GIT_CONFIG_KEY_1=core.abbrev GIT_CONFIG_VALUE_1=9)
for repo in "$personal_repo" "$work_repo"; do
  is "agent-signing-key-${repo##*/}" "$home/.config/git/agent-signing/id_ecdsa_sk_rk_agent-signing" \
    "$(git_at "$home" "$repo" config --type=path --get user.signingkey 2>&1)"
  is "agent-signing-program-${repo##*/}" "$home/.local/bin/agent-ssh-sign" \
    "$(git_at "$home" "$repo" config --type=path --get gpg.ssh.program 2>&1)"
  is "agent-env-keeps-caller-entries-${repo##*/}" 'caller 9' \
    "$(git_at "$home" "$repo" config --get user.name 2>&1) $(git_at "$home" "$repo" config --get core.abbrev 2>&1)"
done
# Claude Code runs the same script in the user's shell, which is zsh here.
agent_env_zsh() {
  (cd "$personal_repo" && env -i HOME="$home" PATH=/usr/bin:/bin GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_COUNT=02 \
    GIT_CONFIG_KEY_0=probe.slot GIT_CONFIG_VALUE_0=0 GIT_CONFIG_KEY_1=probe.slot GIT_CONFIG_VALUE_1=1 \
    "$(command -v zsh)" -fc '. "$1"; "$2" config --get-all probe.slot; "$2" config --type=path --get user.signingkey' \
    zsh "$agent_git_env_sh" "$git_bin" 2>&1)
}
is agent-env-zsh $'0\n1\n'"$home/.config/git/agent-signing/id_ecdsa_sk_rk_agent-signing" "$(agent_env_zsh)"
# git reads the count in base 10, leading zeros too. With eleven probe.slot
# entries set, git through the launcher reads every entry real git reads at
# that count, then the include. A count the include cannot follow stops the
# CLI before it runs.
handle=$home/.config/git/agent-signing/id_ecdsa_sk_rk_agent-signing
slots=()
for i in {0..10}; do slots+=("GIT_CONFIG_KEY_$i=probe.slot" "GIT_CONFIG_VALUE_$i=$i"); done
for count in 02 08 010; do
  agent_env=("${slots[@]}" "GIT_CONFIG_COUNT=$count")
  want=$(git_run='' git_at "$home" "$personal_repo" config --get-all probe.slot 2>&1 | tr '\n' ' ')
  got=$(git_at "$home" "$personal_repo" config --get-all probe.slot 2>&1 | tr '\n' ' ')
  is "agent-env-count-$count" "$want$handle" \
    "$got$(git_at "$home" "$personal_repo" config --type=path --get user.signingkey 2>&1)"
done
for count in 2x 2147483647 99999999999; do
  agent_env=("GIT_CONFIG_COUNT=$count")
  if git_at "$home" "$personal_repo" --version >/dev/null 2>&1; then
    fail "agent-env-refuses-count-$count" "the launcher ran git with GIT_CONFIG_COUNT=$count"
  else
    ok "agent-env-refuses-count-$count"
  fi
done

# The signer, in a home whose 1Password signer is false so that no commit here
# reaches a real 1Password. An ed25519 key at the handle's path stands in for
# the Secure Enclave key, pinned by its fingerprint. A stub ssh-keygen logs
# every call with the provider and ssh-agent it got, then runs the real one.
# The caller hands in an ssh-agent and a provider, which only signing may use.
signing_home=$(new_home signing-host darwin)
signing_repo=$signing_home/repo
make_repo "$signing_repo"
printf '[gpg "ssh"]\n  program = false\n' >"$signing_home/.config/git/platform.gitconfig"
agent_key=$signing_home/.config/git/agent-signing/id_ecdsa_sk_rk_agent-signing
agent_signer=$signing_home/.local/bin/agent-ssh-sign
ssh_keygen=$(command -v ssh-keygen)
signer_log=$work_dir/signer.log
mkdir -p "${agent_key%/*}" "${agent_signer%/*}" "$work_dir/other"
"$ssh_keygen" -q -t ed25519 -N '' -C agent -f "$agent_key"
"$ssh_keygen" -q -t ed25519 -N '' -C other -f "$work_dir/other/key"
read -r _ pinned _ < <("$ssh_keygen" -l -f "$agent_key")
cat >"$work_dir/ssh-keygen-stub" <<STUB
#!/bin/sh
echo "\$1 \${2-} provider=\${SSH_SK_PROVIDER-} agent=\${SSH_AUTH_SOCK-}" >>'$signer_log'
exec '$ssh_keygen' "\$@"
STUB
chmod +x "$work_dir/ssh-keygen-stub"
script "$agent_signer" "fingerprint=$(printf %q "$pinned") ssh_keygen=$(printf %q "$work_dir/ssh-keygen-stub")" \
  "$agent_sign_sh"
agent_env=(SSH_AUTH_SOCK="$work_dir/agent.sock" SSH_SK_PROVIDER=/caller/provider.dylib)
agent_commit() { # <message>
  rm -f "$signer_log"
  git_at "$signing_home" "$signing_repo" -c user.name=agent -c user.email=agent@example.invalid \
    commit -q --allow-empty -m "$1" >/dev/null 2>"$work_dir/commit.err"
}
calls() { # <mode>
  if [[ -e $signer_log ]]; then grep -e "^-Y $1 " "$signer_log" | cut -d' ' -f3- | sort -u; fi
}
if agent_commit signed; then
  ok agent-commit-signed
else
  fail agent-commit-signed "a commit with the pinned key failed: $(tr '\n' ' ' <"$work_dir/commit.err")"
fi
is agent-signer-sign-env 'provider=/usr/lib/ssh-keychain.dylib agent=' "$(calls sign)"
printf 'agent@example.invalid %s\n' "$(cut -d' ' -f1,2 "$agent_key.pub")" >"$work_dir/allowed-signers"
rm -f "$signer_log"
if git_at "$signing_home" "$signing_repo" -c gpg.ssh.allowedSignersFile="$work_dir/allowed-signers" \
  -c gpg.ssh.revocationFile=/dev/null verify-commit HEAD >/dev/null 2>&1; then
  ok agent-commit-verifies
else
  fail agent-commit-verifies "verify-commit rejects the agent commit"
fi
is agent-signer-verify-env 'provider= agent=' "$({ calls find-principals; calls verify; } | sort -u)"
# A signer no allowed-signers entry names: git checks the signature alone.
printf 'other@example.invalid %s\n' "$(cut -d' ' -f1,2 "$work_dir/other/key.pub")" >"$work_dir/other-signers"
rm -f "$signer_log"
git_at "$signing_home" "$signing_repo" -c gpg.ssh.allowedSignersFile="$work_dir/other-signers" \
  verify-commit HEAD >/dev/null 2>&1
is agent-signer-check-env 'provider= agent=' "$(calls check-novalidate)"
cp "$work_dir/other/key" "$agent_key"
if agent_commit other-key; then
  fail agent-signer-refuses-other-key "a commit with an unpinned key at the handle path went through"
else
  is agent-signer-refuses-other-key '' "$(calls sign)"
fi
if grep -qF -- "$agent_key" "$work_dir/commit.err"; then
  fail agent-signer-refusal-names-no-path "the refusal names the key's path: $(tr '\n' ' ' <"$work_dir/commit.err")"
else
  ok agent-signer-refusal-names-no-path
fi
rm -f "$agent_key"
if agent_commit no-key; then
  fail agent-signer-refuses-missing-key "a commit with no key at the handle path went through"
else
  is agent-signer-refuses-missing-key '' "$(calls sign)"
fi
cp "$work_dir/other/key" "$agent_key"
read -r _ pinned_other _ < <("$ssh_keygen" -l -f "$agent_key")
script "$agent_signer" "fingerprint=$(printf %q "$pinned_other") ssh_keygen=$(printf %q "$work_dir/ssh-keygen-stub")" \
  "$agent_sign_sh"
# Forms git never uses, with the pinned key, must not reach ssh-keygen at all.
echo payload >"$work_dir/payload"
refused_form() { # <name> <arg>...
  local name=$1
  shift
  rm -f "$signer_log"
  if "$agent_signer" "$@" </dev/null >/dev/null 2>>"$work_dir/refusals.err" || [[ -s $signer_log ]]; then
    fail "agent-signer-refuses-$name" "ran: $(tr '\n' ' ' <"$signer_log" 2>/dev/null)"
  else
    ok "agent-signer-refuses-$name"
  fi
}
refused_form compact-mode -Ysign -n git -f "$agent_key" "$work_dir/payload"
refused_form literal-key -Y sign -n git -f "$agent_key" -U "$work_dir/payload"
refused_form other-namespace -Y sign -n file -f "$agent_key" "$work_dir/payload"
refused_form extra-option -Y sign -n git -f "$agent_key" -O hashalg=sha256 "$work_dir/payload"
refused_form other-mode -l -f "$agent_key"
refused_form verify-without-time -Y verify -n git -f "$work_dir/allowed-signers" -I agent@example.invalid -s x -q
# ssh-keygen signs stdin for a payload of "-" or none, and reads a key "-" from it.
refused_form stdin-payload -Y sign -n git -f "$agent_key" -q
refused_form dash-payload -Y sign -n git -f "$agent_key" -
refused_form stdin-key -Y sign -n git -f - "$work_dir/payload"
refused_form path-as-mode -Y "$work_dir/payload"
if grep -qF -e "$work_dir" "$work_dir/refusals.err"; then
  fail agent-signer-refusals-name-no-path "$(sort -u "$work_dir/refusals.err" | tr '\n' ' ')"
else
  ok agent-signer-refusals-name-no-path
fi
agent_env=()
git_run=

# Every repository fetches and pushes over HTTPS with a ghtkn token, through
# the helper the global config sets for GitHub, and no other host asks ghtkn.
# Personal hosts, with no work profile, get the same helper. A stub ghtkn
# first on PATH records what git sends it and answers with a fake password.
stub_dir=$work_dir/stub
helper_log=$work_dir/ghtkn-helper.log
mkdir -p "$stub_dir"
cat >"$stub_dir/ghtkn" <<STUB
#!/bin/sh
echo "args: \$*" >'$helper_log'
cat >>'$helper_log'
echo username=x-access-token
echo password=stub-ghtkn-password
STUB
chmod +x "$stub_dir/ghtkn"
# What git asks the helpers before a fetch or push, with no terminal to fall
# back on; the password line is what it would send. <system-config> stands in
# for a system gitconfig, such as Apple's, which sets a helper of its own.
password_for() { # <home> <dir> <host> <path> [<system-config>]
  local system_config=(GIT_CONFIG_NOSYSTEM=1)
  [[ -n ${5-} ]] && system_config=(GIT_CONFIG_SYSTEM="$5")
  rm -f "$helper_log"
  printf 'protocol=https\nhost=%s\npath=%s\n\n' "$3" "$4" |
    (cd "$2" && env -i HOME="$1" PATH="$stub_dir:/usr/bin:/bin" GIT_TERMINAL_PROMPT=0 "${system_config[@]}" \
      "$git_bin" credential fill 2>/dev/null) | sed -n 's/^password=//p'
}
helper_calls() {
  if [[ -e $helper_log ]]; then tr '\n' ' ' <"$helper_log" | sed 's/ $//'; fi
}

is work-credential-from-ghtkn stub-ghtkn-password "$(password_for "$home" "$work_repo" github.com "$work_org/app.git")"
# With useHttpPath, ghtkn gets the owner that ghtkn.yaml's git_owners maps to
# the write app; without it, the read app GHTKN_APP names.
is work-credential-sends-owner \
  "args: git-credential get protocol=https host=github.com path=$work_org/app.git" "$(helper_calls)"
printf '[credential]\n  helper = "!f() { echo username=decoy; echo password=decoy-password; }; f"\n' \
  >"$work_dir/system-helper.gitconfig"
is work-credential-drops-system-helper stub-ghtkn-password \
  "$(password_for "$home" "$work_repo" github.com "$work_org/app.git" "$work_dir/system-helper.gitconfig")"
is work-credential-other-host-skips-ghtkn "" \
  "$(password_for "$home" "$work_repo" gitlab.example.com "$work_org/app.git")$(helper_calls)"
is personal-credential-from-ghtkn stub-ghtkn-password \
  "$(password_for "$home" "$personal_repo" github.com paveg/dotfiles.git)"
is personal-credential-sends-owner \
  "args: git-credential get protocol=https host=github.com path=paveg/dotfiles.git" "$(helper_calls)"
is personal-credential-drops-system-helper stub-ghtkn-password \
  "$(password_for "$home" "$personal_repo" github.com paveg/dotfiles.git "$work_dir/system-helper.gitconfig")"
is personal-credential-other-host-skips-ghtkn "" \
  "$(password_for "$home" "$personal_repo" gitlab.example.com paveg/dotfiles.git)$(helper_calls)"
is no-profile-credential-from-ghtkn stub-ghtkn-password \
  "$(password_for "$bare" "$bare/repos/github.com/$work_org/app" github.com paveg/dotfiles.git)"

# The app gh uses is defined, and pushes to the work org get that same write
# app through git_owners.
work_ghtkn=$profile_src/ghtkn/ghtkn.yaml
gh_app=$(cat "$profile_src/ghtkn/gh-app" 2>/dev/null)
if [[ -n $gh_app ]] && grep -qxF "  - name: $gh_app" "$work_ghtkn"; then
  ok work-ghtkn-gh-app-defined
else
  fail work-ghtkn-gh-app-defined "gh-app names '$gh_app', which $work_ghtkn does not define"
fi
owner_app=$(awk -v org="$work_org" '
  /^  - name: / { name = $3; owners = 0; next }
  /^    git_owners:/ { owners = 1; next }
  owners && /^      - / { if ($2 == org) print name; next }
  { owners = 0 }' "$work_ghtkn" 2>&1)
is work-ghtkn-push-app "$gh_app" "$owner_app"

echo "summary: $checks checks, $failures failed (git $("$git_bin" --version), home $home_src)"
if ((failures > 0)); then exit 1; fi
