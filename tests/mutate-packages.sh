#!/usr/bin/env bash
# Break one condition of the package wiring at a time and require the checks in
# tests/packages.sh that cover it to fail. A surviving mutant means those checks
# prove nothing. The per-tool checks are mutated through `git` (which /usr/bin
# also has) and `claude` (which it does not). These checks have no mutant:
# host-user, profile-facts, build-home-files, build-system, build-generation and
# etc-zshrc-generated guard this harness rather than the files under test, and
# generation-home-path is home-manager's own link to the profile this test
# already built.
# The per-user group reads the built macOS system, so it needs a mac; CI runs
# it in the darwin jobs and the common group on the Linux runner. The per-host
# group's mutants depend on the host, so every job runs it.
# Usage: tests/mutate-packages.sh [group]
#        group: all (default), common, per-user, per-host
# Env: DOTFILES_HOST and ZSH_BIN are passed through to tests/packages.sh.
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
group=${1:-all}
default_host=wsl
[[ $(uname -s) == Darwin ]] && default_host=personal-mac
host=${DOTFILES_HOST:-$default_host}

# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

runs() { # <group>
  [[ $group == all || $group == "$1" ]]
}

# .gitignore is here because tests/packages.sh asks git what it ignores.
copied=(flake.nix flake.lock hosts nix home .gitignore)
copy_tree() { # <dir>
  local entry
  for entry in "${copied[@]}"; do
    cp -R "$repo_dir/$entry" "$1/$entry"
  done
}

run_mutant() { # <dir> <check>... <file> <old> <new>
  local dir=$1 checks=$2 file=$3 old=$4 new=$5 out
  copy_tree "$dir"
  mutate_apply "$dir/$file" "$old" "$new" || return
  out=$("$repo_dir/tests/packages.sh" "$dir" 2>&1) || true
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

# For a file the checks read rather than a line in one: mutate_apply only
# substitutes, so a missing file needs its own mutant.
run_removed() { # <dir> <check>... <file>
  local dir=$1 checks=$2 file=$3 out
  copy_tree "$dir"
  rm -r "${dir:?}/${file:?}" || return
  out=$("$repo_dir/tests/packages.sh" "$dir" 2>&1) || true
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

expect_caught() { # <check>... <description> <file> <old> <new>
  mutant "$2" run_mutant "$1" "$3" "$4" "$5"
}

# <line> leaves its place and goes in after the first line of <anchor>.
run_moved() { # <dir> <check>... <file> <line> <anchor>
  local dir=$1 checks=$2 file=$3 line=$4 anchor=$5 out
  copy_tree "$dir"
  mutate_apply "$dir/$file" "$line" '' || return
  mutate_apply "$dir/$file" "$anchor" "${anchor%%$'\n'*}"$'\n'"$line${anchor#*$'\n'}" || return
  out=$("$repo_dir/tests/packages.sh" "$dir" 2>&1) || true
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $checks
}

expect_caught_moved() { # <check>... <description> <file> <line> <anchor>
  mutant "$2" run_moved "$1" "$3" "$4" "$5"
}

expect_caught_removed() { # <check>... <description> <file>
  mutant "$2" run_removed "$1" "$3"
}

mutate_inputs "${copied[@]}" tests/packages.sh tests/p10k-contrast.py tests/mutate-packages.sh tests/lib/
mutate_baseline 'the files as committed' "$repo_dir/tests/packages.sh"

if runs common; then
  # git is the case that matters most: /usr/bin has one, so a dropped package is
  # answered by the system copy rather than by "not found".
  expect_caught 'bin-git zsh-git package-names' 'git is dropped from the list' \
    nix/packages.nix $'    git\n' ''

  expect_caught 'bin-claude zsh-claude package-names' 'Claude Code is dropped from the list' \
    nix/packages.nix $'    (import ./claude.nix { inherit pkgs; })\n' ''

  expect_caught 'bin-herdr zsh-herdr package-names' 'herdr is dropped from the list' \
    nix/packages.nix $'    herdr\n' ''

  expect_caught 'package-names plugin-zsh-syntax-highlighting' \
    'the syntax-highlighting plugin is dropped from the list' \
    nix/packages.nix $'    zsh-syntax-highlighting\n' ''

  expect_caught 'package-names' 'the real gh is added next to the wrapper, which needs its name' \
    nix/packages.nix $'    atuin\n  ]\n' $'    atuin\n    gh\n  ]\n'

  expect_caught gh-is-wrapper 'the real gh is installed in place of the wrapper' \
    nix/vaults.nix 'home.packages = [ builds.gh ]' 'home.packages = [ pkgs.gh ]'

  expect_caught 'bin-gh zsh-gh package-names gh-is-wrapper' 'the gh wrapper is not installed' \
    nix/vaults.nix 'home.packages = [ builds.gh ]' 'home.packages = [ ]'

  expect_caught completion-gh 'the wrapper brings no zsh completion' \
    nix/ghtkn.nix $'        ln -s ${pkgs.gh}/share/zsh/site-functions/_gh $out/share/zsh/site-functions/_gh\n' ''

  expect_caught 'package-names' 'a language runtime is installed globally' \
    nix/packages.nix $'    atuin\n  ]\n' $'    atuin\n    nodejs\n  ]\n'

  expect_caught 'unfree-admitted build-profile' 'the unfree allowance no longer names claude-code' \
    flake.nix '[ "claude-code"' '['

  expect_caught 'unfree-allow-unfree unfree-admitted' 'every unfree package is allowed' \
    flake.nix 'allowUnfreePredicate = pkg: builtins.elem (nixpkgs.lib.getName pkg) [' \
    'allowUnfree = true; allowUnfreePredicate = pkg: true || builtins.elem (nixpkgs.lib.getName pkg) ['

  expect_caught 'unfree-admitted' 'the unfree allowance no longer names 1password-cli' \
    flake.nix ' "1password-cli"' ''

  expect_caught 'unfree-admitted' 'the unfree predicate admits a second name' \
    flake.nix '[ "claude-code"' '[ "unrar" "claude-code"'

  expect_caught 'unfree-admitted' 'the unfree predicate admits anything it is asked about' \
    flake.nix 'pkg: builtins.elem (nixpkgs.lib.getName pkg) [' 'pkg: true || builtins.elem (nixpkgs.lib.getName pkg) ['

  expect_caught 'unfree-admitted' 'the unfree predicate matches a prefix of the name' \
    flake.nix 'builtins.elem (nixpkgs.lib.getName pkg) [' \
    'builtins.any (name: nixpkgs.lib.hasPrefix name (nixpkgs.lib.getName pkg)) ['

  expect_caught 'real-dir-.config/zsh real-dir-.config/mise real-dir-.config/atuin' \
    'the zsh directory is linked as a whole' \
    nix/home.nix $'      "zsh/.zshenv"\n      "zsh/.zprofile"\n      "zsh/.zshrc"\n      "zsh/.p10k.zsh"\n      "mise/config.toml"\n      "atuin/config.toml"\n' \
    $'      "zsh"\n'

  expect_caught 'real-dir-.config/mise' 'the mise directory is linked as a whole' \
    nix/home.nix '"mise/config.toml"' '"mise"'

  # The platform and agent files go too: a link inside a linked directory fails the build.
  expect_caught 'real-dir-.config/git' 'the git directory is linked as a whole' \
    nix/home.nix \
    $'      "git/config"\n      "git/ignore"\n      "git/personal.gitconfig"\n    ] (path: {\n      source = link ".config/${path}";\n    })\n    // {\n      # The 1Password signer, and on wsl the ssh command, under the one name the git config includes.\n      "git/platform.gitconfig".source = link ".config/git/${platform}.gitconfig";\n    }\n    // lib.optionalAttrs (host ? agentSigningKey) {\n      "git/agent.gitconfig".source = link ".config/git/agent.gitconfig";\n    };\n' \
    $'      "git"\n    ] (path: {\n      source = link ".config/${path}";\n    });\n'

  expect_caught 'link-.config/git/personal.gitconfig' 'the personal identity is not linked' \
    nix/home.nix $'      "git/personal.gitconfig"\n' ''

  expect_caught 'link-.config/git/platform.gitconfig' 'the other OS'"'"'s signer is linked' \
    nix/home.nix 'then "darwin" else "wsl"' 'then "wsl" else "darwin"'

  expect_caught 'link-.config/atuin/config.toml real-dir-.config/atuin' 'the atuin config is not linked' \
    nix/home.nix $'      "atuin/config.toml"\n' ''

  expect_caught 'link-.config/zsh/.p10k.zsh' 'the powerlevel10k config is not linked' \
    nix/home.nix $'      "zsh/.p10k.zsh"\n' ''

  expect_caught 'link-.config/zsh/.zshrc link-.config/mise/config.toml link-.config/atuin/config.toml link-.config/git/config' \
    'the files are copied into the store instead of linked out of it' \
    nix/home.nix '    source = link ".config/${path}";' '    source = ../home/.config/${path};'

  expect_caught 'link-.zshenv link-.config/zsh/.zshrc' 'the links point at a checkout somewhere else' \
    nix/home.nix '"${config.home.homeDirectory}/repos/github.com/paveg/dotfiles"' '"/tmp/elsewhere/dotfiles"'

  expect_caught 'link-.zshenv' 'the top-level .zshenv is not linked at all' \
    nix/home.nix $'  home.file.".zshenv".source = link ".zshenv";\n' ''

  expect_caught 'link-.zshenv' 'the top-level .zshenv is copied into the store' \
    nix/home.nix 'link ".zshenv"' '../home/.zshenv'

  expect_caught 'mise-refuses-asdf mise-disable-backends' 'the global mise config allows the asdf backend' \
    home/.config/mise/config.toml 'disable_backends = ["asdf"]' 'disable_backends = []'

  expect_caught 'mise-disable-backends' 'the global mise config disables a backend the projects use' \
    home/.config/mise/config.toml 'disable_backends = ["asdf"]' 'disable_backends = ["asdf", "aqua"]'

  expect_caught 'atuin-reads-config' 'the atuin config sets a style atuin does not have' \
    home/.config/atuin/config.toml 'style = "compact"' 'style = "bogus"'

  expect_caught 'herdr-reads-config' 'the herdr config binds a key herdr cannot parse' \
    home/.config/herdr/config.toml 'prefix = "ctrl+s"' 'prefix = "ctrl+nonsense"'

  expect_caught 'link-.config/herdr/config.toml real-dir-.config/herdr' 'the herdr config is not linked' \
    nix/home.nix $'      "herdr/config.toml"\n' ''

  expect_caught 'link-.config/herdr/config.toml real-dir-.config/herdr' 'the herdr directory is linked as a whole' \
    nix/home.nix $'      "herdr/config.toml"\n' $'      "herdr"\n'

  expect_caught 'link-.claude/skills/renmen' "the renmen skill's link points at nothing" \
    nix/agents-home.nix '/skills/renmen"; }' '/skills/gone"; }'
  expect_caught 'link-.config/abx/config.toml' 'the abx config is not linked' \
    nix/home.nix $'    configFile = link ".config/abx/config.toml";\n' ''

  expect_caught 'link-.local/share/abx/abx.plugin.zsh link-.config/abx/config.toml' 'the abx module is off' \
    nix/home.nix $'    enable = true;\n    enableZshIntegration = false;\n' $'    enable = false;\n    enableZshIntegration = false;\n'

  expect_caught 'real-dir-.local/bin link-.local/bin/herdr-url-open' 'the whole ~/.local/bin is linked' \
    nix/home.nix 'home.file.".local/bin/herdr-url-open".source = link ".local/bin/herdr-url-open";' \
    'home.file.".local/bin".source = link ".local/bin";'

  expect_caught 'link-.local/bin/herdr-url-open' 'the URL picker is not linked' \
    nix/home.nix $'  home.file.".local/bin/herdr-url-open".source = link ".local/bin/herdr-url-open";\n' ''

  expect_caught 'link-.local/bin/herdr-url-open' 'the URL picker is copied into the store' \
    nix/home.nix 'link ".local/bin/herdr-url-open"' '../home/.local/bin/herdr-url-open'

  expect_caught 'package-names theme-powerlevel10k p10k-dir-from-repo-root' \
    'powerlevel10k is dropped from the list' \
    nix/packages.nix $'    zsh-powerlevel10k\n' ''

  p10k_config=home/.config/zsh/.p10k.zsh
  p10k_kube=$'    kubecontext             # kubernetes context, always on, so a production one is seen before Enter\n'
  p10k_aws=$'    aws                     # aws profile and region, always on\n'
  p10k_time=$'    time                    # current time\n'
  expect_caught p10k-git-status 'the prompt leaves out git' \
    "$p10k_config" $'    vcs                     # git status\n' ''

  expect_caught p10k-git-status 'the stash mark comes without its count' \
    "$p10k_config" 'res+=" ${clean}*${VCS_STATUS_STASHES}"' 'res+=" ${clean}*"'

  expect_caught p10k-dir-from-repo-root 'the path is not cut at the repository root' \
    "$p10k_config" 'POWERLEVEL9K_DIR_TRUNCATE_BEFORE_MARKER=first' 'POWERLEVEL9K_DIR_TRUNCATE_BEFORE_MARKER=false'

  expect_caught p10k-dir-short 'a long path is shortened only past 80 columns' \
    "$p10k_config" 'POWERLEVEL9K_DIR_MAX_LENGTH=40' 'POWERLEVEL9K_DIR_MAX_LENGTH=80'

  expect_caught p10k-dir-short 'a long path is shortened only past 64 columns' \
    "$p10k_config" 'POWERLEVEL9K_DIR_MAX_LENGTH=40' 'POWERLEVEL9K_DIR_MAX_LENGTH=64'

  expect_caught 'p10k-kubecontext p10k-kubecontext-prod-red-bold' 'the prompt leaves out the Kubernetes context' \
    "$p10k_config" "$p10k_kube" ''

  expect_caught 'p10k-aws p10k-aws-prod-red-bold' 'the prompt leaves out the AWS profile' \
    "$p10k_config" "$p10k_aws" ''

  expect_caught 'p10k-kubecontext p10k-warnings-after-false p10k-warnings-after-slow' \
    'the Kubernetes context shows only while kubectl and its kin are typed' \
    "$p10k_config" "  # typeset -g POWERLEVEL9K_KUBECONTEXT_SHOW_ON_COMMAND=" "  typeset -g POWERLEVEL9K_KUBECONTEXT_SHOW_ON_COMMAND="

  expect_caught 'p10k-aws p10k-warnings-after-false p10k-warnings-after-slow' \
    'the AWS profile shows only while aws and its kin are typed' \
    "$p10k_config" "  # typeset -g POWERLEVEL9K_AWS_SHOW_ON_COMMAND=" "  typeset -g POWERLEVEL9K_AWS_SHOW_ON_COMMAND="

  # Line one's right side is dropped whole when it does not fit at 82 columns,
  # and widens after a failed or slow command.
  expect_caught_moved 'p10k-kubecontext p10k-warnings-after-false p10k-warnings-after-slow p10k-warnings-while-typing' \
    "the Kubernetes context is on line one's right side" "$p10k_config" "$p10k_kube" "$p10k_time"

  # Line three's right side is hidden once a typed command reaches it.
  expect_caught_moved 'p10k-aws p10k-warnings-while-typing' "the AWS profile is on line three's right side" \
    "$p10k_config" "$p10k_aws" $'    newline\n    # ip                    # ip address'

  expect_caught p10k-warnings-own-line 'the prompt character shares line two with the warnings' \
    "$p10k_config" $'    # =========================[ Line #3 ]=========================\n    newline                 # \\n\n    prompt_char' \
    $'    prompt_char'

  expect_caught p10k-ssh-context 'the prompt leaves out user@host over SSH' \
    "$p10k_config" $'    context                 # user@hostname\n' ''

  expect_caught p10k-time 'the prompt leaves out the time' \
    "$p10k_config" "$p10k_time" ''

  expect_caught 'p10k-aws p10k-aws-prod-red-bold' 'the AWS profile is drawn without its region' \
    "$p10k_config" '${P9K_AWS_PROFILE//\%/%%}${P9K_AWS_REGION:+ ${P9K_AWS_REGION//\%/%%}}' '${P9K_AWS_PROFILE//\%/%%}'

  expect_caught p10k-warnings-after-false 'the prompt character stays green after a failed command' \
    "$p10k_config" 'PROMPT_CHAR_ERROR_{VIINS,VICMD,VIVIS,VIOWR}_FOREGROUND=1' 'PROMPT_CHAR_ERROR_{VIINS,VICMD,VIVIS,VIOWR}_FOREGROUND=76'

  expect_caught p10k-transient-prompt 'earlier prompts are left whole' \
    "$p10k_config" 'POWERLEVEL9K_TRANSIENT_PROMPT=always' 'POWERLEVEL9K_TRANSIENT_PROMPT=off'

  expect_caught p10k-instant-prompt-quiet 'the config prints during start-up' \
    "$p10k_config" $'  # Zsh >= 5.1 is required.\n' $'  print -r -- probe-startup-noise\n  # Zsh >= 5.1 is required.\n'

  # Past the probe's old fixed 5 s wait: typed into start-up, its first line
  # left the next terminal without an instant prompt to warn from.
  expect_caught p10k-instant-prompt-quiet 'start-up prints after 6 s' \
    home/.config/zsh/.zshrc $'  source $ZDOTDIR/.zshrc.local\nfi\n' $'  source $ZDOTDIR/.zshrc.local\nfi\nsleep 6; echo dots-init-noise\n'

  expect_caught p10k-kubecontext-prod-red-bold 'a production Kubernetes context is not singled out' \
    "$p10k_config" $'KUBECONTEXT_CLASSES=(\n      \'*prod*\'  PROD\n' $'KUBECONTEXT_CLASSES=(\n'

  expect_caught p10k-kubecontext-prod-red-bold 'a production Kubernetes context is not on red' \
    "$p10k_config" "KUBECONTEXT_PROD_BACKGROUND='#f7768e'" "KUBECONTEXT_PROD_BACKGROUND='#bb9af7'"

  expect_caught 'p10k-kubecontext-prod-red-bold p10k-contrast' 'a production Kubernetes context is red text on red' \
    "$p10k_config" "KUBECONTEXT_PROD_FOREGROUND='#1a1b26'" "KUBECONTEXT_PROD_FOREGROUND='#f7768e'"

  expect_caught p10k-kubecontext-prod-red-bold 'a production Kubernetes context is not bold' \
    "$p10k_config" 'KUBECONTEXT_PROD_CONTENT_EXPANSION="%B$' 'KUBECONTEXT_PROD_CONTENT_EXPANSION="$'

  expect_caught p10k-aws-prod-red-bold 'a production AWS profile is not singled out' \
    "$p10k_config" $'AWS_CLASSES=(\n      \'*prod*\'  PROD\n' $'AWS_CLASSES=(\n'

  expect_caught p10k-aws-prod-red-bold 'a production AWS profile is not on red' \
    "$p10k_config" "AWS_PROD_BACKGROUND='#f7768e'" "AWS_PROD_BACKGROUND='#ff9e64'"

  expect_caught 'p10k-aws-prod-red-bold p10k-contrast' 'a production AWS profile is red text on red' \
    "$p10k_config" "AWS_PROD_FOREGROUND='#1a1b26'" "AWS_PROD_FOREGROUND='#f7768e'"

  expect_caught p10k-aws-prod-red-bold 'a production AWS profile is not bold' \
    "$p10k_config" 'AWS_PROD_CONTENT_EXPANSION="%B$' 'AWS_PROD_CONTENT_EXPANSION="$'

  # The contrast check reads the config itself, so these need no prompt.
  # A class with no colours of its own is drawn in p10k's built-in ones:
  # white on red for aws, white on magenta for kubecontext.
  expect_caught p10k-contrast "a staging AWS class takes p10k's built-in colours" \
    "$p10k_config" $'AWS_CLASSES=(\n      \'*prod*\'  PROD\n' $'AWS_CLASSES=(\n      \'*prod*\'  PROD\n      \'*stg*\'   STAGING\n'

  expect_caught p10k-contrast "a staging Kubernetes class takes p10k's built-in colours" \
    "$p10k_config" $'KUBECONTEXT_CLASSES=(\n      \'*prod*\'  PROD\n' $'KUBECONTEXT_CLASSES=(\n      \'*prod*\'  PROD\n      \'*stg*\'   STAGING\n'

  expect_caught p10k-contrast 'a non-production AWS profile is light grey on orange' \
    "$p10k_config" 'POWERLEVEL9K_AWS_DEFAULT_FOREGROUND=0' 'POWERLEVEL9K_AWS_DEFAULT_FOREGROUND=7'

  expect_caught p10k-contrast 'the Git formatter writes light grey on green' \
    "$p10k_config" "local       meta='%0F'" "local       meta='%7F'"

  expect_caught p10k-contrast 'the stale Git status is dark text on dark grey' \
    "$p10k_config" 'POWERLEVEL9K_VCS_LOADING_BACKGROUND=7' 'POWERLEVEL9K_VCS_LOADING_BACKGROUND=8'

  expect_caught p10k-contrast 'a failed command turns the prompt character a red too dark to read' \
    "$p10k_config" 'PROMPT_CHAR_ERROR_{VIINS,VICMD,VIVIS,VIOWR}_FOREGROUND=1' 'PROMPT_CHAR_ERROR_{VIINS,VICMD,VIVIS,VIOWR}_FOREGROUND=196'

  expect_caught p10k-contrast 'a segment has a text colour and no background' \
    "$p10k_config" $'  typeset -g POWERLEVEL9K_PERLBREW_BACKGROUND=4\n' ''

  expect_caught p10k-contrast 'a segment colour is a name the checker cannot resolve' \
    "$p10k_config" 'POWERLEVEL9K_TIME_BACKGROUND=7' 'POWERLEVEL9K_TIME_BACKGROUND=white'

  karabiner_config=home/.config/karabiner/karabiner.json
  expect_caught_removed \
    'karabiner-json-parses karabiner-caps-lock karabiner-left-command-alone karabiner-right-command-alone' \
    'the Karabiner configuration is gone from the checkout' "$karabiner_config"

  expect_caught 'karabiner-caps-lock' 'Caps Lock is no longer remapped to Control' \
    "$karabiner_config" \
    $'            "simple_modifications": [\n                {\n                    "from": { "key_code": "caps_lock" },\n                    "to": [{ "key_code": "left_control" }]\n                }\n            ],\n' \
    $'            "simple_modifications": [],\n'

  expect_caught 'karabiner-left-command-alone' 'a lone left Command no longer sends japanese_eisuu' \
    "$karabiner_config" \
    $'                                "to_if_alone": [{ "key_code": "japanese_eisuu" }],\n' ''

  expect_caught 'karabiner-right-command-alone' 'a lone right Command no longer sends japanese_kana' \
    "$karabiner_config" \
    $'                                "to_if_alone": [{ "key_code": "japanese_kana" }],\n' ''

  expect_caught 'karabiner-ignores-backups' "Karabiner's automatic_backups/ is no longer ignored" \
    .gitignore $'home/.config/karabiner/automatic_backups/\n' ''
fi

if runs per-user; then
  if [[ $host == wsl ]]; then
    mutate_na "the per-user profile checks need a macOS host, and this run is on $host"
  else
    expect_caught 'per-user-git per-user-claude' 'the packages never reach the per-user profile' \
      nix/darwin.nix $'    useUserPackages = true;\n' ''

    # Without the extension, the first switch on a wiped Mac stops in
    # home-manager's collision check: the Karabiner-Elements cask it installs
    # creates a real ~/.config/karabiner before home-manager links it.
    expect_caught home-manager-backup-ext 'the switch hands home-manager no backup extension' \
      nix/darwin.nix $'    backupFileExtension = "before-dotfiles";\n' ''

    expect_caught home-manager-backup-ext 'the switch hands home-manager another backup extension' \
      nix/darwin.nix 'backupFileExtension = "before-dotfiles";' 'backupFileExtension = "bak";'

    expect_caught activate-installs-op 'the 1Password CLI module is disabled, so /usr/local/bin/op is never installed' \
      nix/darwin.nix 'programs._1password.enable = true;' 'programs._1password.enable = false;'

    expect_caught activate-installs-op 'the module installs another package as op' \
      nix/darwin.nix 'programs._1password.enable = true;' \
      $'programs._1password.enable = true;\n  programs._1password.package = pkgs.hello;'

    expect_caught activate-installs-op 'the module is disabled and the same install runs after home-manager activates, so the first switch renders before op exists' \
      nix/darwin.nix 'programs._1password.enable = true;' \
      $'programs._1password.enable = false;\n  system.activationScripts.postActivation.text = pkgs.lib.mkAfter \'\'\n    install -o root -g wheel -m0555 -D \\\n      ${pkgs.lib.getExe pkgs._1password-cli} /usr/local/bin/op\n  \'\';'

    expect_caught launchd-ORCA_TELEMETRY_DISABLED 'GUI apps never get ORCA_TELEMETRY_DISABLED' \
      nix/darwin.nix $'    ORCA_TELEMETRY_DISABLED = "1";\n' ''

    expect_caught launchd-HOMEBREW_NO_ANALYTICS 'GUI apps get HOMEBREW_NO_ANALYTICS with another value' \
      nix/darwin.nix 'HOMEBREW_NO_ANALYTICS = "1";' 'HOMEBREW_NO_ANALYTICS = "0";'

    expect_caught 'launchd-ORCA_TELEMETRY_DISABLED launchd-HOMEBREW_NO_ANALYTICS' \
      'the variables go to the system domain, not the user'"'"'s' \
      nix/darwin.nix 'launchd.user.envVariables = {' 'launchd.envVariables = {'

    expect_caught 'plugin-zsh-autosuggestions plugin-zsh-syntax-highlighting' \
      'the per-user profile does not link the plugin directories' \
      nix/darwin.nix $'    "/share/zsh-autosuggestions"\n    "/share/zsh-syntax-highlighting"\n' ''

    expect_caught 'theme-powerlevel10k p10k-dir-from-repo-root' \
      'the per-user profile does not link the powerlevel10k directory' \
      nix/darwin.nix $'    "/share/zsh-powerlevel10k"\n' ''

    expect_caught etc-zshrc-no-compinit "nix-darwin's /etc/zshrc runs compinit before .zshrc" \
      nix/darwin.nix $'    enableCompletion = false;\n' ''

    expect_caught etc-zshrc-no-compinit "nix-darwin's /etc/zshrc runs bashcompinit" \
      nix/darwin.nix $'    enableBashCompletion = false;\n' ''

    expect_caught etc-zshrc-no-promptinit "nix-darwin's /etc/zshrc loads a prompt theme" \
      nix/darwin.nix $'    promptInit = "";\n' ''

    expect_caught 'agent-launchd-command agent-launchd-restart' 'the ghtkn agent never runs on macOS' \
      nix/darwin.nix \
      $'  launchd.user.agents.ghtkn-agent.serviceConfig = {\n    ProgramArguments = [\n      (pkgs.lib.getExe pkgs.ghtkn)\n      "agent"\n      "start"\n    ];\n    RunAtLoad = true;\n    KeepAlive.SuccessfulExit = false;\n  };\n' ''

    expect_caught agent-launchd-command 'the LaunchAgent runs ghtkn agent without start' \
      nix/darwin.nix $'      "agent"\n      "start"\n' $'      "agent"\n'

    expect_caught agent-launchd-restart 'the LaunchAgent restarts the agent after ghtkn agent stop too' \
      nix/darwin.nix 'KeepAlive.SuccessfulExit = false;' 'KeepAlive = true;'

    expect_caught agent-launchd-restart 'the agent does not start at login' \
      nix/darwin.nix $'    RunAtLoad = true;\n' ''

    expect_caught homebrew-brewfile 'one of the macOS apps is dropped from the cask list' \
      nix/darwin.nix $'    "raycast"\n' ''

    # The casks one host adds through hosts/<host>.nix.
    if [[ $host == personal-mac ]]; then
      expect_caught homebrew-brewfile 'personal-mac loses one of its own apps' \
        hosts/personal-mac.nix $'    "discord"\n' ''

      expect_caught homebrew-brewfile "the host's casks are never added to the list" \
        nix/darwin.nix $'  ]\n  ++ host.casks;\n' $'  ];\n'
    else
      expect_caught homebrew-brewfile "$host loses its own app" \
        "hosts/$host.nix" 'casks = [ "slack" ];' 'casks = [ ];'

      expect_caught homebrew-brewfile "$host gets an app of personal-mac's too" \
        "hosts/$host.nix" 'casks = [ "slack" ];' 'casks = [ "slack" "discord" ];'

      expect_caught homebrew-brewfile "$host loses one of its formulae" \
        "hosts/$host.nix" $'    "saml2aws"\n' ''

      expect_caught homebrew-brewfile "the host's formulae are never added to the list" \
        nix/darwin.nix $'  homebrew.brews = host.brews or [ ];\n' ''
    fi

    # An untrusted tap aborts activation on Homebrew 6.0.0 and later, so the
    # casks would never be installed.
    expect_caught homebrew-brewfile 'the tap Orca comes from is not trusted' \
      nix/darwin.nix $'      trusted = true;\n' ''

    expect_caught homebrew-bundle-flags 'a switch zaps every app that is not in the Brewfile' \
      nix/darwin.nix $'  homebrew.enable = true;\n' \
      $'  homebrew.enable = true;\n  homebrew.onActivation.cleanup = "zap";\n'

    # The Brewfile above is installed only because nix-homebrew puts Homebrew
    # there first. Each of these leaves the Brewfile untouched, so the mutants
    # above stay caught while the switch itself stops working.
    expect_caught 'homebrew-setup-before-bundle homebrew-setup-user' \
      'nix-homebrew is off, so the first switch finds no Homebrew and aborts' \
      flake.nix $'                enable = true;\n' $'                enable = false;\n'

    expect_caught homebrew-setup-user 'nix-homebrew sets Homebrew up for another user than the primary one' \
      flake.nix 'user = host.user;' 'user = "nobody";'

    expect_caught homebrew-mutable-taps \
      'nix-homebrew takes the taps over, so `brew bundle` cannot tap Orca' \
      flake.nix $'                user = host.user;\n' $'                user = host.user;\n                mutableTaps = false;\n'
  fi
fi

# The host's own packages: what one host adds must not reach another.
if runs per-host; then
  if [[ $host == work-mac ]]; then
    expect_caught 'bin-peco zsh-peco package-names' 'work-mac loses peco' \
      hosts/work-mac.nix $'    pkgs.peco\n' ''

    expect_caught 'bin-peco zsh-peco package-names' 'the host list is never added to the profile' \
      nix/packages.nix $'  ]\n  ++ host.packages pkgs);\n' $'  ]);\n'
  else
    expect_caught package-names "$host gets peco too" \
      "hosts/$host.nix" 'packages = pkgs: [' 'packages = pkgs: [ pkgs.peco'

    expect_caught package-names 'peco moves into the list every host gets' \
      nix/packages.nix $'    atuin\n  ]\n' $'    atuin\n    peco\n  ]\n'
  fi

  if [[ $host == personal-mac ]]; then
    expect_caught 'tailscale computer-sleep' 'personal-mac runs no Tailscale' \
      hosts/personal-mac.nix 'tailscale = true;' 'tailscale = false;'

    expect_caught computer-sleep 'personal-mac sleeps after an hour' \
      nix/darwin.nix 'then "never" else null;' 'then 60 else null;'

    expect_caught touch-id-sudo 'personal-mac sudo asks for the password alone' \
      hosts/personal-mac.nix 'touchId = true;' 'touchId = false;'

    expect_caught touch-id-sudo 'sudo inside tmux gets no Touch ID' \
      nix/darwin.nix 'reattach = host.touchId or false;' 'reattach = false;'

    expect_caught agent-signer-pinned 'the signer pins a key other than the host'"'"'s' \
      nix/agent-signing.nix 'fingerprint=${pkgs.lib.escapeShellArg fingerprint}' 'fingerprint=SHA256:x'

    expect_caught 'codex-agent-git-env agent-signer-no-handle-in-store' 'codex runs without the agent launcher' \
      nix/packages.nix $'    "codex"\n' ''

    expect_caught 'claude-agent-git-env-2 claude-agent-git-env-02 claude-agent-git-env-08 claude-agent-git-env-010 claude-agent-refuses-full-count agent-signer-no-handle-in-store' 'claude runs without the agent launcher' \
      nix/packages.nix $'    "claude-code"\n' ''

    expect_caught agent-signer-apple-keygen 'the signer runs whichever ssh-keygen PATH finds' \
      nix/agent-signing.nix 'ssh_keygen=/usr/bin/ssh-keygen' 'ssh_keygen=ssh-keygen'

    expect_caught 'claude-agent-git-env-08 claude-agent-git-env-010 codex-agent-git-env-08 codex-agent-git-env-010' \
      'the launcher reads a leading 0 as octal' nix/agent-git-env.sh 'n=$((10#$n))' 'n=$((n))'

    expect_caught 'claude-agent-refuses-full-count codex-agent-refuses-full-count' \
      'the launcher appends past the last slot git reads' nix/agent-git-env.sh ' || ((10#$n >= 2147483647))' ''

    expect_caught agent-signer-no-handle-in-store 'a launcher holds Secure Enclave key material' \
      nix/agent-signing.nix 'real=${exe}' $'real=${exe}\n# sk-ecdsa-sha2-nistp256@openssh.com'
  elif [[ $host == work-mac ]]; then
    expect_caught 'claude-agent-git-env-2 claude-agent-git-env-02 claude-agent-git-env-08 claude-agent-git-env-010 not-linked-.config/git/agent.gitconfig not-linked-.local/bin/agent-ssh-sign' \
      'work-mac gets the agent signing key too' \
      hosts/work-mac.nix 'profile = "work";' $'profile = "work";\n  agentSigningKey = "SHA256:x";'

    expect_caught tailscale 'work-mac runs Tailscale too' \
      nix/darwin.nix 'services.tailscale.enable = host.tailscale or false;' 'services.tailscale.enable = true;'

    expect_caught computer-sleep 'work-mac never sleeps either' \
      nix/darwin.nix 'if host.tailscale or false then "never" else null;' '"never";'

    expect_caught touch-id-sudo 'work-mac sudo asks for a Touch ID it cannot reach' \
      nix/darwin.nix 'touchIdAuth = host.touchId or false;' 'touchIdAuth = true;'
  fi

  personal_app_link='{ "ghtkn/gh-app".source = linkHome ".config/ghtkn/gh-app.personal"; }'
  if [[ $host == work-mac ]]; then
    expect_caught 'link-.config/ghtkn/ghtkn.yaml link-.config/ghtkn/gh-app' \
      'work-mac links the personal app instead of the work profile'"'"'s files' \
      nix/vaults.nix 'if host.profile == "work" then' 'if false then'

    expect_caught 'link-.config/ghtkn/ghtkn.yaml link-.config/ghtkn/gh-app' \
      'work-mac links the ghtkn files from outside the work profile'"'"'s ghtkn directory' \
      nix/vaults.nix '/.config/dots-work/ghtkn/${name}' '/.config/dots-work/${name}'

    expect_caught activation-no-ghtkn-render 'work-mac renders the personal ghtkn.yaml over its link' \
      nix/vaults.nix 'home.activation.ghtknConfig = lib.mkIf personal (' 'home.activation.ghtknConfig = lib.mkIf true ('

    expect_caught activation-no-op-documents-restore 'work-mac restores the personal 1Password documents' \
      nix/vaults.nix 'home.activation.opDocuments = lib.mkIf personal (' 'home.activation.opDocuments = lib.mkIf true ('
  else
    expect_caught 'activation-ghtkn-render activation-ghtkn-template' "$host never renders ghtkn.yaml" \
      nix/vaults.nix 'home.activation.ghtknConfig = lib.mkIf personal (' 'home.activation.ghtknConfig = lib.mkIf false ('

    expect_caught activation-op-documents-restore "$host never restores the 1Password documents" \
      nix/vaults.nix 'home.activation.opDocuments = lib.mkIf personal (' 'home.activation.opDocuments = lib.mkIf false ('

    expect_caught activation-op-documents-restore "$host's restore step looks op up by name" \
      nix/vaults.nix '${lib.escapeShellArg config.home.homeDirectory} ${op}' '${lib.escapeShellArg config.home.homeDirectory} op'

    expect_caught activation-op-documents-restore "$host restores into another directory than its home" \
      nix/vaults.nix '${lib.escapeShellArg config.home.homeDirectory} ${op}' '${lib.escapeShellArg config.xdg.configHome} ${op}'

    if [[ $host == wsl ]]; then
      expect_caught activation-keeps-switch-path 'wsl empties the activation PATH, so the render step finds no op.exe' \
        nix/vaults.nix $'  home.emptyActivationPath = lib.mkIf (personal && !isDarwin) false;\n' ''
    else
      expect_caught 'activation-ghtkn-render activation-op-documents-restore' "$host looks op up on a PATH that nix-darwin's activation does not give it" \
        nix/vaults.nix 'then "/usr/local/bin/op" else' 'then "op" else'
    fi

    other_os_checks='activation-ghtkn-render activation-op-documents-restore'
    [[ $host == wsl ]] && other_os_checks+=' activate-no-op-install'
    expect_caught "$other_os_checks" "$host calls the other OS's op" \
      nix/vaults.nix 'then "/usr/local/bin/op" else "op.exe"' 'then "op.exe" else "/usr/local/bin/op"'

    expect_caught activation-ghtkn-render "$host renders a file ghtkn does not read" \
      nix/vaults.nix '/ghtkn/ghtkn.yaml"}' '/ghtkn/config.yaml"}'

    expect_caught link-.config/ghtkn/gh-app "$host gives gh no app" \
      nix/vaults.nix "$personal_app_link" '{ }'

    expect_caught 'link-.config/ghtkn/gh-app not-linked-.config/ghtkn/ghtkn.yaml' \
      "$host links the work profile's ghtkn files" \
      nix/vaults.nix 'if host.profile == "work" then' 'if true then'

    expect_caught real-dir-.config/ghtkn "$host links the ghtkn directory as a whole, so ghtkn.yaml lands in the checkout" \
      nix/vaults.nix "$personal_app_link" '{ "ghtkn".source = linkHome ".config/ghtkn"; }'
  fi

  ssh_line='home.file.".ssh/config" = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin { source = ./ssh_config; };'
  if [[ $host == wsl ]]; then
    expect_caught ssh-config 'wsl gets the macOS ssh config' \
      nix/home.nix 'lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {' 'lib.mkIf true {'

    # Without it, a real ~/.claude/rules stops wsl's switch in the collision check.
    expect_caught home-manager-backup-ext 'the wsl switch hands home-manager no backup extension' \
      flake.nix $'          { home.backupFileExtension = "before-dotfiles"; }\n' ''

    expect_caught 'agent-systemd-command agent-systemd-enabled' 'wsl gets no ghtkn agent' \
      nix/vaults.nix 'systemd.user.services.ghtkn-agent = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {' \
      'systemd.user.services.ghtkn-agent = lib.mkIf false {'

    expect_caught agent-systemd-command 'the unit restarts the agent after ghtkn agent stop too' \
      nix/vaults.nix 'Restart = "on-failure";' 'Restart = "always";'

    expect_caught agent-systemd-enabled 'the unit is installed but never started' \
      nix/vaults.nix $'    Install.WantedBy = [ "default.target" ];\n' ''
  else
    expect_caught ssh-config "$host gets no ssh config" \
      nix/home.nix "  $ssh_line"$'\n' ''

    expect_caught ssh-config 'the ssh config links into the checkout, where an edit changes it live' \
      nix/home.nix 'source = ./ssh_config;' 'source = config.lib.file.mkOutOfStoreSymlink "${checkout}/nix/ssh_config";'

    expect_caught ssh-config 'another file is installed as the ssh config' \
      nix/home.nix 'source = ./ssh_config;' 'source = ../home/.config/git/ignore;'
  fi

  # Only the evaluated entry catches `recursive`: home-manager links a source
  # directory that is missing, as the checkout is on a CI runner, with one
  # symlink either way, so the built tree cannot tell the two apart.
  karabiner_line='home.file.".config/karabiner" = lib.mkIf isDarwin { source = link ".config/karabiner"; };'
  if [[ $host == wsl ]]; then
    expect_caught karabiner-whole-directory 'wsl links the Karabiner directory too' \
      nix/home.nix "$karabiner_line" "${karabiner_line/lib.mkIf isDarwin/lib.mkIf true}"
  else
    expect_caught link-.config/ghostty/config "$host gets no Ghostty configuration" \
      nix/home.nix '  home.file.".config/ghostty/config" = lib.mkIf isDarwin { source = link ".config/ghostty/config"; };'$'\n' ''

    expect_caught 'karabiner-whole-directory link-.config/karabiner' \
      "$host gets no Karabiner configuration" \
      nix/home.nix "  $karabiner_line"$'\n' ''

    expect_caught karabiner-whole-directory \
      'the directory is linked file by file, so karabiner.json itself is a symlink' \
      nix/home.nix '{ source = link ".config/karabiner"; }' \
      '{ source = link ".config/karabiner"; recursive = true; }'

    expect_caught 'karabiner-whole-directory link-.config/karabiner' \
      'karabiner.json alone is linked, leaving ~/.config/karabiner a real directory' \
      nix/home.nix "$karabiner_line" \
      'home.file.".config/karabiner/karabiner.json" = lib.mkIf isDarwin { source = link ".config/karabiner/karabiner.json"; };'
  fi
fi

mutate_context="group $group, host $host"
mutate_finish
