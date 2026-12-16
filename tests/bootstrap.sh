#!/usr/bin/env bash
# Run scripts/bootstrap.sh the way `curl ... | bash -s -- <host>` does, in
# throwaway homes under `env -i`, with a PATH that starts with a stub for every
# command it calls. A human step's stub makes its check pass, uname's stub picks
# the OS, and DOTFILES_TEST_ROOT, a directory of the case's, stands for / in the
# Nix profile and systemd paths the script probes, so every host runs on any
# runner and the runner's own Nix never runs. Each run but one is detached from
# the terminal, so a human step stops instead of asking. A trace sourced through
# BASH_ENV logs each Step* function the script enters, in order with the stubs'
# calls.
# Checks:
# - a complete run enters spec/bootstrap.tla's step actions in the model's
#   order and no other Step* function, runs the expected commands, mise install
#   last of them, with the switched profile on PATH behind the stubs, and
#   records the host, below XDG_CONFIG_HOME when that is set;
# - neither it nor a second run changes an existing checkout or the
#   hand-placed work profile, and the second changes nothing below $HOME, link
#   targets included; $HOME gains only the recorded host, the checkout, and
#   what the stub nix writes; a checkout without lefthook.yml gets no hooks;
# - a missing, unknown, wrong-OS or unrecorded host, or a dangling host link,
#   exits 2 having run only the host check and changed nothing, with no Nix
#   installed;
# - without nix a Mac runs Determinate's installer and goes on with the nix it
#   installed, and wsl without systemd waits; upstream Nix stops each Mac, and
#   wsl only with nix-command off;
# - a command that fails with 75 or 2 fails the run with 1; an empty host file
#   records no host, and a run killed while recording the host leaves none;
# - with one human step undone the run exits 75 at that step, having run the
#   steps before it and no more, recorded the host so that a rerun naming the
#   other Mac is refused, and added only allowed entries, and it finishes once
#   the step is done; on a terminal a human step asks again until its check
#   passes;
# - personal hosts never call ksm or create ~/.config/dots-work/;
# - with DOTFILES_REF set, the clone, and a checkout already there, fetch that
#   ref by name and check it out detached, in the checkout, before the switch;
# - wsl installs zsh with apt when it is missing, adds it to /etc/shells when
#   that lacks it, with add-shell where the machine has it, without running
#   into a last line that has no newline, and makes it the account's shell
#   when another is, each through sudo, and a rerun does none of them; a Mac
#   does none of them;
# - wsl installs docker.io and docker-compose-v2 with apt when docker is
#   missing and adds the account to the docker group when it is not in it,
#   each through sudo, and a rerun does neither; a Mac does neither.
# Usage: tests/bootstrap.sh [script [spec]]   (mutant copies may be given)
# SC2016: the stub lines and the perl launcher are source for another shell or
#         for perl, expanded when they run. SC2088: the ~ in the expected calls
#         is the log's notation for HOME.
# shellcheck disable=SC2016,SC2088
set -euo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
script=${1:-$repo_dir/scripts/bootstrap.sh}
spec=${2:-$repo_dir/spec/bootstrap.tla}
bare_path=/usr/bin:/bin:/usr/sbin:/sbin
base_path=/nix/var/nix/profiles/default/bin:$bare_path
work_dir=$(cd "$(mktemp -d)" && pwd -P)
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

# A stub that appends "<cwd, with HOME as ~> <name> <args>" to the case's log,
# then runs the body on stdin. The case directory is written into it, so it
# needs nothing from the environment `env -i` clears and logs from anywhere.
stub() { # <name> <body
  {
    echo '#!/bin/sh'
    echo "case_dir='$case_dir'"
    echo "echo \"~\${PWD#\"\$HOME\"} $1 \$*\" >>\"\$case_dir/log\""
    cat
  } >"$stubs/$1"
  chmod +x "$stubs/$1"
}

# Sourced through BASH_ENV before the script: appends "step <name>" to the log
# on entry to any function named Step*, so a step run outside the step list
# shows too. The depth of FUNCNAME tells an entry from the function's later
# commands.
trace() { # >file
  echo 'set -T'
  echo "trap 'if [[ -z \${FUNCNAME[0]-} ]]; then trace_depth=0; else
  if ((\${#FUNCNAME[@]} > trace_depth)) && [[ \${FUNCNAME[0]} == Step* ]]; then echo \"step \${FUNCNAME[0]}\" >>\"$log\"; fi
  trace_depth=\${#FUNCNAME[@]}; fi' DEBUG"
}

# A fresh case: a throwaway HOME, a stub for every command the script calls,
# and no human step done. A human step's command is stubbed even then, failing
# as it does before the person acts: the script puts the switched profile on
# PATH, and on a bootstrapped Mac that holds the real ghtkn. The stub nix
# writes below HOME what the real one does: `nix shell` the cache in
# ~/.cache/nix (measured by a review agent), and the home-manager switch the
# ~/.nix-profile link to ~/.local/state/nix/profiles/profile (the layout nix
# 2.33.0 creates, measured). That profile holds decoys, so a stub left behind
# ~/.nix-profile/bin on PATH is seen.
new_case() { # <name> <host>
  local os=Darwin name
  [[ $2 != wsl ]] || os=Linux
  case_dir=$work_dir/$1
  home=$case_dir/home stubs=$case_dir/stubs log=$case_dir/log
  bash_env=$case_dir/trace.bash file_limit='' path=$stubs:$base_path run_env='' ref=''
  mkdir -p "$home" "$stubs" "$case_dir/decoys/bin" "$case_dir/root/usr/bin" "$case_dir/root/etc"
  trace >"$bash_env"
  printf '#!/bin/sh\necho %s\n' "$os" >"$stubs/uname"
  chmod +x "$stubs/uname"
  stub nix <<'SH'
if [ -e "$case_dir/nix-command-off" ]; then
  echo "error: experimental Nix feature 'nix-command' is disabled" >&2
  exit 1
fi
case $1 in
shell)
  mkdir -p "$HOME/.cache/nix"
  while [ "$1" != -c ]; do shift; done
  shift
  exec "$@"
  ;;
eval) if [ "$2" = --expr ]; then echo 1; else echo ryota; fi ;;
run)
  if [ "$4" = home-manager ]; then
    mkdir -p "$HOME/.local/state/nix/profiles"
    ln -sfn "$case_dir/decoys" "$HOME/.local/state/nix/profiles/profile"
    ln -sfn "$HOME/.local/state/nix/profiles/profile" "$HOME/.nix-profile"
  fi
  ;;
esac
SH
  stub sudo <<<'exec "$@"'
  stub git </dev/null
  # A machine whose zsh is in place, as a second run finds it: apt's zsh,
  # listed in /etc/shells, and the account's shell, which getent reads and
  # chsh writes in the case's login-shell file. The stub apt-get installs it
  # as the zsh package does, adding both its paths to /etc/shells.
  printf '#!/bin/sh\n' >"$case_dir/root/usr/bin/zsh"
  chmod +x "$case_dir/root/usr/bin/zsh"
  printf '%s\n' /bin/sh /bin/bash /usr/bin/zsh >"$case_dir/root/etc/shells"
  echo /usr/bin/zsh >"$case_dir/login-shell"
  # Docker in place as well: its CLI, and the account in the docker group,
  # which getent reads and usermod writes in the case's docker-group file.
  printf '#!/bin/sh\n' >"$case_dir/root/usr/bin/docker"
  chmod +x "$case_dir/root/usr/bin/docker"
  echo "docker:x:999:root,$(id -un)" >"$case_dir/docker-group"
  stub getent <<'SH'
if [ "$1" = group ]; then cat "$case_dir/docker-group"; exit; fi
echo "$2:x:1000:1000::$HOME:$(cat "$case_dir/login-shell")"
SH
  # BSD sed has no -i without a suffix, so the line is rewritten by hand.
  stub usermod <<<'[ "$1" != -aG ] || echo "$(cat "$case_dir/docker-group"),$3" >"$case_dir/docker-group"'
  stub chsh <<<'[ "$1" != -s ] || echo "$2" >"$case_dir/login-shell"'
  # debianutils' add-shell, which only a case that puts it in its root has.
  stub add-shell <<<'grep -qxF "$1" "$case_dir/root/etc/shells" || echo "$1" >>"$case_dir/root/etc/shells"'
  stub apt-get <<'SH'
if [ "$1 $3" = 'install zsh' ]; then
  printf '#!/bin/sh\n' >"$case_dir/root/usr/bin/zsh"
  chmod +x "$case_dir/root/usr/bin/zsh"
  for shell in /bin/zsh /usr/bin/zsh; do
    grep -qxF "$shell" "$case_dir/root/etc/shells" 2>/dev/null || echo "$shell" >>"$case_dir/root/etc/shells"
  done
fi
if [ "$1 $3" = 'install docker.io' ]; then
  printf '#!/bin/sh\n' >"$case_dir/root/usr/bin/docker"
  chmod +x "$case_dir/root/usr/bin/docker"
fi
SH
  stub ghq <<'SH'
checkout=${GHQ_ROOT:?}/github.com/paveg/dotfiles
if [ -d "$checkout" ]; then echo exists; exit 0; fi
mkdir -p "$checkout" && : >"$checkout/lefthook.yml"
SH
  stub curl <<<'exit 1'
  stub op <<<'exit 1'
  # ADR 0004: 111 is ghtkn's exit for a locked or unauthenticated agent.
  stub ghtkn <<<'exit 111'
  stub ssh-add.exe <<<'echo "The agent has no identities." >&2; exit 1'
  for name in determinate-nixd ksm; do stub "$name" </dev/null; done
  stub mise <<<'echo "$PATH" >"$case_dir/mise-path"'
  # lefthook install writes an example lefthook.yml where there is none, as
  # 2.2.2 does (docs/design.md, Bootstrap step 10).
  stub lefthook <<<'[ "$1" != install ] || [ -f lefthook.yml ] || echo "# example" >lefthook.yml'
  for name in mise ghtkn lefthook; do
    printf '#!/bin/sh\necho "decoy %s $*" >>"%s"\nexit 1\n' "$name" "$log" >"$case_dir/decoys/bin/$name"
    chmod +x "$case_dir/decoys/bin/$name"
  done
}

# No nix, as on a fresh machine: the case's PATH loses the default Nix
# profile, the stub nix moves out, and curl serves an installer that logs its
# arguments, puts the stub at the default profile below the case's root, and
# writes the profile script that adds it to PATH, where Determinate's
# installer puts its own. Should a copy of the script load the machine's own
# Nix profile instead, its once-per-shell guard makes it add nothing.
without_nix() {
  local profile=$case_dir/root/nix/var/nix/profiles/default
  path=$stubs:$bare_path run_env=__ETC_PROFILE_NIX_SOURCED=1
  mv "$stubs/nix" "$case_dir/nix"
  {
    echo "echo \"~\${PWD#\"\$HOME\"} installer \$*\" >>'$log'"
    echo "mkdir -p '$profile/bin' '$profile/etc/profile.d'"
    echo "mv '$case_dir/nix' '$profile/bin/nix'"
    echo "echo 'PATH=$profile/bin:\$PATH' >'$profile/etc/profile.d/nix-daemon.sh'"
  } >"$case_dir/installer"
  stub curl <<<"cat '$case_dir/installer'"
}

# The human steps each host waits for, by the step that checks them.
human_steps() { # <host>
  case $1 in
  work-mac) echo StepSignIn StepWorkProfile StepGhtknAuth ;;
  *) echo StepSignIn StepGhtknAuth ;;
  esac
}

# Do the person's part of <step> for <host>, as the stubs CI uses: a socket at
# the 1Password agent path on a Mac (bound from inside its directory, whose path
# is longer than a socket address may be), an ssh-add.exe that lists a key on
# wsl, the example work profile, and a ghtkn that succeeds.
do_human_step() { # <host> <step>
  local socket_dir="$home/Library/Group Containers/2BUA8C4S2C.com.1password/t"
  case $2 in
  StepSignIn)
    if [[ $1 == wsl ]]; then
      stub ssh-add.exe <<<"echo '256 SHA256:stub stub-key (ED25519)'"
    else
      mkdir -p "$socket_dir"
      (cd "$socket_dir" && /usr/bin/perl -MIO::Socket::UNIX -e \
        'IO::Socket::UNIX->new(Local => "agent.sock", Listen => 1) or die "socket: $!\n"')
    fi
    ;;
  StepWorkProfile)
    mkdir -p "$home/.config"
    cp -R "$repo_dir/profiles/work.example" "$home/.config/dots-work"
    ;;
  StepGhtknAuth) stub ghtkn </dev/null ;;
  esac
}

do_human_steps() { # <host> [<step to leave undone>]
  local step
  for step in $(human_steps "$1"); do
    [[ $step == "${2-}" ]] || do_human_step "$1" "$step"
  done
}

# Run the script from HOME, piped in as from curl, under env -i, in a new
# session with no controlling terminal, with the case's PATH, BASH_ENV and
# extra variables and, when set, its limit on the size of a file written. Sets
# status and out, and empties the log first.
run() { # <arg>...
  local launcher='if (my $pid = fork) { waitpid $pid, 0; exit($? & 127 ? 128 + ($? & 127) : $? >> 8) }
    POSIX::setsid(); exec @ARGV or die "exec: $!\n"'
  : >"$log"
  status=0
  # shellcheck disable=SC2086 # run_env holds one assignment per word
  out=$(cd "$home" && { [[ -z $file_limit ]] || ulimit -f "$file_limit"; } && cat "$script" |
    env -i HOME="$home" PATH="$path" DOTFILES_TEST_STUB_DIR="$stubs" DOTFILES_TEST_ROOT="$case_dir/root" BASH_ENV="$bash_env" \
      $run_env /usr/bin/perl -MPOSIX -e "$launcher" /bin/bash -s -- "$@" 2>&1) || status=$?
}

steps_run() { sed -n 's/^step //p' "$log"; }
last_step() { steps_run | tail -n 1; }
log_lines() { tr '\n' ';' <"$log"; }
recorded() { cat "$home/.config/dotfiles/host" 2>/dev/null || echo none; }
work_profile_state() { if [[ -e $home/.config/dots-work ]]; then echo present; else echo absent; fi; }

# A log up to the end of <step>'s part.
log_through() { # <step> <log
  awk -v step="step $1" 'seen && /^step / { exit } $0 == step { seen = 1 } { print }'
}

# Each path below HOME, or below <dir> in it, with its type and mode, a link's
# target and a regular file's checksum.
snapshot() { # [<dir>]
  (cd "$home" && find "./${1-}" | LC_ALL=C sort | while IFS= read -r entry; do
    sum=
    if [[ -L $entry ]]; then
      sum="-> $(readlink "$entry")"
    elif [[ -f $entry ]]; then
      sum=$(cksum <"$entry")
    fi
    # shellcheck disable=SC2012 # the mode string, which BSD and GNU stat print differently
    echo "$(ls -ld "$entry" | cut -c1-10) $entry $sum"
  done)
}

paths() { (cd "$home" && find . | LC_ALL=C sort); }

kept_state() { # the snapshot of each directory in $kept
  local dir
  for dir in $kept; do snapshot "$dir"; done
}

# A checkout made before the run, with a local file and each <file>; the stub
# ghq then finds it and clones nothing.
seed_checkout() { # <file>...
  local checkout=$home/repos/github.com/paveg/dotfiles file
  mkdir -p "$checkout"
  echo 'edits of my own' >"$checkout/notes.local"
  for file; do echo "# $file" >"$checkout/$file"; done
}

# What a run may add below HOME: the recorded host, the checkout, and what the
# stub nix writes there.
allowed='\./\.config
\./\.config/dotfiles
\./\.config/dotfiles/host
\./\.cache
\./\.cache/nix(/.*)?
\./\.local
\./\.local/state
\./\.local/state/nix
\./\.local/state/nix/profiles(/[^/]+)?
\./\.nix-profile
\./repos
\./repos/github\.com
\./repos/github\.com/paveg
\./repos/github\.com/paveg/dotfiles(/.*)?'

# The first entry of the PATH mise ran with, and its first that is not the
# stubs: this reads the PATH the script hands its commands, not what the
# profile directory holds, which takes a real switch.
path_heads() {
  tr ':' '\n' <"$case_dir/mise-path" | awk -v stubs="$stubs" 'NR == 1 { first = $0 } $0 != stubs && other == "" { other = $0 }
    END { print first, other }'
}

# The paths below HOME that are new since <before> and not allowed.
gained() { # <before>
  LC_ALL=C comm -13 <(echo "$1") <(paths) | grep -vxE -f <(echo "$allowed") | tr '\n' ' ' || true
}

# The step actions of Next's Steps disjunction, ordered by the pc each one
# requires.
model_steps() {
  local names name pc
  names=$(sed -n '/^Steps ==/,/^$/p' "$spec" | grep -oE 'Step[A-Z][A-Za-z]*') || names=
  for name in $names; do
    pc=$(sed -n "/^$name ==/,/^\$/p" "$spec" | grep -oE 'pc = [0-9]+' | head -n 1) || pc=
    echo "${pc#pc = } $name"
  done | sort -n | cut -d' ' -f2
}

# The log of a complete run: each step as it is entered, then the commands it
# runs, with the case's DOTFILES_REF fetched when it has one. On wsl the first
# switch is followed by <login shell>, the commands that set zsh up, and
# <docker>, the commands that set Docker up, by default only the probes of a
# machine where each is in place.
expected_log() { # <host> [<login shell> [<docker>]]
  local co='~/repos/github.com/paveg/dotfiles' switch login=
  if [[ $1 == wsl ]]; then
    switch="$co nix eval --raw --file hosts/wsl.nix user
$co nix run --inputs-from . home-manager -- switch --flake .#ryota@wsl"
    login="${2:-$co getent passwd $user}
${3:-$co getent group docker}"
  else
    switch="$co sudo nix run --inputs-from . nix-darwin -- switch --flake .#$1
$co nix run --inputs-from . nix-darwin -- switch --flake .#$1"
  fi
  echo 'step StepCheckHost'
  echo 'step StepInstallNix'
  echo '~ nix eval --expr 1'
  echo 'step StepRecordHost'
  echo 'step StepClone'
  echo '~ nix shell nixpkgs#git nixpkgs#ghq -c ghq get https://github.com/paveg/dotfiles'
  echo '~ ghq get https://github.com/paveg/dotfiles'
  if [[ -n $ref ]]; then
    echo "$co nix shell nixpkgs#git -c git fetch origin $ref"
    echo "$co git fetch origin $ref"
    echo "$co nix shell nixpkgs#git -c git checkout --detach FETCH_HEAD"
    echo "$co git checkout --detach FETCH_HEAD"
  fi
  echo 'step StepFirstSwitch'
  echo "$switch"
  [[ -z $login ]] || echo "$login"
  echo 'step StepSignIn'
  [[ $1 != wsl ]] || echo "$co ssh-add.exe -l"
  echo 'step StepWorkProfile'
  echo 'step StepSecondSwitch'
  echo "$switch"
  echo "$co mise install"
  echo 'step StepGhtknAuth'
  echo "$co ghtkn exec -- true"
  echo 'step StepInstallHooks'
  echo "$co lefthook install"
}

# Exit 2 with only the host check run and nothing below HOME changed.
expect_refused() { # <name> <arg>...
  local name=$1 before changed=unchanged
  shift
  before=$(snapshot)
  run "$@"
  [[ $(snapshot) == "$before" ]] || changed=changed
  is "$name" 'exit 2, log: step StepCheckHost;, home unchanged' "exit $status, log: $(log_lines), home $changed"
}

# Exit 75 at the Nix step, with nothing below HOME changed.
expect_waits_for_nix() { # <name> <host> <log>
  local before changed=unchanged
  before=$(snapshot)
  run "$2"
  [[ $(snapshot) == "$before" ]] || changed=changed
  is "$1" "exit 75 at StepInstallNix, log: $3, home unchanged" "exit $status at $(last_step), log: $(log_lines), home $changed"
}

model=$(model_steps)
user=$(id -un)

if nix=$(env -i PATH="$bare_path" /bin/sh -c 'command -v nix'); then
  echo "ERROR: $nix is on $bare_path, so the cases without nix would run it" >&2
  exit 2
fi

# A fresh case for each, so that what one run wrote cannot refuse the next.
# None has nix, so a Nix install before the host check would show in its log.
new_case no-host personal-mac
without_nix
expect_refused no-host-refused
new_case unknown-host personal-mac
without_nix
expect_refused unknown-host-refused laptop
new_case wrong-os personal-mac
without_nix
expect_refused wrong-os-refused wsl
new_case wrong-os-on-linux wsl
without_nix
expect_refused wrong-os-refused-on-linux personal-mac
new_case unrecorded-host personal-mac
without_nix
mkdir -p "$home/.config/dotfiles"
echo personal-mac >"$home/.config/dotfiles/host"
expect_refused unrecorded-host-refused work-mac
new_case dangling-host-link personal-mac
without_nix
mkdir -p "$home/.config/dotfiles"
ln -s "$home/nowhere" "$home/.config/dotfiles/host"
expect_refused dangling-host-link-refused personal-mac

# With XDG_CONFIG_HOME set, the host is recorded below it, and read from there.
new_case xdg-config-home personal-mac
do_human_steps personal-mac
run_env="XDG_CONFIG_HOME=$home/xdg"
run personal-mac
is xdg-config-home-holds-the-host '0 personal-mac none' \
  "$status $(cat "$home/xdg/dotfiles/host" 2>/dev/null || echo none) $(recorded)"
expect_refused xdg-config-home-refuses-work-mac work-mac

# Without nix, a Mac installs Determinate Nix and goes on with the nix the
# installer put on PATH; wsl without systemd waits for a person first.
new_case personal-mac-without-nix personal-mac
do_human_steps personal-mac
without_nix
run personal-mac
is personal-mac-installs-determinate-nix "0 $(expected_log personal-mac | awk '$0 == "~ nix eval --expr 1" { next } { print }
  $0 == "step StepInstallNix" { print "~ curl -fsSL https://install.determinate.systems/nix"; print "~ installer install --no-confirm" }')" \
  "$status $(cat "$log")"
new_case wsl-without-nix-or-systemd wsl
do_human_steps wsl
without_nix
expect_waits_for_nix wsl-without-systemd-waits wsl 'step StepCheckHost;step StepInstallNix;'

# A command that fails with 75 or 2 must not read as a person's step or a
# refused host. The failed switch also comes after the host is recorded.
new_case failed-switch personal-mac
do_human_steps personal-mac
stub sudo <<<'exit 75'
run personal-mac
is a-switch-exiting-75-fails-the-run-with-1 '1 StepFirstSwitch personal-mac' "$status $(last_step) $(recorded)"
expect_refused failed-switch-then-refuses-work-mac work-mac
new_case failed-mise wsl
do_human_steps wsl
stub mise <<<'exit 2'
run wsl
is mise-exiting-2-fails-the-run-with-1 '1 StepSecondSwitch' "$status $(last_step)"

# An empty host file records no host. A run stopped at its first write to a
# regular file, the host file's, leaves no host file at all. A file size limit
# of 0 sends SIGXFSZ, or fails the write where that signal is ignored. The
# trace is off, and the stub nix the Nix check runs logs nothing, as both
# would write first.
new_case empty-host-file personal-mac
do_human_steps personal-mac
mkdir -p "$home/.config/dotfiles"
: >"$home/.config/dotfiles/host"
run personal-mac
is an-empty-host-file-counts-as-none '0 personal-mac' "$status $(recorded)"
new_case killed-recording-the-host personal-mac
do_human_steps personal-mac
mv "$stubs/nix" "$case_dir/nix"
printf '#!/bin/sh\n' >"$stubs/nix"
chmod +x "$stubs/nix"
bash_env='' file_limit=0
run personal-mac
is a-run-killed-recording-the-host-leaves-none 'stopped none' "$( ((status == 0)) || echo stopped) $(recorded)"
mv "$case_dir/nix" "$stubs/nix"
bash_env=$case_dir/trace.bash file_limit=''
run personal-mac
is a-run-killed-recording-the-host-then-finishes '0 personal-mac' "$status $(recorded)"

# A checkout without lefthook.yml: no hooks are installed, and nothing is
# added to it.
new_case no-lefthook-config personal-mac
do_human_steps personal-mac
seed_checkout
kept=repos/github.com/paveg/dotfiles
kept_before=$(kept_state)
run personal-mac
is a-checkout-without-lefthook-config-gets-no-hooks "0 $(expected_log personal-mac | grep -vx '.* lefthook install')" \
  "$status $(cat "$log")"
is a-checkout-without-lefthook-config-is-kept "$kept_before" "$(kept_state)"

# Upstream Nix: each Mac waits for Determinate Nix; wsl goes on with it, unless
# it has nix-command off.
for host in personal-mac work-mac; do
  new_case "$host-with-upstream-nix" "$host"
  do_human_steps "$host"
  rm "$stubs/determinate-nixd"
  expect_waits_for_nix "$host-stops-on-upstream-nix" "$host" 'step StepCheckHost;step StepInstallNix;'
done
new_case wsl-with-upstream-nix wsl
do_human_steps wsl
rm "$stubs/determinate-nixd"
run wsl
is wsl-goes-on-with-upstream-nix "0 $(expected_log wsl)" "$status $(cat "$log")"

# wsl with nix-command off, as upstream Nix has it by default, waits for a
# person instead of failing at the clone.
new_case wsl-with-nix-command-off wsl
do_human_steps wsl
rm "$stubs/determinate-nixd"
: >"$case_dir/nix-command-off"
expect_waits_for_nix wsl-with-nix-command-off-waits wsl 'step StepCheckHost;step StepInstallNix;~ nix eval --expr 1;'

# DOTFILES_REF is fetched and checked out after the clone, and again on a
# rerun, which finds the checkout there.
new_case wsl-at-a-ref wsl
do_human_steps wsl
ref=refs/pull/7/head run_env=DOTFILES_REF=refs/pull/7/head
run wsl
is a-ref-is-fetched-and-checked-out "0 $(expected_log wsl)" "$status $(cat "$log")"
run wsl
is a-ref-moves-an-existing-checkout "0 $(expected_log wsl)" "$status $(cat "$log")"

# wsl's login shell. <want> is what the first run sets zsh up with; then zsh is
# installed, listed once in /etc/shells and the account's shell, and a rerun
# runs only the probe.
login_state() {
  local zsh=no-zsh
  [[ ! -x $case_dir/root/usr/bin/zsh ]] || zsh=zsh
  echo "$zsh $(cat "$case_dir/login-shell") $(grep -cxF /usr/bin/zsh "$case_dir/root/etc/shells")"
}
expect_login_shell() { # <name> <want>
  run wsl
  is "$1" "0 $(expected_log wsl "$2") zsh /usr/bin/zsh 1" "$status $(cat "$log") $(login_state)"
  run wsl
  is "$1-then-not-on-a-rerun" "0 $(expected_log wsl) zsh /usr/bin/zsh 1" "$status $(cat "$log") $(login_state)"
}
co='~/repos/github.com/paveg/dotfiles'
probe="$co getent passwd $user"
chsh="$co sudo chsh -s /usr/bin/zsh $user
$co chsh -s /usr/bin/zsh $user"
new_case wsl-without-zsh wsl
do_human_steps wsl
rm "$case_dir/root/usr/bin/zsh"
printf '%s\n' /bin/sh /bin/bash >"$case_dir/root/etc/shells"
echo /bin/bash >"$case_dir/login-shell"
expect_login_shell wsl-installs-zsh-with-apt "$co sudo apt-get update
$co apt-get update
$co sudo env DEBIAN_FRONTEND=noninteractive apt-get install --yes zsh
$co apt-get install --yes zsh
$probe
$chsh"
new_case wsl-with-zsh-off-etc-shells wsl
do_human_steps wsl
printf '%s\n' /bin/sh /bin/bash >"$case_dir/root/etc/shells"
echo /bin/bash >"$case_dir/login-shell"
expect_login_shell wsl-adds-zsh-to-etc-shells "$co sudo tee -a $case_dir/root/etc/shells
$probe
$chsh"
new_case wsl-with-add-shell wsl
do_human_steps wsl
mkdir -p "$case_dir/root/usr/sbin"
printf '#!/bin/sh\n' >"$case_dir/root/usr/sbin/add-shell"
chmod +x "$case_dir/root/usr/sbin/add-shell"
printf '%s\n' /bin/sh /bin/bash >"$case_dir/root/etc/shells"
echo /bin/bash >"$case_dir/login-shell"
expect_login_shell wsl-adds-zsh-with-add-shell "$co sudo add-shell /usr/bin/zsh
$co add-shell /usr/bin/zsh
$probe
$chsh"
# The last line keeps its name, and zsh gets a line of its own.
new_case wsl-with-etc-shells-without-a-last-newline wsl
do_human_steps wsl
printf '/bin/sh\n/bin/bash' >"$case_dir/root/etc/shells"
echo /bin/bash >"$case_dir/login-shell"
expect_login_shell wsl-adds-zsh-after-a-last-line-without-newline "$co sudo tee -a $case_dir/root/etc/shells
$co sudo tee -a $case_dir/root/etc/shells
$probe
$chsh"
is wsl-keeps-a-last-line-without-newline 1 "$(grep -cxF /bin/bash "$case_dir/root/etc/shells")"
new_case wsl-with-another-login-shell wsl
do_human_steps wsl
echo /bin/bash >"$case_dir/login-shell"
expect_login_shell wsl-makes-zsh-the-login-shell "$probe
$chsh"

# wsl's Docker. <want> is what the first run sets Docker up with; then docker
# is installed and the account is in the docker group, and a rerun runs only
# the probe.
docker_state() {
  local docker=no-docker
  [[ ! -x $case_dir/root/usr/bin/docker ]] || docker=docker
  echo "$docker $(cut -d: -f4 "$case_dir/docker-group" | tr , '\n' | grep -cxF "$user")"
}
expect_docker() { # <name> <want>
  run wsl
  is "$1" "0 $(expected_log wsl "$probe" "$2") docker 1" "$status $(cat "$log") $(docker_state)"
  run wsl
  is "$1-then-not-on-a-rerun" "0 $(expected_log wsl) docker 1" "$status $(cat "$log") $(docker_state)"
}
group_probe="$co getent group docker"
usermod="$co sudo usermod -aG docker $user
$co usermod -aG docker $user"
new_case wsl-without-docker wsl
do_human_steps wsl
rm "$case_dir/root/usr/bin/docker"
echo 'docker:x:999:' >"$case_dir/docker-group"
expect_docker wsl-installs-docker-with-apt "$co sudo apt-get update
$co apt-get update
$co sudo env DEBIAN_FRONTEND=noninteractive apt-get install --yes docker.io docker-compose-v2
$co apt-get install --yes docker.io docker-compose-v2
$group_probe
$usermod"
# A name that only contains the account's is not membership.
new_case wsl-outside-the-docker-group wsl
do_human_steps wsl
echo "docker:x:999:root,$user-old" >"$case_dir/docker-group"
expect_docker wsl-adds-the-account-to-the-docker-group "$group_probe
$usermod"

for host in personal-mac work-mac wsl; do
  # A checkout that is already there, with a local file, and on work-mac the
  # hand-placed profile: a run must leave both as they were.
  new_case "$host" "$host"
  do_human_steps "$host"
  seed_checkout lefthook.yml
  kept=repos/github.com/paveg/dotfiles
  [[ $host != work-mac ]] || kept="$kept .config/dots-work"
  kept_before=$(kept_state)
  before=$(paths)
  run "$host"
  is "$host-finishes" 0 "$status"
  [[ $status == 0 ]] || tail -n 5 <<<"$out" | sed 's/^/  /'
  is "$host-takes-the-model-steps" "$model" "$(steps_run)"
  is "$host-runs-the-expected-commands" "$(expected_log "$host")" "$(cat "$log")"
  is "$host-installs-runtimes-after-the-last-switch" 'switch switch mise install ' \
    "$(awk '$2 == "nix" && $3 == "run" { print "switch" } $2 == "mise" { print "mise", $3 }' "$log" | tr '\n' ' ')"
  is "$host-records-the-host" "$host" "$(recorded)"
  profile_bin=/etc/profiles/per-user/$(id -un)/bin
  [[ $host != wsl ]] || profile_bin=$home/.nix-profile/bin
  is "$host-puts-the-profile-on-path-behind-the-stubs" "$stubs $profile_bin" "$(path_heads)"
  is "$host-home-gains-only-allowlisted-entries" '' "$(gained "$before")"
  is "$host-keeps-what-was-there" "$kept_before" "$(kept_state)"
  if [[ $host != work-mac ]]; then
    is "$host-never-calls-ksm" '' "$(awk '$2 == "ksm"' "$log")"
    is "$host-has-no-work-profile" absent "$(work_profile_state)"
  fi

  after=$(snapshot)
  run "$host"
  is "$host-rerun-finishes" 0 "$status"
  is "$host-rerun-changes-nothing" "$after" "$(snapshot)"
  is "$host-rerun-keeps-what-was-there" "$kept_before" "$(kept_state)"

  # A run that waits has done every step before the human one and no more, and
  # its recorded host refuses a rerun that names the other Mac.
  for step in $(human_steps "$host"); do
    new_case "$host-without-$step" "$host"
    do_human_steps "$host" "$step"
    before=$(paths)
    run "$host"
    is "$host-waits-at-$step" "75 $step" "$status $(last_step)"
    is "$host-waits-at-$step-after-the-steps-before-it" "$(expected_log "$host" | log_through "$step")" "$(cat "$log")"
    is "$host-waits-at-$step-with-the-host-recorded" "$host" "$(recorded)"
    is "$host-waits-at-$step-gaining-only-allowlisted-entries" '' "$(gained "$before")"
    if [[ $host != work-mac ]]; then
      is "$host-waits-at-$step-without-a-work-profile" absent "$(work_profile_state)"
    fi
    case $host in
    personal-mac) expect_refused "$host-waits-at-$step-then-refuses-work-mac" work-mac ;;
    work-mac) expect_refused "$host-waits-at-$step-then-refuses-personal-mac" personal-mac ;;
    esac
    do_human_step "$host" "$step"
    run "$host"
    is "$host-resumes-after-$step" "0 $(expected_log "$host")" "$status $(cat "$log")"
  done
done

# On a terminal, a human step asks until its check passes: Enter with the step
# undone asks again, and Enter once it is done goes on. The driver gives the
# run a new terminal, answers each "press Enter" prompt, on every second
# answer first moving the stub that does the next step into place, and kills
# the run after 60 seconds.
new_case wsl-on-a-terminal wsl
stubs=$case_dir/done
mkdir -p "$stubs"
stub ssh-add.exe <<<"echo '256 SHA256:stub stub-key (ED25519)'"
stub ghtkn </dev/null
stubs=$case_dir/stubs
cat >"$case_dir/terminal.py" <<'PY'
import os, pty, select, sys, time
home, script, done, stubs, names = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5].split()
command = sys.argv[sys.argv.index("--") + 1:]
pid, fd = pty.fork()
if pid == 0:
    os.chdir(home)
    os.dup2(os.open(script, os.O_RDONLY), 0)
    os.execv(command[0], command)
deadline, seen, prompts = time.monotonic() + 60, b"", 0
while True:
    if not select.select([fd], [], [], max(0, deadline - time.monotonic()))[0]:
        os.kill(pid, 9)
        print("timed out,", end=" ")
        break
    try:
        chunk = os.read(fd, 1024)
    except OSError:  # EIO on Linux once the run has closed the terminal
        chunk = b""
    if not chunk:
        break
    seen += chunk
    while b"press Enter" in seen:
        seen = seen.split(b"press Enter", 1)[1]
        if prompts % 2 and prompts // 2 < len(names):
            name = names[prompts // 2]
            os.rename(os.path.join(done, name), os.path.join(stubs, name))
        prompts += 1
        os.write(fd, b"\n")
print(f"exit {os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])}, {prompts} prompts")
PY
: >"$log"
terminal=$(python3 "$case_dir/terminal.py" "$home" "$script" "$case_dir/done" "$stubs" 'ssh-add.exe ghtkn' -- \
  /usr/bin/env -i HOME="$home" PATH="$path" DOTFILES_TEST_STUB_DIR="$stubs" DOTFILES_TEST_ROOT="$case_dir/root" \
  BASH_ENV="$bash_env" /bin/bash -s -- wsl)
is wsl-on-a-terminal-asks-until-each-check-passes \
  "exit 0, 4 prompts $(expected_log wsl | awk '{ print } / ssh-add.exe -l$| ghtkn exec -- true$/ { print; print }')" \
  "$terminal $(cat "$log")"

echo "summary: $checks checks, $failures failed"
((failures == 0))
