#!/usr/bin/env bash
# Check what the built configuration gives a host, with no Nix switch: the
# package set is exactly the one the design names, unfree packages are admitted
# by name only, every global CLI tool is in the home-manager profile and wins
# over /usr/bin, the profile that PATH names serves that same profile and the
# zsh plugins, the zsh, mise, atuin and git directories are real directories
# whose files link into the checkout, the gh there is the wrapper that
# tests/ghtkn.sh checks and brings gh's zsh completion, ~/.config/ghtkn is a
# real directory whose files come from the checkout on personal hosts and from
# the work profile on work-mac, only personal hosts run the ghtkn.yaml render
# step that tests/ghtkn.sh checks, with /usr/local/bin/op on macOS, where the
# switch installs it, and op.exe from the switch's PATH on wsl, which installs
# no op, the
# ghtkn agent runs the profile's ghtkn from launchd on macOS and systemd on
# wsl and is restarted only after a failure, the ssh config is a store copy on
# macOS
# alone, ~/.config/karabiner is one directory link into the checkout on the Macs
# and absent on wsl, the karabiner.json it links parses and holds the Caps Lock
# and lone-Command remaps, the committed .gitignore keeps the automatic_backups/
# Karabiner writes there out of the checkout's status, the global mise config
# refuses the asdf backend, the built
# atuin
# accepts the atuin config, and on macOS the switch sets the launchd variables
# for GUI apps, hands home-manager the extension it renames a target an app
# already owns to, and the generated /etc/zshrc leaves completion and the prompt to
# $ZDOTDIR/.zshrc and the Brewfile it hands `brew bundle` holds the macOS GUI
# apps and the trusted tap one of them comes from, installed without an upgrade
# and without a cleanup, by a Homebrew that nix-homebrew sets up for the primary
# user before that `brew bundle` runs and leaves able to tap, and only
# personal-mac runs the open-source tailscaled from launchd with its CLI on PATH
# and never sleeps.
# Usage: tests/packages.sh [repo-dir]
# Env: DOTFILES_HOST selects the host (default: personal-mac on macOS, wsl
#      elsewhere). ZSH_BIN overrides the zsh to test.
set -uo pipefail

repo_dir=${1:-$(cd "$(dirname "$0")/.." && pwd)}
# Physical path: a `path:` flake reference rejects one that crosses a symlink,
# which macOS's /var is.
repo_dir=$(cd "$repo_dir" && pwd -P)
default_host=wsl
[[ $(uname -s) == Darwin ]] && default_host=personal-mac
host=${DOTFILES_HOST:-$default_host}
zsh_bin=${ZSH_BIN:-$(command -v zsh)}
nix_bin=(nix --extra-experimental-features 'nix-command flakes')

# Command names, not package names: what a caller types is the behaviour under
# test. `gh` is the wrapper around ghtkn.
commands=(
  claude git gh ghq fzf rg fd bat eza zoxide jq nvim just lazygit herdr lefthook gitleaks
  kubectl k9s stern kubectx kubens aqua ghtkn mise uv rustup elan atuin sops argocd abx renmen
)
# The same set by name, from docs/design.md "Packages", so a package that ships
# no command of its own is still accounted for. `gh` is the wrapper that
# nix/ghtkn.nix builds under nixpkgs' name; the real package would collide with
# it, and gh-is-wrapper tells the two apart.
packages=(
  claude-code git gh ghq fzf ripgrep fd bat eza zoxide zsh-autosuggestions
  zsh-syntax-highlighting powerlevel10k jq neovim just lazygit herdr lefthook gitleaks
  kubectl k9s stern kubectx aqua ghtkn mise uv rustup elan atuin sops argocd abx renmen
)
# What hosts/<host>.nix adds for that host alone, as command and package.
if [[ $host == work-mac ]]; then
  commands+=(peco eksctl aws-sso-util colima docker kind)
  packages+=(peco eksctl aws-sso-util colima docker kind)
fi
if [[ $host == personal-mac ]]; then
  commands+=(talosctl yq xcodegen colima docker codex agy ffmpeg)
  packages+=(talosctl yq xcodegen colima docker codex antigravity-cli ffmpeg)
fi
if [[ $host != work-mac ]]; then
  commands+=(gh-user openscad print3d-render print3d-check)
  packages+=(gh-user print3d-tools)
fi
# $ZDOTDIR/.zshrc sources share/<plugin>/<plugin>.zsh from the profiles on PATH.
plugins=(zsh-autosuggestions zsh-syntax-highlighting)
# home-manager puts these in home.packages itself, so the set under test is
# not the whole list. Ceiling: a home-manager update that changes its own set
# fails package-names, and the fix is to edit this list.
hm_packages=(home-configuration-reference-manpage hm-session-vars.sh)
if [[ $host == wsl ]]; then
  hm_packages+=(dummy-xdg-mime-dirs1 dummy-xdg-mime-dirs2 man-db shared-mime-info)
fi
# Unfree packages are admitted by name: claude-code, and the 1Password CLI that
# nix-darwin's programs._1password installs (lib.getName of _1password-cli).
unfree_admitted=(claude-code 1password-cli)
# A prefix of an admitted name and that name with a suffix are in here, so a
# predicate that matches on anything less than the whole name is refused.
unfree_refused=(claude claude-code-x cursor raycast unrar vscode)
# One link per file, so these directories stay real directories.
linked_files=(
  .zshenv
  .config/zsh/.zshenv .config/zsh/.zprofile .config/zsh/.zshrc .config/zsh/.p10k.zsh
  .config/mise/config.toml .config/atuin/config.toml .config/herdr/config.toml
  .config/abx/config.toml
  .local/bin/herdr-url-open
  .config/git/config .config/git/ignore .config/git/personal.gitconfig
)
real_dirs=(.config/zsh .config/mise .config/atuin .config/herdr .local/bin .config/git .config/ghtkn)
# What gh and ghtkn read from ~/.config/ghtkn: the personal hosts link the app
# for gh from the checkout and render ghtkn.yaml themselves, and work-mac links
# both from the work profile, whose canonical copy lives in ~/.config/dots-work.
if [[ $host == work-mac ]]; then
  work_profile_links=(.config/ghtkn/ghtkn.yaml:ghtkn/ghtkn.yaml .config/ghtkn/gh-app:ghtkn/gh-app)
  not_linked=()
else
  linked_files+=(.config/ghtkn/gh-app:.config/ghtkn/gh-app.personal)
  work_profile_links=()
  not_linked=(.config/ghtkn/ghtkn.yaml)
fi
# launchd.user.envVariables on macOS, as <name>=<value>.
launchd_vars=(ORCA_TELEMETRY_DISABLED=1 HOMEBREW_NO_ANALYTICS=1)
# What `brew bundle` installs on macOS, as the Brewfile the built switch hands
# it spells them: the macOS GUI apps and formulae of docs/design.md "Packages"
# and the tap Orca comes from, which Homebrew 6.0.0 and later refuse untrusted.
# nix-darwin marks a cask or formula trusted by default, and that takes effect
# on a fully-qualified name alone, so the plain ones carry the option without
# needing it.
brewfile_lines=(
  'cask "1password", trusted: true'
  'cask "figma", trusted: true'
  'cask "ghostty", trusted: true'
  'cask "google-chrome", trusted: true'
  'cask "google-japanese-ime", trusted: true'
  'cask "karabiner-elements", trusted: true'
  'cask "obsidian", trusted: true'
  'cask "raycast", trusted: true'
  'cask "stablyai/orca/orca", trusted: true'
  'tap "stablyai/orca", trusted: true'
)
# What hosts/<host>.nix adds to that list for that host alone.
if [[ $host == personal-mac ]]; then
  brewfile_lines+=(
    'cask "bambu-studio", trusted: true'
    'cask "claude", trusted: true'
    'cask "discord", trusted: true'
    'cask "google-drive", trusted: true'
    'cask "hhkb", trusted: true'
    'cask "logi-options+", trusted: true'
    'cask "spotify", trusted: true'
    'cask "todoist-app", trusted: true'
    'mas "Xcode", id: 497799835'
  )
else
  brewfile_lines+=(
    'brew "openssl@3", trusted: true'
    'brew "saml2aws", trusted: true'
    'cask "slack", trusted: true'
  )
fi
# The flags that follow the Brewfile on every `brew bundle` the switch runs:
# --no-upgrade from homebrew.onActivation.upgrade staying false, and nothing
# from cleanup staying "none", which would add --force-cleanup ("uninstall"),
# --zap --force-cleanup ("zap"), or a second, checking invocation ("check").
brewfile_flags='--no-upgrade'
# Tailscale runs on personal-mac alone (ADR 0010): the launchd daemons whose
# command is the store's tailscaled, whether the first one starts at load, and
# whether the system profile has the CLI the setup steps call.
tailscale_want='daemons=0 RunAtLoad= cli=absent'
[[ $host == personal-mac ]] && tailscale_want='daemons=1 RunAtLoad=true cli=present'
# The same host never sleeps: the lines of activate that set computer sleep,
# none elsewhere, so another Mac's own setting is left alone.
sleep_want=''
[[ $host == personal-mac ]] && sleep_want="systemsetup -setComputerSleep 'never' &> /dev/null"
# Only personal-mac has a Touch ID sensor in reach, so only its sudo asks for it.
touch_id_want='pam_reattach=0 pam_tid=0'
[[ $host == personal-mac ]] && touch_id_want='pam_reattach=1 pam_tid=1'
# Agents sign with a Secure Enclave key on personal-mac alone (ADR 0005): its
# agent.gitconfig link, its signer, and claude and codex run through
# nix/agent-git-env.sh.
if [[ $host == personal-mac ]]; then
  linked_files+=(.config/git/agent.gitconfig)
else
  not_linked+=(.config/git/agent.gitconfig .local/bin/agent-ssh-sign)
fi
# <link>:<file under home/>, where the file that is linked depends on the OS.
platform=darwin
[[ $host == wsl ]] && platform=wsl
linked_files+=(".config/git/platform.gitconfig:.config/git/$platform.gitconfig")
# Karabiner-Elements is a macOS app that stops detecting changes when
# karabiner.json itself is a symlink, so the Macs link the whole directory and
# wsl gets no entry at all.
karabiner_want=none
if [[ $host != wsl ]]; then
  karabiner_want=".config/karabiner:recursive=false"
  linked_files+=(.config/karabiner .config/ghostty/config)
fi
# home-manager.backupFileExtension in nix/darwin.nix: the suffix the switch
# renames a target to when an app or an earlier setup owns it already.
backup_ext=before-dotfiles
# The remaps the owner relies on, as the keys Karabiner sends: read as values
# out of the profile Karabiner loads, so reformatting karabiner.json or
# rewording a rule's description changes nothing here.
karabiner_json=$repo_dir/home/.config/karabiner/karabiner.json
karabiner_caps_lock=left_control
karabiner_left_command=japanese_eisuu
karabiner_right_command=japanese_kana
# What Karabiner writes into the directory it reads, which on the Macs is the
# checkout, under a name of the form it uses.
karabiner_backup=home/.config/karabiner/automatic_backups/karabiner_20260101.json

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

brief() { # <file>
  tr '\n' ' ' <"$1" | cut -c1-300
}

sorted() { # <word>...
  local out
  out=$(printf '%s\n' "$@" | LC_ALL=C sort | tr '\n' ' ')
  printf '%s' "${out% }"
}

summary() {
  echo "summary: $checks checks, $failures failed (host $host, repo $repo_dir)"
}

user=$("${nix_bin[@]}" eval --raw --file "$repo_dir/hosts/$host.nix" user 2>"$work_dir/user.err")
if [[ -z $user ]]; then
  fail host-user "hosts/$host.nix has no user: $(brief "$work_dir/user.err")"
  summary
  exit 1
fi
ok host-user

if [[ $host == wsl ]]; then
  home_dir=/home/$user
  root_attr="homeConfigurations.\"$user@wsl\""
  hm_expr=c.config
  config_attr="homeConfigurations.\"$user@wsl\".config"
else
  home_dir=/Users/$user
  root_attr="darwinConfigurations.$host"
  hm_expr="c.config.home-manager.users.\"$user\""
  config_attr="darwinConfigurations.$host.config.home-manager.users.$user"
fi
# Where every link has to point, by design.md "Repository layout". Derived from
# the host's login name rather than read back from the configuration, so a
# configuration that moves the checkout cannot agree with itself.
checkout=$home_dir/repos/github.com/paveg/dotfiles

# The nixpkgs configuration and the package list, from the pkgs set that builds
# the profile. Evaluation only, and before any build, so these answer for a
# host whose system this machine cannot build.
facts_fn=$(
  cat <<NIX
c:
let
  pkgs = c.pkgs;
  cfg = pkgs.config;
  lib = pkgs.lib;
  # What nixpkgs asks before it evaluates an unfree package, with a name in
  # place of the package: allowUnfree lets every one of them through.
  admits = name: cfg.allowUnfree || (cfg.allowUnfreePredicate or (_: false)) { pname = name; version = "0"; };
  words = xs: lib.concatStringsSep " " (lib.sort (a: b: a < b) xs);
  # Every entry the configuration puts at or under ~/.config/karabiner, with
  # whether home-manager descends into the directory and links each file.
  karabinerEntries = builtins.filter
    (f: f.target == ".config/karabiner" || lib.hasPrefix ".config/karabiner/" f.target)
    (lib.attrValues $hm_expr.home.file);
  karabiner =
    if karabinerEntries == [ ] then
      "none"
    else
      words (map (f: f.target + ":recursive=" + lib.boolToString f.recursive) karabinerEntries);
in
lib.concatStrings [
  "allow-unfree " (lib.boolToString cfg.allowUnfree) "\n"
  "unfree-admitted " (words (builtins.filter admits [ $(printf '"%s" ' "${unfree_admitted[@]}" "${unfree_refused[@]}") ])) "\n"
  "karabiner " karabiner "\n"
  "packages " (words (map (p: lib.getName p) $hm_expr.home.packages))
]
NIX
)
fact() { # <key>
  local line
  line=$(grep "^$1 " <<<"$facts")
  printf '%s' "${line#"$1" }"
}

facts=$("${nix_bin[@]}" eval --raw "path:$repo_dir#$root_attr" --apply "$facts_fn" 2>"$work_dir/facts.err")
if [[ -z $facts ]]; then
  fail profile-facts "$(brief "$work_dir/facts.err")"
else
  ok profile-facts
  is unfree-allow-unfree false "$(fact allow-unfree)"
  is unfree-admitted "$(sorted "${unfree_admitted[@]}")" "$(fact unfree-admitted)"
  is package-names "$(sorted "${packages[@]}" "${hm_packages[@]}")" "$(fact packages)"
  is karabiner-whole-directory "$karabiner_want" "$(fact karabiner)"
fi

# path: rather than the directory on its own, so a copied or uncommitted tree
# builds the same way a checkout does.
build_attr() { # <attribute> <log-name>
  "${nix_bin[@]}" build --no-link --print-out-paths "path:$repo_dir#$1" 2>"$work_dir/$2.err"
}

profile=$(build_attr "$config_attr.home.path" profile)
if [[ -z $profile ]]; then
  fail build-profile "$(brief "$work_dir/profile.err")"
  summary
  exit 1
fi
ok build-profile

home_files=$(build_attr "$config_attr.home-files" home-files)
if [[ -z $home_files ]]; then
  fail build-home-files "$(brief "$work_dir/home-files.err")"
else
  ok build-home-files
fi

for cmd in "${commands[@]}"; do
  if [[ -x $profile/bin/$cmd ]]; then
    ok "bin-$cmd"
  else
    fail "bin-$cmd" "$profile/bin/$cmd is not executable"
  fi
done

# An empty HOME, so an already installed profile cannot stand in for the one
# just built. Ceiling: on a host whose /etc/zshenv prepends another Nix profile
# (a switched nix-darwin host), that profile answers instead and this fails.
zsh_home=$work_dir/empty-home
mkdir -p "$zsh_home"
for cmd in "${commands[@]}"; do
  got=$(env -i HOME="$zsh_home" TERM=dumb PATH="$profile/bin:/usr/bin:/bin" \
    "$zsh_bin" -c "command -v $cmd" 2>"$work_dir/zsh.err")
  if [[ $got == "$profile/bin/$cmd" ]]; then
    ok "zsh-$cmd"
  else
    fail "zsh-$cmd" "want '$profile/bin/$cmd', got '$got', stderr: $(brief "$work_dir/zsh.err")"
  fi
done

# PATH names a profile, not home.path itself: on macOS the per-user profile
# nix-darwin builds, on wsl the one home-manager's generation installs.
if [[ $host == wsl ]]; then
  generation=$(build_attr "homeConfigurations.\"$user@wsl\".activationPackage" generation)
  if [[ -z $generation ]]; then
    fail build-generation "$(brief "$work_dir/generation.err")"
  else
    is generation-home-path "$profile" "$(readlink "$generation/home-path" 2>"$work_dir/readlink.err")"
    # wsl calls op.exe on the Windows side and installs no op of its own.
    is activate-no-op-install "" "$(grep -E '1password-cli|/usr/local/bin/op' "$generation/activate" 2>&1 | tr '\n' ' ')"
    # The standalone switch takes the suffix from its own activate script.
    is home-manager-backup-ext "$backup_ext" \
      "$(sed -nE "s/^ *\[\[ -v HOME_MANAGER_BACKUP_EXT \]\] \|\| export HOME_MANAGER_BACKUP_EXT='?([^']*)'?\$/\1/p" "$generation/activate")"
  fi
  path_profile=$profile
else
  system=$(build_attr "darwinConfigurations.$host.system" system)
  if [[ -z $system ]]; then
    fail build-system "$(brief "$work_dir/system.err")"
  else
    for cmd in "${commands[@]}"; do
      per_user=$system/etc/profiles/per-user/$user/bin/$cmd
      is "per-user-$cmd" "$profile/bin/$cmd" "$(readlink "$per_user" 2>>"$work_dir/readlink.err")"
    done
    # For apps that launchd starts without a shell: the switch sets each one in
    # the primary user's launchd domain, so the line must carry that user.
    for var in "${launchd_vars[@]}"; do
      name=${var%%=*} value=${var#*=}
      if grep -qE "sudo --user='?$user'? -- launchctl setenv $name '$value'\$" "$system/activate"; then
        ok "launchd-$name"
      else
        fail "launchd-$name" "$system/activate has no user launchctl setenv $name '$value': $(grep -n 'launchctl setenv' "$system/activate" 2>&1 | tr '\n' ' ' | cut -c1-200)"
      fi
    done
    # The ghtkn agent runs the profile's own ghtkn, starts at login, and is
    # restarted only after a failure, since `ghtkn agent stop` exits 0.
    plist=$system/user/Library/LaunchAgents/org.nixos.ghtkn-agent.plist
    agent_args=$(for index in 0 1 2 3; do plutil -extract "ProgramArguments.$index" raw -o - "$plist" 2>/dev/null; done)
    is agent-launchd-command "$(readlink "$profile/bin/ghtkn") agent start" "$(tr '\n' ' ' <<<"$agent_args" | sed 's/ $//')"
    is agent-launchd-restart "RunAtLoad=true SuccessfulExit=false" \
      "RunAtLoad=$(plutil -extract RunAtLoad raw -o - "$plist" 2>&1) SuccessfulExit=$(plutil -extract KeepAlive.SuccessfulExit raw -o - "$plist" 2>&1)"
    # The module's install line, which nix-darwin's activate runs as root: the
    # profile's CLI, at the path the render and restore steps name, and before
    # home-manager's activation runs those steps.
    install_op=$(grep -A1 '^install .* -D' "$system/activate" | tr -d '\\\n')
    install_op_pattern='^install -o root -g wheel -m0555 -D +/nix/store/[^/]+-1password-cli-[^/]+/bin/op /usr/local/bin/op$'
    install_op_line=$(grep -n -m1 '^install .* -D' "$system/activate" | cut -d: -f1)
    home_manager_line=$(grep -n -m1 '^echo Activating home-manager configuration' "$system/activate" | cut -d: -f1)
    if [[ $install_op =~ $install_op_pattern ]] && ((${install_op_line:-0} > 0 && ${install_op_line:-0} < ${home_manager_line:-0})); then
      ok activate-installs-op
    else
      fail activate-installs-op "$system/activate installs '$install_op' on line ${install_op_line:-none}, home-manager activates on line ${home_manager_line:-none}"
    fi
    # The suffix a target that an app or an earlier setup owns is renamed to.
    # nix-darwin's home-manager module passes it in the environment of the
    # script it calls, not in `activate` itself, so read it from that script.
    hm_script=$(grep -ohE "/nix/store/[a-z0-9]+-activation-$user\$" "$system/activate" | head -1)
    if [[ -r $hm_script ]]; then
      is home-manager-backup-ext "$backup_ext" \
        "$(sed -nE "s/^export HOME_MANAGER_BACKUP_EXT='?([^']*)'?\$/\1/p" "$hm_script")"
    else
      fail home-manager-backup-ext "$system/activate calls no home-manager activation script for $user: '$hm_script'"
    fi
    path_profile=$system/etc/profiles/per-user/$user
    tailscaled_plists=()
    while IFS= read -r plist_file; do
      [[ -n $plist_file ]] && tailscaled_plists+=("$plist_file")
    done < <(grep -lE '/nix/store/[^ <]+/bin/tailscaled' "$system"/Library/LaunchDaemons/*.plist 2>/dev/null)
    tailscaled_run_at_load=
    ((${#tailscaled_plists[@]} > 0)) &&
      tailscaled_run_at_load=$(plutil -extract RunAtLoad raw -o - "${tailscaled_plists[0]}" 2>&1)
    tailscale_cli=absent
    [[ -x $system/sw/bin/tailscale ]] && tailscale_cli=present
    is tailscale "$tailscale_want" \
      "daemons=${#tailscaled_plists[@]} RunAtLoad=$tailscaled_run_at_load cli=$tailscale_cli"
    is computer-sleep "$sleep_want" \
      "$(grep -E '^[[:space:]]*systemsetup -setComputerSleep' "$system/activate" | sed -E 's/^[[:space:]]+//' | tr '\n' ' ' | sed 's/ $//')"
    # sudo on personal-mac asks for Touch ID first, also inside tmux; work-mac
    # keeps the password alone. A missing file counts as neither line.
    sudo_local=$(cat "$system/etc/pam.d/sudo_local" 2>/dev/null) || sudo_local=
    is touch-id-sudo "$touch_id_want" \
      "pam_reattach=$(grep -cE '^auth[[:space:]]+optional[[:space:]]+[^[:space:]]*pam_reattach[.]so' <<<"$sudo_local") pam_tid=$(grep -cE '^auth[[:space:]]+sufficient[[:space:]]+pam_tid[.]so' <<<"$sudo_local")"
    # $ZDOTDIR/.zshrc runs the one compinit and sets the prompt, so the
    # generated /etc/zshrc, read before it, does neither. The header proves the
    # file is nix-darwin's and not missing.
    etc_zshrc=$system/etc/zshrc
    if grep -q '^# /etc/zshrc: DO NOT EDIT' "$etc_zshrc" 2>/dev/null; then
      ok etc-zshrc-generated
      is etc-zshrc-no-compinit "" "$(grep compinit "$etc_zshrc" | tr '\n' ' ')"
      is etc-zshrc-no-promptinit "" "$(grep promptinit "$etc_zshrc" | tr '\n' ' ')"
    else
      fail etc-zshrc-generated "$etc_zshrc is missing or not nix-darwin's"
    fi
    # The apps, from the Brewfile the built activation hands `brew bundle`
    # rather than from the option, so a Brewfile the switch never names, or one
    # whose lines homebrew.extraConfig adds, is read here too.
    brewfile=$(grep -ohE "/nix/store/[a-z0-9]+-Brewfile" "$system/activate" | sort -u | head -1)
    is homebrew-brewfile \
      "$(printf '%s\n' "${brewfile_lines[@]}" | LC_ALL=C sort | tr '\n' ' ')" \
      "$(grep -hE '^(tap|brew|cask|mas) ' "$brewfile" 2>/dev/null | LC_ALL=C sort | tr '\n' ' ')"
    # Every brew bundle the switch runs, by the flags that follow the Brewfile,
    # so a cleanup that would remove an app installed by hand shows up here.
    is homebrew-bundle-flags "$brewfile_flags" \
      "$(sed -nE "s#^.*brew bundle --file='[^']+' *##p" "$system/activate" | tr '\n' ' ' | sed 's/ $//')"
    # The Brewfile reaches `brew bundle` only because nix-homebrew installs the
    # Homebrew nix-darwin's module does not: its check aborts the switch where
    # /opt/homebrew/bin/brew is missing and INSTALLING_HOMEBREW is unset, which
    # is every switch on an erased Mac. Both of nix-homebrew's lines are
    # ordered against the line they answer for, not merely present.
    activate_line() { # <pattern>: the first matching line of the activation, or 0
      local line
      line=$(grep -n -m1 -E -e "$1" "$system/activate" | cut -d: -f1)
      printf '%s' "${line:-0}"
    }
    installing_line=$(activate_line '^INSTALLING_HOMEBREW=1$')
    abort_line=$(activate_line '-z "\$\{INSTALLING_HOMEBREW:-\}"')
    setup_line=$(activate_line '^/nix/store/[a-z0-9]+-setup-homebrew$')
    bundle_line=$(activate_line 'brew bundle --file=')
    if ((installing_line > 0 && abort_line > installing_line && setup_line > 0 && bundle_line > setup_line)); then
      ok homebrew-setup-before-bundle
    else
      fail homebrew-setup-before-bundle "$system/activate sets INSTALLING_HOMEBREW on line $installing_line and checks it on $abort_line, sets Homebrew up on $setup_line and runs brew bundle on $bundle_line"
    fi
    # What that setup does, read from the script the line above calls.
    setup_script=$(grep -ohE '^/nix/store/[a-z0-9]+-setup-homebrew$' "$system/activate" | head -1)
    if [[ -r $setup_script ]]; then
      # The setup chowns the prefix to this name, and the brew bundle line
      # above runs as the primary user, so the two have to agree.
      is homebrew-setup-user "$user" \
        "$(sed -nE 's/^NIX_HOMEBREW_UID=\$\(id -u "([^"]+)".*/\1/p' "$setup_script")"
      # `brew bundle` taps stablyai/orca itself, which it cannot do once
      # nix-homebrew has linked the Taps directory to a read-only store path.
      is homebrew-mutable-taps "" \
        "$(grep -oE '/bin/ln -shf "/nix/store/[^"]+" "\$HOMEBREW_LIBRARY/Taps"' "$setup_script" | tr '\n' ' ')"
    else
      fail homebrew-setup-user "$system/activate calls no setup-homebrew script"
      fail homebrew-mutable-taps "$system/activate calls no setup-homebrew script"
    fi
  fi
fi

# nix-darwin's per-user profile links only environment.pathsToLink, so a
# package can be in home.path and still be missing from the profile on PATH.
if [[ -n ${path_profile-} ]]; then
  for plugin in "${plugins[@]}"; do
    if [[ -r $path_profile/share/$plugin/$plugin.zsh ]]; then
      ok "plugin-$plugin"
    else
      fail "plugin-$plugin" "$path_profile/share/$plugin/$plugin.zsh is not readable"
    fi
  done
  if [[ -r $path_profile/share/zsh-powerlevel10k/powerlevel10k.zsh-theme ]]; then
    ok theme-powerlevel10k
  else
    fail theme-powerlevel10k "$path_profile/share/zsh-powerlevel10k/powerlevel10k.zsh-theme is not readable"
  fi
  # The prompt as a terminal shows it: an interactive zsh on a zsh/zpty
  # terminal of 82 columns, with this repository's home files and this
  # profile as ~/.nix-profile, over SSH, under a production kubeconfig
  # context and a production AWS profile with a region. It is read in a
  # repository with one stash, one staged and one untracked file once
  # gitstatusd has answered, again after `false` and after `sleep 3`, and
  # once more while a long command is typed and not entered. A second
  # terminal of 200 columns, which starts from the instant prompt cache the
  # first one left, is read once in the repository: wide enough for line
  # one's right side even on a GitHub macOS runner, whose host name holds a
  # UUID. A third of 400 columns is read once in a deep directory outside any
  # repository: so wide that p10k shortens the path for its length alone,
  # not to leave room on the line. Each pty is given its size with
  # stty before zsh starts: on a pty with no size zsh writes p10k's
  # unexpanded prompt into the capture.
  p10k_home=$work_dir/p10k-home
  p10k_repo=$p10k_home/work/dots-probe-repo
  # 69 columns from ~, so that p10k shortens it: cutting work to w leaves 66,
  # cutting the next directory to p leaves exactly 41, and only cutting the
  # third to w fits in 40. A cap anywhere from 41 to 80 leaves a longer path.
  p10k_outside=$p10k_home/work/probe-outside-a-repository/with-a-thirty-column-directory/leaf
  mkdir -p "$p10k_home/.kube" "$p10k_repo/a/b" "$p10k_outside"
  cp -R "$repo_dir/home/." "$p10k_home/"
  ln -s "$path_profile" "$p10k_home/.nix-profile"
  cat >"$p10k_home/.kube/config" <<'KUBE'
apiVersion: v1
kind: Config
clusters: [{name: probe-cluster, cluster: {server: "https://127.0.0.1:1"}}]
users: [{name: probe-user, user: {}}]
contexts: [{name: probe-prod-ctx, context: {cluster: probe-cluster, user: probe-user, namespace: probe-ns}}]
current-context: probe-prod-ctx
KUBE
  # A HOME of its own: the one above holds this repository's git config, which
  # signs every commit.
  mkdir -p "$work_dir/p10k-git-home"
  p10k_git() { # <git-arg>...
    env -i HOME="$work_dir/p10k-git-home" PATH=/usr/bin:/bin GIT_CONFIG_NOSYSTEM=1 \
      GIT_AUTHOR_NAME=probe GIT_AUTHOR_EMAIL=probe@example.invalid \
      GIT_COMMITTER_NAME=probe GIT_COMMITTER_EMAIL=probe@example.invalid \
      "$profile/bin/git" -C "$p10k_repo" "$@" >/dev/null 2>>"$work_dir/p10k.err"
  }
  p10k_git init -q -b dots-probe-branch
  p10k_git commit -q --allow-empty -m probe
  touch "$p10k_repo/stashed" "$p10k_repo/staged" "$p10k_repo/untracked"
  p10k_git add stashed
  p10k_git stash push -q
  p10k_git add staged
  p10k_typed='aws s3 rm s3://probe-bucket/backups/2026 --recursive'
  # Each read is the whole capture up to that moment, in p10k-<read>.raw.
  (cd "$work_dir" && "$zsh_bin" -fc '
    zmodload zsh/zpty zsh/zselect zsh/datetime || exit 1
    setopt extendedglob
    home=$1 zsh=$2 repo=$3 typed=$4 dir=$5 outside=$6
    session() { # <columns> <read>...
      zpty probe "stty cols $1 rows 40; exec env -i HOME=${(q)home} TERM=xterm-256color PATH=/usr/bin:/bin AWS_PROFILE=probe-prod AWS_REGION=ap-northeast-1 SSH_CONNECTION=192.0.2.1 ${(q)zsh} -i" || exit 1
      shift
      out=
      drain() { # <seconds>
        local end=$((EPOCHREALTIME + $1)) line
        while ((EPOCHREALTIME < end)); do
          if zpty -r -t probe line; then out+=$line; else zselect -t 5; fi
        done
      }
      # Nothing is typed until start-up is over: a line typed during it runs
      # before p10k has saved an instant prompt for the start directory, and
      # the next terminal would start with none. Start-up is over once zle
      # turns on bracketed paste. An instant prompt turns it on too, after
      # saving the cursor with \e7, so each \e7 takes one more.
      count() { # <string>: how many times it is in the capture
        print -r -- $(( (${#out} - ${#${out//"$1"/}}) / ${#1} ))
      }
      local deadline=$((EPOCHREALTIME + 30))
      while (( $(count $'\''\e[?2004h'\'') <= $(count $'\''\e7'\'') && EPOCHREALTIME < deadline )); do
        drain 0.2
      done
      drain 1
      local read
      for read; do
        case $read in
        outside) zpty -w probe "cd ${(q)outside}"; drain 2 ;;
        first | wide)
          zpty -w probe "cd ${(q)repo}/a/b"
          # gitstatusd answers on its own time: on a busy machine p10k first
          # draws "loading" and redraws once the counts arrive, so wait for them.
          deadline=$((EPOCHREALTIME + 30))
          drain 2
          while [[ ${out//$'\''\e'\''\[[0-9;?]#[a-zA-Z]/} != *"dots-probe-branch *1 +1 ?1"* ]] && ((EPOCHREALTIME < deadline)); do
            drain 1
          done
          drain 1
          ;;
        false) zpty -w probe false; drain 2 ;;
        slow) zpty -w probe "sleep 3"; drain 6 ;;
        typing) zpty -w -n probe "$typed"; drain 2 ;;
        esac
        print -rn -- "$out" >$dir/p10k-$read.raw
      done
      # Ctrl+c drops what was typed and not entered.
      zpty -w -n probe $'\''\C-c'\''
      drain 1
      zpty -w probe exit
      drain 1
      zpty -d probe
    }
    session 82 first false slow typing
    session 200 wide
    session 400 outside' p10k-probe "$p10k_home" "$zsh_bin" "$p10k_repo" "$p10k_typed" "$work_dir" "$p10k_outside" 2>>"$work_dir/p10k.err")
  # The last prompt in a capture, as a terminal of <columns> leaves it: the
  # capture is replayed cell by cell (text, cursor moves, erases and colours,
  # all that zsh writes there). zle turns on bracketed paste once the prompt
  # is drawn, with the cursor on its last line, so the last `\e[?2004h` marks
  # line three; lines one and two are the two rows above it, and a command
  # typed past the end of line three wraps onto the rows below. Earlier
  # prompts, which the transient prompt has cut to `❯ <command>`, are the rows
  # above line one.
  # Each cell is [character, foreground, background, bold], a colour as
  # "r;g;b", "5;<index>", an SGR code or null.
  p10k_prompt() { # <read> <columns>
    "$profile/bin/jq" -Rsc --argjson w "$2" '
      def sgr($p):
        ($p | if . == "" then [0] else split(";") | map(tonumber? // 0) end) as $a
        | {i: 0, s: .} | until(.i >= ($a | length);
            $a[.i] as $x
            | if $x == 0 then .s.fg = null | .s.bg = null | .s.b = false | .i += 1
              elif $x == 1 then .s.b = true | .i += 1
              elif $x == 22 then .s.b = false | .i += 1
              elif $x == 39 then .s.fg = null | .i += 1
              elif $x == 49 then .s.bg = null | .i += 1
              elif $x == 38 and $a[.i + 1] == 2 then .s.fg = ($a[.i + 2:.i + 5] | map(tostring) | join(";")) | .i += 5
              elif $x == 48 and $a[.i + 1] == 2 then .s.bg = ($a[.i + 2:.i + 5] | map(tostring) | join(";")) | .i += 5
              elif $x == 38 and $a[.i + 1] == 5 then .s.fg = "5;\($a[.i + 2])" | .i += 3
              elif $x == 48 and $a[.i + 1] == 5 then .s.bg = "5;\($a[.i + 2])" | .i += 3
              elif ($x >= 30 and $x <= 37) or ($x >= 90 and $x <= 97) then .s.fg = "\($x)" | .i += 1
              elif ($x >= 40 and $x <= 47) or ($x >= 100 and $x <= 107) then .s.bg = "\($x)" | .i += 1
              else .i += 1 end)
        | .s;
      [scan("\u001b\\[[0-9;?]*[A-Za-z]|\u001b[^\\[]|[\r\n\b]|[^\u001b\r\n\b]")]
      | reduce .[] as $t ({r: 0, c: 0, z: null, fg: null, bg: null, b: false, rows: []};
          if $t == "\r" then .c = 0
          elif $t == "\n" then .r += 1
          elif $t == "\b" then .c = ([.c - 1, 0] | max)
          elif $t | startswith("\u001b[") then
            ($t[-1:]) as $f | ($t[2:-1]) as $p | ($p | tonumber? // 1) as $n
            | if $f == "m" then sgr($p) as $s | .fg = $s.fg | .bg = $s.bg | .b = $s.b
              elif $f == "h" and $p == "?2004" then .z = .r
              elif $f == "A" then .r = ([.r - $n, 0] | max)
              elif $f == "B" then .r += $n
              elif $f == "C" then .c = ([.c + $n, $w - 1] | min)
              elif $f == "D" then .c = ([.c - $n, 0] | max)
              elif $f == "K" then .c as $c | .rows[.r] = ((.rows[.r] // [])[:$c])
              elif $f == "J" then .c as $c | .rows[.r] = ((.rows[.r] // [])[:$c]) | .rows = .rows[:.r + 1]
              else . end
          elif $t | startswith("\u001b") then .
          else (if .c >= $w then .r += 1 | .c = 0 else . end)
            | .rows[.r][.c] = [$t, .fg, .bg, .b] | .c += 1
          end)
      | .z as $z
      | [.rows[] | [(. // [])[] | . // [" ", null, null, false]]]
      | if $z == null or $z < 2 then {p: [], before: []} else {p: .[$z - 2:], before: .[:$z - 2]} end' \
      <"$work_dir/p10k-$1.raw" >"$work_dir/p10k-$1.json" 2>>"$work_dir/p10k.err"
  }
  # A query on that prompt: <read> <jq expression>.
  p10k_jq() {
    "$profile/bin/jq" -e --arg typed "$p10k_typed" --arg user "$(id -un)" '
      def row: map(.[0]) | join("");
      def text($n): .p[$n - 1] | row;
      # Line three with the rows a typed command wrapped onto.
      def typed_text: .p[2:] | map(row) | join("");
      # Line two: the warnings alone, on a line whose left side p10k never
      # drops and where a typed command never reaches.
      def warnings: text(2) | contains("probe-prod-ctx/probe-ns") and contains("probe-prod ap-northeast-1");
      # An earlier prompt that ran <command>.
      def ran($cmd): any(.before[] | row; contains("❯ " + $cmd));
      # <name> on line <n>, every cell of it bold #1a1b26 on #f7768e.
      def warned($n; $name): .p[$n - 1] as $row | (text($n) | index($name)) as $i
        | $i != null and all($row[$i:$i + ($name | length)][]; .[1] == "26;27;38" and .[2] == "247;118;142" and .[3] == true);
      (.p | length) >= 3 and ('"$2"')' "$work_dir/p10k-$1.json" >/dev/null 2>>"$work_dir/p10k.err"
  }
  for p10k_read in outside first false slow typing wide; do
    p10k_cols=82
    [[ $p10k_read == wide ]] && p10k_cols=200
    [[ $p10k_read == outside ]] && p10k_cols=400
    if [[ -s $work_dir/p10k-$p10k_read.raw ]]; then
      p10k_prompt "$p10k_read" "$p10k_cols"
    else
      echo '{"p": [], "before": []}' >"$work_dir/p10k-$p10k_read.json"
    fi
  done
  p10k_check() { # <check> <read> <jq expression>
    if p10k_jq "$2" "$3"; then
      ok "$1"
    else
      fail "$1" "$2: '$("$profile/bin/jq" -r '.p | map(map(.[0]) | join("")) | join(" | ")' "$work_dir/p10k-$2.json" 2>/dev/null)' $(brief "$work_dir/p10k.err")"
    fi
  }
  # Line one: outside a repository a long path has its first directories cut
  # to their shortest unique prefix until it fits in 40 columns; inside one
  # the path starts at its root. Then the branch with its counts.
  p10k_check p10k-dir-short outside 'text(1) | test(" ~/w/p/w/leaf ")'
  p10k_check p10k-dir-from-repo-root first 'text(1) | test("(^|[^/])dots-probe-repo/a/b ")'
  p10k_check p10k-git-status first 'text(1) | contains(" dots-probe-branch *1 +1 ?1 ")'
  # Line two: the Kubernetes context and the AWS profile with its region, and
  # no ❯, each bold #1a1b26 on Tokyo Night's red.
  p10k_check p10k-kubecontext first 'text(2) | contains("probe-prod-ctx/probe-ns")'
  p10k_check p10k-aws first 'text(2) | contains("probe-prod ap-northeast-1")'
  p10k_check p10k-warnings-own-line first '(text(2) | contains("❯") | not) and (text(3) | test("^❯"))'
  p10k_check p10k-kubecontext-prod-red-bold first 'warned(2; "probe-prod-ctx/probe-ns")'
  p10k_check p10k-aws-prod-red-bold first 'warned(2; "probe-prod ap-northeast-1")'
  # Both warnings stay on screen after a failed command, which turns ❯ red,
  # after a slow one, and while a long command is typed after ❯.
  p10k_check p10k-warnings-after-false false 'ran("false") and (.p[2][] | select(.[0] == "❯") | .[1]) == "31" and warnings'
  p10k_check p10k-warnings-after-slow slow 'ran("sleep 3") and warnings'
  p10k_check p10k-warnings-while-typing typing '(typed_text | contains("❯ " + $typed)) and warnings'
  # Earlier prompts are cut to ❯ and their command: line three alone would
  # read the same, so the warnings line must be gone from them too.
  p10k_check p10k-transient-prompt slow 'any(.before[] | row | sub(" +$"; ""); . == "❯ false") and all(.before[] | row; contains("probe-prod-ctx/probe-ns") | not)'
  # At 200 columns line one has room for user@host and the time on its right.
  p10k_check p10k-ssh-context wide 'text(1) | contains(" " + $user + "@")'
  p10k_check p10k-time wide 'text(1) | test(" [0-2][0-9]:[0-5][0-9]:[0-5][0-9]")'
  # Nothing printed during start-up, which the instant prompt of the
  # 200-column terminal would answer with a warning. That terminal has to
  # start from an instant prompt for its silence to mean anything: before it
  # first turns on bracketed paste, the capture saves the cursor and draws a
  # prompt up to ❯. (The instant prompt leaves out kubecontext and aws.)
  p10k_wide=$(cat "$work_dir/p10k-wide.raw" 2>/dev/null)
  p10k_wide=${p10k_wide%%$'\e[?2004h'*}
  if [[ $p10k_wide != *$'\e7'*❯* ]]; then
    fail p10k-instant-prompt-quiet "the 200-column terminal starts with no instant prompt"
  elif grep -q 'Console output during zsh initialization' "$work_dir"/p10k-*.raw; then
    fail p10k-instant-prompt-quiet "a capture holds p10k's instant prompt warning"
  else
    ok p10k-instant-prompt-quiet
  fi
  # Every segment in the element lists, in each of its states, and each colour
  # the Git formatter writes on each vcs background, reads at 4.5:1 or more
  # under the Ghostty palette; a colour the checker cannot resolve fails too.
  if got=$(python3 -I "$repo_dir/tests/p10k-contrast.py" "$zsh_bin" "$repo_dir/home/.config/zsh/.p10k.zsh" \
    "$repo_dir/home/.config/ghostty/config" "$path_profile/share/zsh-powerlevel10k/internal/p10k.zsh" 2>&1); then
    ok p10k-contrast
  else
    fail p10k-contrast "$(grep -v '^ok ' <<<"$got" | tr '\n' ';')"
  fi
  # The one compinit in .zshrc reads each profile's site-functions, so the
  # wrapper has to bring gh's completion there.
  got=$(env -i HOME="$zsh_home" TERM=dumb PATH=/usr/bin:/bin "$zsh_bin" -fc \
    "fpath=($path_profile/share/zsh/site-functions \$fpath); autoload -Uz compinit; compinit -D -u; files=(\${^fpath}/_gh(N)); print -r -- \${_comps[gh]-none} \${files[1]-none}" \
    2>"$work_dir/zsh.err")
  # The first _gh on fpath must be the profile's: a CI runner's own gh puts
  # one in zsh's vendor completions too.
  is completion-gh "_gh $path_profile/share/zsh/site-functions/_gh" "$got"
fi

# The gh in the profile is the wrapper tests/ghtkn.sh checks, built once: the
# real gh has the same name, so package-names cannot tell the two apart.
nix_system=$("${nix_bin[@]}" eval --raw --file "$repo_dir/hosts/$host.nix" system 2>"$work_dir/system-name.err")
wrapper=$(build_attr "packages.$nix_system.gh" wrapper)
is gh-is-wrapper "${wrapper:-no wrapper built}/bin/gh" "$(readlink "$profile/bin/gh" 2>>"$work_dir/readlink.err")"

# The claude in the profile is nix/claude.sh: with the work profile's
# claude-exec-prefix it runs that command line before the real claude, and
# without one it runs the real claude alone.
# On personal-mac the agent launcher runs it; real= names the wrapper.
claude_script=$(readlink -f "$profile/bin/claude" 2>>"$work_dir/readlink.err")
agent_real=$(sed -n 's/^real=//p' "$claude_script" 2>>"$work_dir/readlink.err")
[[ -n $agent_real ]] && claude_script=$(readlink -f "$agent_real")
claude_real=$(sed -n 's/^claude=//p' "$claude_script" 2>>"$work_dir/readlink.err")
claude_home=$work_dir/claude-home
mkdir -p "$claude_home/.config/dots-work"
is claude-without-prefix "$("$claude_real" --version 2>&1)" \
  "$(HOME=$claude_home "$profile/bin/claude" --version 2>&1)"
echo 'echo via-prefix' >"$claude_home/.config/dots-work/claude-exec-prefix"
is claude-runs-prefix "via-prefix $claude_real --version" \
  "$(HOME=$claude_home "$profile/bin/claude" --version 2>&1)"
# The prefix runs git as claude would, for a caller that set eleven entries.
# Through the launcher git reads every entry real git reads at that count,
# then the include on personal-mac; git reads the count in base 10, leading
# zeros too. A count the include cannot follow stops the launch.
printf '#!/bin/sh\n%q config --get-all probe.slot | tr "\\n" " "\n%q config --get include.path\n' \
  "$profile/bin/git" "$profile/bin/git" >"$claude_home/git-env"
chmod +x "$claude_home/git-env"
echo "$claude_home/git-env" >"$claude_home/.config/dots-work/claude-exec-prefix"
slots=()
for i in {0..10}; do slots+=("GIT_CONFIG_KEY_$i=probe.slot" "GIT_CONFIG_VALUE_$i=$i"); done
include=
[[ $host == personal-mac ]] && include='~/.config/git/agent.gitconfig'
probes=(claude "$profile/bin/claude")
# codex runs the same launcher, with codex as real: a copy whose real is the
# probe shows what codex would get.
if [[ $host == personal-mac ]]; then
  codex_script=$(readlink -f "$profile/bin/codex" 2>>"$work_dir/readlink.err")
  if [[ $(sed -n 's/^real=//p' "$codex_script") == /nix/store/*-codex-*/bin/codex ]]; then
    sed "s|^real=.*|real=$claude_home/git-env|" "$codex_script" >"$work_dir/codex-probe"
    chmod +x "$work_dir/codex-probe"
    probes+=(codex "$work_dir/codex-probe")
  else
    fail codex-agent-git-env "$profile/bin/codex does not run the agent launcher: $codex_script"
  fi
fi
for ((p = 0; p < ${#probes[@]}; p += 2)); do
  for count in 2 02 08 010; do
    caller=(env -i HOME="$claude_home" PATH=/usr/bin:/bin "${slots[@]}" "GIT_CONFIG_COUNT=$count")
    is "${probes[p]}-agent-git-env-$count" "$("${caller[@]}" "$claude_home/git-env" 2>&1)$include" \
      "$("${caller[@]}" "${probes[p + 1]}" 2>&1)"
  done
  if [[ $host == personal-mac ]]; then
    # The probe's own git fails here too, so only the launcher's refusal counts.
    is "${probes[p]}-agent-refuses-full-count" \
      'agent-git-env: GIT_CONFIG_COUNT is not a count the include fits after 1' \
      "$(env -i HOME="$claude_home" PATH=/usr/bin:/bin GIT_CONFIG_COUNT=2147483647 "${probes[p + 1]}" 2>&1) $?"
  fi
done

# On personal hosts the switch runs the render step tests/ghtkn.sh checks, on
# the committed template, into the file ghtkn reads, with the op the host
# calls; work-mac links its ghtkn.yaml instead. A cached eval of the darwin
# activation fails on Nix 2.33 (tests/agents.sh).
render_line=$("${nix_bin[@]}" --option eval-cache false eval --raw "path:$repo_dir#$root_attr" \
  --apply "c: let a = ($hm_expr).home.activation; in if a ? ghtknConfig then a.ghtknConfig.data else \"none\"" \
  2>"$work_dir/render-line.err")
read -r -a render_words <<<"$(tr '\n' ' ' <<<"$render_line")"
restore_line=$("${nix_bin[@]}" --option eval-cache false eval --raw "path:$repo_dir#$root_attr" \
  --apply "c: let a = ($hm_expr).home.activation; in if a ? opDocuments then a.opDocuments.data else \"none\"" \
  2>"$work_dir/restore-line.err")
read -r -a restore_words <<<"$(tr '\n' ' ' <<<"$restore_line")"
if [[ $host == work-mac ]]; then
  is activation-no-ghtkn-render none "${render_words[*]-}"
  is activation-no-op-documents-restore none "${restore_words[*]-}"
else
  # macOS names op by path: nix-darwin activates under `env -i` with a PATH
  # that lacks /usr/local/bin. wsl finds op.exe on the switch's PATH.
  op_cmd=/usr/local/bin/op
  [[ $host == wsl ]] && op_cmd=op.exe
  render_bin=$(build_attr "packages.$nix_system.ghtkn-render" render)
  template_arg=${render_words[2]-}
  is activation-ghtkn-render \
    "run ${render_bin:-no render step built}/bin/ghtkn-render <template> $home_dir/.config/ghtkn/ghtkn.yaml $op_cmd" \
    "${render_words[0]-} ${render_words[1]-} <template> ${render_words[3]-} ${render_words[4]-}${render_words[5]+ ${render_words[*]:5}}"
  restore_bin=$(build_attr "packages.$nix_system.op-documents-restore" restore)
  is activation-op-documents-restore \
    "run ${restore_bin:-no restore step built}/bin/op-documents-restore <manifest> $home_dir $op_cmd" \
    "${restore_words[0]-} ${restore_words[1]-} <manifest> ${restore_words[3]-} ${restore_words[4]-}${restore_words[5]+ ${restore_words[*]:5}}"
  if [[ $template_arg == /nix/store/* ]] && cmp -s "$template_arg" "$repo_dir/home/.config/ghtkn/ghtkn.personal.yaml.tpl"; then
    ok activation-ghtkn-template
  else
    fail activation-ghtkn-template "'$template_arg' is not a store copy of home/.config/ghtkn/ghtkn.personal.yaml.tpl"
  fi
  # home-manager starts its activation with only its own tools on PATH, where
  # the render step would never find op.exe.
  if [[ $host == wsl ]]; then
    path_line=$(grep '^export PATH=' "${generation-}/activate" 2>&1)
    if [[ $path_line == *'${PATH:+:}$PATH"' ]]; then
      ok activation-keeps-switch-path
    else
      fail activation-keeps-switch-path "the activation sets $(cut -c1-200 <<<"$path_line")"
    fi
  fi
fi

if [[ -n $home_files ]]; then
  if [[ $host == personal-mac ]]; then
    signer=$(readlink "$home_files/.local/bin/agent-ssh-sign" 2>>"$work_dir/readlink.err")
    pinned=$("${nix_bin[@]}" eval --raw --file "$repo_dir/hosts/personal-mac.nix" agentSigningKey 2>&1)
    if [[ $signer == /nix/store/* ]] && grep -qxF "fingerprint=$pinned" "$signer"; then
      ok agent-signer-pinned
    else
      fail agent-signer-pinned "'$signer' does not pin '$pinned'"
    fi
    # Apple's ssh-keygen by absolute path: the provider is built against it.
    if grep -qxF ssh_keygen=/usr/bin/ssh-keygen "$signer"; then
      ok agent-signer-apple-keygen
    else
      fail agent-signer-apple-keygen "$signer runs $(grep '^ssh_keygen=' "$signer")"
    fi
    # The handle stays in ~/.config/git/agent-signing: no file the switch
    # links, nor the launchers, holds key material or names the handle. The
    # scan must find a synthetic handle first, so a scan that reads nothing
    # cannot pass.
    handle_material() { # <path>...
      grep -rlI -e "BEGIN OPENSSH $(echo PRIVATE) KEY" -e sk-ecdsa-sha2-nistp256@openssh.com \
        -e id_ecdsa_sk -- "$@" 2>/dev/null
    }
    mkdir -p "$work_dir/handle-fixture/agent-signing"
    printf -- '-----BEGIN OPENSSH %s KEY-----\nsynthetic\n' PRIVATE \
      >"$work_dir/handle-fixture/agent-signing/handle"
    if closure=$("${nix_bin[@]}" path-info -r "$home_files" 2>"$work_dir/path-info.err") && [[ -n $closure ]] &&
      [[ -n $(handle_material "$work_dir/handle-fixture") ]]; then
      launchers=()
      for cli in claude codex; do
        launcher=$(readlink -f "$profile/bin/$cli" 2>>"$work_dir/readlink.err")
        grep -q '^real=/nix/store/' "$launcher" 2>/dev/null && launchers+=("$launcher")
      done
      # Only grep's 1 is clean: 2 is a file it could not read.
      # shellcheck disable=SC2086 # one store path per word
      held=$(handle_material $closure "${launchers[@]}")
      status=$?
      if ((${#launchers[@]} != 2)); then
        fail agent-signer-no-handle-in-store "found ${#launchers[@]} of the 2 launchers"
      elif ((status == 1)); then
        ok agent-signer-no-handle-in-store
      else
        fail agent-signer-no-handle-in-store "grep exited $status: $(tr '\n' ' ' <<<"$held")"
      fi
    else
      fail agent-signer-no-handle-in-store "the scan cannot run: $(tr '\n' ' ' <"$work_dir/path-info.err")"
    fi
    handle_material "$work_dir/handle-fixture/missing" >/dev/null
    is agent-signer-scan-fails-on-missing-file 2 $?
  fi
  for dir in "${real_dirs[@]}"; do
    if [[ -d $home_files/$dir && ! -L $home_files/$dir ]]; then
      ok "real-dir-$dir"
    else
      fail "real-dir-$dir" "$(ls -ld "$home_files/$dir" 2>&1)"
    fi
  done
  # Two hops: the entry points at a store hm_* link, which points at the
  # checkout. The checkout exists only on the owner's machine, so follow the
  # links by name instead of asking the filesystem. A file copied into the
  # store has no second hop, and the store path is what fails the comparison.
  for entry in "${linked_files[@]}"; do
    path=${entry%%:*} source=${entry#*:}
    store_link=$(readlink "$home_files/$path" 2>>"$work_dir/readlink.err")
    target=$(readlink "$store_link" 2>>"$work_dir/readlink.err") || target=$store_link
    is "link-$path" "$checkout/home/$source" "$target"
  done
  for entry in ${work_profile_links[@]+"${work_profile_links[@]}"}; do
    path=${entry%%:*} source=${entry#*:}
    store_link=$(readlink "$home_files/$path" 2>>"$work_dir/readlink.err")
    target=$(readlink "$store_link" 2>>"$work_dir/readlink.err") || target=$store_link
    is "link-$path" "$home_dir/.config/dots-work/$source" "$target"
  done
  # The skill comes from renmen's source, so a file it moves breaks the link.
  if [[ -r $home_files/.claude/skills/renmen/SKILL.md ]]; then
    ok link-.claude/skills/renmen
  else
    fail link-.claude/skills/renmen "no SKILL.md at $(readlink "$home_files/.claude/skills/renmen")"
  fi
  # The abx plugin that .zshrc sources: the abx module links it from the
  # package, next to the abx it runs, as tests/shell.sh expects.
  abx_plugin=$(realpath "$home_files/.local/share/abx/abx.plugin.zsh" 2>>"$work_dir/readlink.err") || abx_plugin=
  if [[ -n $abx_plugin && -r $abx_plugin && -x ${abx_plugin%/*}/abx ]]; then
    ok link-.local/share/abx/abx.plugin.zsh
  else
    fail link-.local/share/abx/abx.plugin.zsh \
      "want a readable abx.plugin.zsh next to an abx, got '$abx_plugin' ($(ls -ld "$home_files/.local/share/abx" 2>&1))"
  fi
  # A file the host writes itself must not be a link that home-manager owns.
  for path in ${not_linked[@]+"${not_linked[@]}"}; do
    if [[ -e $home_files/$path || -L $home_files/$path ]]; then
      fail "not-linked-$path" "home-manager links it: $(ls -ld "$home_files/$path" 2>&1)"
    else
      ok "not-linked-$path"
    fi
  done
  # The ssh config is a store copy, not a link into the checkout, and only on
  # macOS: wsl hands ssh to Windows.
  ssh_entry=$home_files/.ssh/config
  if [[ $host == wsl ]]; then
    if [[ -e $home_files/.ssh || -L $home_files/.ssh ]]; then
      fail ssh-config "wsl gets $(ls -ld "$home_files/.ssh" 2>&1)"
    else
      ok ssh-config
    fi
  else
    ssh_copy=$(readlink "$ssh_entry" 2>>"$work_dir/readlink.err")
    if [[ $ssh_copy == /nix/store/* && -f $ssh_copy && ! -L $ssh_copy ]] &&
      cmp -s "$ssh_copy" "$repo_dir/nix/ssh_config"; then
      ok ssh-config
    else
      fail ssh-config "want a store copy of nix/ssh_config, got '$ssh_copy' ($(ls -ld "$ssh_copy" 2>&1))"
    fi
  fi
  # On wsl the ghtkn agent is a systemd user service, as on macOS a LaunchAgent.
  if [[ $host == wsl ]]; then
    unit_dir=$home_files/.config/systemd/user
    is agent-systemd-command "ExecStart=$(readlink "$profile/bin/ghtkn") agent start Restart=on-failure" \
      "$(grep -E '^(ExecStart|Restart)=' "$unit_dir/ghtkn-agent.service" 2>&1 | tr '\n' ' ' | sed 's/ $//')"
    if [[ -e $unit_dir/default.target.wants/ghtkn-agent.service ]]; then
      ok agent-systemd-enabled
    else
      fail agent-systemd-enabled "default.target does not want ghtkn-agent.service: $(ls "$unit_dir" 2>&1 | tr '\n' ' ')"
    fi
  fi
  if [[ -s $work_dir/readlink.err && $failures -gt 0 ]]; then
    echo "readlink stderr: $(brief "$work_dir/readlink.err")"
  fi
fi

# The global mise config refuses an asdf tool before it resolves anything, so
# this needs no network and no plugin that exists.
run_mise() { # <argument>...
  (cd "$work_dir" && env -i HOME="$zsh_home" PATH=/usr/bin:/bin \
    MISE_CONFIG_DIR="$repo_dir/home/.config/mise" \
    MISE_DATA_DIR="$work_dir/mise-data" MISE_CACHE_DIR="$work_dir/mise-cache" \
    MISE_STATE_DIR="$work_dir/mise-state" GIT_TERMINAL_PROMPT=0 \
    "$profile/bin/mise" "$@" 2>&1)
}

mise_out=$(run_mise use 'asdf:paveg/no-such-mise-plugin@0.0.0')
if grep -q 'disabled by disable_backends' <<<"$mise_out"; then
  ok mise-refuses-asdf
else
  fail mise-refuses-asdf "$(tr '\n' ' ' <<<"$mise_out" | cut -c1-300)"
fi
# asdf and nothing else: disabling a backend a project needs would be refused
# the same way, and the message above does not say which backend is off.
is mise-disable-backends '["asdf"]' "$(run_mise settings get disable_backends)"

# The built atuin accepts the linked config.toml: with a key or value it
# rejects, every atuin command fails with "could not load client settings",
# and `atuin info` prints the config path only after loading it. A copy, so
# nothing atuin writes lands in the checkout.
atuin_dir=$work_dir/atuin
mkdir -p "$atuin_dir/config" "$atuin_dir/home"
cp "$repo_dir/home/.config/atuin/config.toml" "$atuin_dir/config/"
atuin_out=$(cd "$work_dir" && env -i HOME="$atuin_dir/home" PATH=/usr/bin:/bin \
  ATUIN_HOME="$atuin_dir/data" ATUIN_CONFIG_DIR="$atuin_dir/config" \
  "$profile/bin/atuin" info 2>&1)
if grep -qF "client config: \"$atuin_dir/config/config.toml\"" <<<"$atuin_out"; then
  ok atuin-reads-config
else
  fail atuin-reads-config "$(tr '\n' ' ' <<<"$atuin_out" | cut -c1-300)"
fi

# A copy, so nothing herdr writes lands in the checkout.
herdr_home=$work_dir/herdr-home
mkdir -p "$herdr_home/.config/herdr"
cp "$repo_dir/home/.config/herdr/config.toml" "$herdr_home/.config/herdr/"
herdr_out=$(cd "$work_dir" && env -i HOME="$herdr_home" PATH=/usr/bin:/bin \
  "$profile/bin/herdr" config check 2>&1)
is herdr-reads-config 'config: ok' "$herdr_out"

# The Karabiner configuration the Macs link, as Karabiner reads it: valid JSON,
# and the remaps in the one profile it loads. Checked on every host, because the
# file is tracked on every host and only the link is macOS-only.
karabiner_keys() { # <jq filter over the selected profile>
  "$profile/bin/jq" -r "[.profiles[] | select(.selected == true) | $1] | join(\" \")" \
    "$karabiner_json" 2>>"$work_dir/karabiner.err"
}
if "$profile/bin/jq" -e . "$karabiner_json" >/dev/null 2>>"$work_dir/karabiner.err"; then
  ok karabiner-json-parses
  is karabiner-caps-lock "$karabiner_caps_lock" \
    "$(karabiner_keys '.simple_modifications[] | select(.from.key_code == "caps_lock") | .to[].key_code')"
  for entry in "left:$karabiner_left_command" "right:$karabiner_right_command"; do
    side=${entry%%:*} want=${entry#*:}
    is "karabiner-$side-command-alone" "$want" \
      "$(karabiner_keys ".complex_modifications.rules[].manipulators[] | select(.from.key_code == \"${side}_command\") | .to_if_alone[].key_code")"
  done
else
  fail karabiner-json-parses "$karabiner_json: $(brief "$work_dir/karabiner.err")"
  fail karabiner-caps-lock "$karabiner_json does not parse"
  fail karabiner-left-command-alone "$karabiner_json does not parse"
  fail karabiner-right-command-alone "$karabiner_json does not parse"
fi

# Karabiner writes automatic_backups/ into that same directory, so the
# committed .gitignore has to keep those files out of `git status`. A scratch
# repository with an empty HOME and no system configuration, so the answer
# comes from that file alone and not from a global excludes file or from this
# checkout's own index.
ignore_repo=$work_dir/ignore-repo
mkdir -p "$ignore_repo/$(dirname "$karabiner_backup")"
: >"$ignore_repo/$karabiner_backup"
scratch_git() { # <git-arg>...
  (cd "$ignore_repo" && env -i HOME="$zsh_home" PATH=/usr/bin:/bin GIT_CONFIG_NOSYSTEM=1 \
    "$profile/bin/git" "$@" 2>&1)
}
if cp "$repo_dir/.gitignore" "$ignore_repo/.gitignore" 2>"$work_dir/ignore.err" &&
  scratch_git init -q >/dev/null && scratch_git check-ignore -q "$karabiner_backup"; then
  ok karabiner-ignores-backups
else
  fail karabiner-ignores-backups \
    "$repo_dir/.gitignore does not ignore $karabiner_backup: $(brief "$work_dir/ignore.err")"
fi

summary
if ((failures > 0)); then exit 1; fi
