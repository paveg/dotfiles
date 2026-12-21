#!/usr/bin/env bash
# Break one condition of the settings generator or its wiring at a time, and
# require the checks in tests/agents.sh that cover it to fail. A surviving
# mutant means those checks prove nothing. orca-copy and work-example-rules are
# mutated through the files they guard. Each mutant must still build: a build
# that fails (shellcheck included) is reported as missed, not caught.
# Usage: tests/mutate-agents.sh
set -uo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib/mutate.sh
source "$repo_dir/tests/lib/mutate.sh"

copied=(flake.nix flake.lock hosts nix home profiles plugins .claude-plugin)
copy_repo() { # <dir>
  local entry
  for entry in "${copied[@]}"; do
    cp -R "$repo_dir/$entry" "$1/$entry"
  done
}

grade() { # <dir> <check>...
  local out
  out=$("$repo_dir/tests/agents.sh" "$1" 2>&1) || true
  # shellcheck disable=SC2086 # one check name per word
  mutate_checks_failed "$out" $2
}

run_mutant() { # <dir> <check>... <file> <old> <new>
  copy_repo "$1"
  mutate_apply "$1/$3" "$4" "$5" || return
  grade "$1" "$2"
}

run_mutant_jq() { # <dir> <check>... <file> <jq-filter>
  copy_repo "$1"
  jq "$4" "$1/$3" >"$1/$3.new" || return
  mv "$1/$3.new" "$1/$3"
  grade "$1" "$2"
}

# The drop-in and its ordering exist for macOS alone, and the mode checks read
# the host's ls, so the mutants those checks grade run on macOS too.
os_of() { # <checks>
  if [[ " $1" =~ \ (dropin|mode|order)- ]]; then echo 'linux macos'; else echo linux; fi
}

expect_caught() { # <checks> <description> <file> <old> <new>
  mutate_on "$(os_of "$1")" mutant "$2" run_mutant "$1" "$3" "$4" "$5"
}

expect_caught_jq() { # <checks> <description> <file> <jq-filter>
  mutate_on "$(os_of "$1")" mutant "$2" run_mutant_jq "$1" "$3" "$4"
}

overrides() { # <kind>...   the override checks of each kind, on both layers and in both modes
  local kind layer mode
  for kind in "$@"; do
    for layer in local work; do
      for mode in managed settings; do
        printf '%s ' "override-$kind-$layer-$mode"
      done
    done
  done
}

generator=nix/claude-settings.sh

mutate_inputs "${copied[@]}" tests/agents.sh tests/auto-mode.expected.json tests/mutate-agents.sh tests/lib/
mutate_baseline 'the files as committed' "$repo_dir/tests/agents.sh"

expect_caught "common-deny-work $(overrides empty)" 'a profile array replaces the common one' "$generator" \
  'then $a + $b | dedupe' 'then $b'
expect_caught deny-wildcard-warns 'a deny rule that starts with a wildcard gets no warning' "$generator" \
  'select(startswith("Bash(*"))' 'select(startswith("Bash(**"))'
expect_caught_jq 'deny-work-mentions deny-work-no-warning' 'the example work profile names a CLI anywhere, with a leading wildcard' \
  profiles/work.example/claude/settings.work.json '.permissions.deny |= map(sub("^Bash\\("; "Bash(*"))'
expect_caught merge-dedupe 'arrays are concatenated with repeats kept' "$generator" \
  '$a + $b | dedupe' '$a + $b'
expect_caught merge-appends 'arrays are de-duplicated by sorting' "$generator" \
  '$a + $b | dedupe' '$a + $b | unique'
expect_caught 'orca-personal orca-orca-first' "Orca's entries are not written" nix/agents.nix \
  'orca_json=${./orca-hooks.json}' 'orca_json=${pkgs.writeText "no-orca.json" "{}"}'
expect_caught orca-personal "Orca's entries are carried over from the file being replaced" "$generator" \
  '"$hooks_json" "$orca_json")' \
  '"$hooks_json" <(jq --arg unused "$orca_json" '"'"'{hooks: ((.hooks // {}) | map_values(map(select(any(.hooks[]?; (.command // "") | test("agent-hooks/claude-hook"))))))}'"'"' "$home/.claude/settings.json" 2>/dev/null || echo "{}"))'
expect_caught 'herdr-entry-personal herdr-entry-work' "herdr's entry is not written" "$generator" \
  '<(printf '"'"'%s\n'"'"' "$herdr_json") ' '<(printf '"'"'%s\n'"'"' "$herdr_json" | jq '"'"'del(.hooks)'"'"') '
expect_caught 'herdr-entry-personal herdr-entry-work' "herdr's entry names a script outside the home" "$generator" \
  "bash '\$home/.claude/hooks/herdr-agent-state.sh' session" "bash '/.claude/hooks/herdr-agent-state.sh' session"
expect_caught 'herdr-entry-personal herdr-entry-work' "herdr's entry fires on a narrower matcher than herdr's" "$generator" \
  'startup|resume|clear|compact|fork' 'startup|resume'
expect_caught 'herdr-entry-personal herdr-entry-work' "herdr's entry takes another timeout" "$generator" \
  'timeout: 10}' 'timeout: 30}'
expect_caught herdr-first-not-carried "herdr's entry is carried over from the file being replaced" "$generator" \
  '<(printf '"'"'%s\n'"'"' "$herdr_json") ' \
  '<(printf '"'"'%s\n'"'"' "$herdr_json" >/dev/null; jq '"'"'{hooks: {SessionStart: [(.hooks.SessionStart // [])[] | select(any(.hooks[]?; (.command // "") | test("herdr-agent-state")))]}}'"'"' "$home/.claude/settings.json" 2>/dev/null || echo "{}") '
expect_caught orca-first-overwrites 'keys of the file being replaced are kept' "$generator" \
  'layers=("$common_json")' \
  'layers=("$common_json")
[[ ! -f $home/.claude/settings.json ]] || layers=("$home/.claude/settings.json" "$common_json")'
expect_caught merge-deep 'keys only a later layer has are dropped' "$generator" \
  '.[$k] = (if has($k) then merge(.[$k]; $b[$k]; $path + "." + $k) else $b[$k] end)' \
  'if has($k) then .[$k] = merge(.[$k]; $b[$k]; $path + "." + $k) else . end'
expect_caught "$(overrides null string object permissions-null)" 'a layer replaces an array or an object with another type' "$generator" \
  'elif ($a | type) == "array" or ($a | type) == "object" then' 'elif false then'
expect_caught "$(overrides null permissions-null)" 'a layer may set an array or an object to null' "$generator" \
  'elif ($a | type) == "array" or ($a | type) == "object" then' \
  'elif ($b | type) == "null" then $b elif ($a | type) == "array" or ($a | type) == "object" then'
expect_caught "$(overrides string)" 'a layer may replace an array with a string' "$generator" \
  'elif ($a | type) == "array" or ($a | type) == "object" then' \
  'elif ($b | type) == "string" then $b elif ($a | type) == "array" or ($a | type) == "object" then'
expect_caught "$(overrides object)" 'a layer may replace an array with an object' "$generator" \
  'elif ($a | type) == "array" or ($a | type) == "object" then' \
  'elif ($b | type) == "object" then $b elif ($a | type) == "array" or ($a | type) == "object" then'
expect_caught "$(overrides number)" 'a deny entry that is not a string is merged' "$generator" \
  'select(type != "string")] == [] then' 'select(type != "string")] == [] or true then'
expect_caught 'override-unparsable-local-settings override-unparsable-work-settings' \
  'a file that does not parse, followed by another, fails without its name' "$generator" \
  'if ! error=$(jq empty "$layer" 2>&1); then' 'if ! error=$(true); then'
expect_caught 'valid-json-personal valid-json-work dropin-json-personal dropin-json-work' \
  'the file written is not valid JSON' "$generator" \
  'printf '"'"'%s\n'"'"' "$3" >"$tmp"' 'printf '"'"'%s,\n'"'"' "$3" >"$tmp"'
expect_caught 'work-deny-work no-profile-warns no-telemetry-work' 'the work profile is read from the wrong place' "$generator" \
  'work) profile_json=$home/.config/dots-work/claude/settings.work.json ;;' \
  'work) profile_json=$personal_json ;;'
expect_caught 'connectors-off-work connectors-off-no-profile' 'the work side leaves out the base layer' "$generator" \
  'if [[ $profile == work ]]; then' 'if false; then'
expect_caught connectors-on-personal 'the personal side gets the work base layer' "$generator" \
  'if [[ $profile == work ]]; then' 'if true; then'
expect_caught connectors-off-kept 'the work profile can undo the base layer' "$generator" \
  '  layers+=("$work_base_json")' '  layers=("$work_base_json" "${layers[@]}")'
expect_caught_jq 'connectors-off-work connectors-off-no-profile' 'the base layer leaves the claude.ai connectors on' \
  home/.claude/settings.work-base.json 'del(.disableClaudeAiConnectors)'
expect_caught_jq feedback-off-work 'the base layer leaves product feedback on' \
  home/.claude/settings.work-base.json 'del(.["env"].DISABLE_TELEMETRY)'
expect_caught_jq feedback-on-personal 'the personal profile carries a work feedback switch' \
  home/.claude/settings.personal.json '.["env"].DISABLE_BUG_COMMAND = "1"'
expect_caught no-profile-runs 'a missing work profile stops the switch' "$generator" \
  'if [[ -f $profile_json ]]; then' 'if true; then'
expect_caught 'regular-file-linked linked-target-untouched' 'the file is written through a link' "$generator" \
  'mv -fT "$tmp" "$target"' 'cat "$tmp" >"$target"'
expect_caught 'orca-first-diff leak-paths-added leak-paths-removed leak-paths-changed leak-unparsable-named' \
  'no change is printed before the write' "$generator" \
  '[[ ! -e $target ]] || print_changes "$target" "$3"' '[[ ! -e $target ]] || print_changes "$target" "$3" >/dev/null'
expect_caught 'leak-hidden-added leak-hidden-changed' 'the changes show the new value' "$generator" \
  '| "\(.): \($p | render)"' '| "\(.): \($p | render) \($b[$k])"'
expect_caught 'leak-hidden-removed leak-hidden-changed' 'the changes show the old value' "$generator" \
  '| "\(.): \($p | render)"' '| "\(.): \($p | render) \($a[$k])"'
expect_caught leak-paths-added 'an added path is not listed' "$generator" \
  'then "added"' 'then empty'
expect_caught 'leak-paths-removed orca-first-diff' 'a removed path is not listed' "$generator" \
  'then "removed"' 'then empty'
expect_caught leak-paths-changed 'a changed path is not listed' "$generator" \
  'then "changed"' 'then empty'
expect_caught 'leak-paths-added leak-paths-removed leak-paths-changed' 'an unchanged path is listed as changed' "$generator" \
  'elif $a[$k] != $b[$k] then' 'elif true then'
expect_caught 'leak-paths-added leak-paths-removed leak-paths-changed' 'only top-level keys are compared' "$generator" \
  '[paths((type | . != "object" and . != "array") or length == 0)' '[(keys_unsorted[] | [.])'
expect_caught 'leak-unparsable leak-unparsable-named' 'an old file that does not parse is shown' "$generator" \
  'echo "claude-settings: $1: (not valid JSON, so not shown)"' 'cat "$1"'
expect_caught 'leak-unparsable leak-unparsable-named' 'an old file that does not parse stops the switch' "$generator" \
  'if [[ $(jq -s length "$1" 2>/dev/null) != 1 ]]; then' 'if false; then'
expect_caught 'mode-personal mode-work mode-unchanged' 'settings.json is readable by every user' "$generator" \
  'write_file "$home/.claude/settings.json" 600 "$settings"' 'write_file "$home/.claude/settings.json" 644 "$settings"'
expect_caught mode-unchanged 'an unchanged settings.json keeps its old mode' "$generator" \
  '    chmod "$2" "$target"
' ''
expect_caught 'guard-block-sensitive-read-personal guard-block-sensitive-read-work dropin-guard-block-sensitive-read-work' \
  'a guard is left out' nix/agents.nix \
  '        block-sensitive-read
      ];' '      ];'
expect_caught 'guard-block-destructive-db-personal guard-block-sensitive-read-personal' 'the guards fail open' nix/agents.nix \
  '    onFailure = "block";
' ''
expect_caught reply-language-personal 'the reply-language hook is not the built one' nix/agents.nix \
  'command = pkgs.lib.getExe check-reply-language;' 'command = "check-reply-language";'
expect_caught reply-language-personal 'the reply-language checker fails closed' nix/agents.nix \
  'command = pkgs.lib.getExe check-reply-language;' 'command = pkgs.lib.getExe check-reply-language; onFailure = "block";'
expect_caught work-deny-not-personal 'the personal side gets the work profile' nix/agents.nix \
  'personal_json=${../home/.claude/settings.personal.json}' \
  'personal_json=${../profiles/work.example/claude/settings.work.json}'
expect_caught personal-profile-merged 'the personal profile is not merged' nix/agents.nix \
  'personal_json=${../home/.claude/settings.personal.json}' 'personal_json=${pkgs.writeText "empty.json" "{}"}'
expect_caught_jq no-ipv4-settings 'a collector address is in the tracked personal profile' \
  home/.claude/settings.personal.json '.env.OTEL_SERVICE_NAME = ([10, 0, 0, 1] | map(tostring) | join("."))'
expect_caught_jq no-telemetry-personal 'the tracked personal profile turns telemetry on' \
  home/.claude/settings.personal.json '.env.CLAUDE_CODE_ENABLE_TELEMETRY = "1"'
expect_caught_jq no-telemetry-personal 'the tracked personal profile names an exporter endpoint' \
  home/.claude/settings.personal.json '.env.OTEL_EXPORTER_OTLP_LOGS_ENDPOINT = "http://collector.invalid/v1/logs"'
expect_caught_jq no-telemetry-personal 'the tracked personal profile exports prompts' \
  home/.claude/settings.personal.json '.env.OTEL_LOG_USER_PROMPTS = "true"'
expect_caught_jq 'no-telemetry-work no-telemetry-no-profile' 'telemetry is turned on in the common settings' \
  home/.claude/settings.common.json '. + {env: {CLAUDE_CODE_ENABLE_TELEMETRY: "1"}}'
expect_caught_jq 'settings-edit-deny-personal settings-edit-deny-work' 'the agent may edit settings.json' \
  home/.claude/settings.common.json '.permissions.deny -= ["Edit(~/.claude/settings.json)"]'
expect_caught_jq 'tier-soft-deny-personal tier-soft-deny-work tier-auto-mode-text-personal tier-auto-mode-text-work' \
  'the classifier lets an agent edit a hook' \
  home/.claude/settings.common.json '.autoMode.soft_deny |= map(select(startswith("Editing Claude Code'"'"'s hooks: ") | not))'
expect_caught_jq 'bypass-disabled-personal bypass-disabled-work' 'bypass mode stays available' \
  home/.claude/settings.common.json 'del(.permissions.disableBypassPermissionsMode)'
expect_caught_jq 'tier-soft-deny-personal tier-soft-deny-work tier-auto-mode-text-personal tier-auto-mode-text-work' \
  'the classifier lets an agent run sudo or a switch' \
  home/.claude/settings.common.json '.autoMode.soft_deny |= map(select(startswith("Root through sudo: ") | not))'
expect_caught_jq 'tool-credentials-deny-personal tool-credentials-deny-work' 'the sops age key is readable' \
  home/.claude/settings.common.json '.permissions.deny -= ["Read(~/.config/sops/age/**)"]'
expect_caught_jq 'pstack-personal pstack-work pstack-no-profile' 'pstack is not enabled in the common settings' \
  home/.claude/settings.common.json 'del(.enabledPlugins)'
expect_caught_jq 'pstack-personal pstack-work pstack-no-profile' 'the pstack marketplace points elsewhere' \
  home/.claude/settings.common.json '.extraKnownMarketplaces["cursor-plugins"].source.repo = "cursor/other"'
expect_caught_jq 'plugin-auto-update-personal plugin-auto-update-work plugin-auto-update-no-profile' \
  'pstack does not update itself' \
  home/.claude/settings.common.json 'del(.extraKnownMarketplaces["cursor-plugins"].autoUpdate)'
expect_caught_jq 'plugin-auto-update-personal plugin-auto-update-work plugin-auto-update-no-profile' \
  "this repository's plugins do not update themselves" \
  home/.claude/settings.common.json '.extraKnownMarketplaces.dotfiles.autoUpdate = false'
expect_caught_jq 'plugin-auto-update-personal plugin-auto-update-work plugin-auto-update-no-profile' \
  'the plugin update stays off under DISABLE_AUTOUPDATER' \
  home/.claude/settings.common.json 'del(.env.FORCE_AUTOUPDATE_PLUGINS)'
expect_caught_jq unifi-auto-update 'the UniFi plugin does not update itself' \
  home/.claude/settings.personal.json 'del(.extraKnownMarketplaces["unifi-plugins"].autoUpdate)'
expect_caught_jq unifi-personal 'the UniFi plugin is not enabled on the personal side' \
  home/.claude/settings.personal.json 'del(.enabledPlugins)'
expect_caught_jq unifi-personal 'the UniFi marketplace points elsewhere' \
  home/.claude/settings.personal.json '.extraKnownMarketplaces["unifi-plugins"].source.repo = "someone/unifi-mcp"'
expect_caught_jq unifi-not-work 'the UniFi plugin moves to the common settings' \
  home/.claude/settings.common.json '.enabledPlugins["unifi-network@unifi-plugins"] = true'
expect_caught_jq 'homelab-obs-personal japanese-writing-personal japanese-writing-work xcode-personal' 'the dotfiles marketplace points elsewhere' \
  home/.claude/settings.common.json '.extraKnownMarketplaces["dotfiles"].source.repo = "someone/dotfiles"'
expect_caught_jq 'japanese-writing-personal japanese-writing-work' 'japanese-writing is not enabled in the common settings' \
  home/.claude/settings.common.json 'del(.enabledPlugins["japanese-writing@dotfiles"])'
expect_caught_jq japanese-writing-listed 'the marketplace drops japanese-writing' \
  .claude-plugin/marketplace.json '.plugins |= map(select(.name != "japanese-writing"))'
expect_caught_jq homelab-obs-personal 'homelab-obs is not enabled on the personal side' \
  home/.claude/settings.personal.json 'del(.enabledPlugins["homelab-obs@dotfiles"])'
expect_caught_jq homelab-obs-not-work 'homelab-obs moves to the common settings' \
  home/.claude/settings.common.json '.enabledPlugins["homelab-obs@dotfiles"] = true'
expect_caught_jq homelab-obs-listed 'the marketplace drops homelab-obs' \
  .claude-plugin/marketplace.json '.plugins = []'
expect_caught_jq homelab-obs-pinned 'the Loki server floats to latest' \
  plugins/homelab-obs/.claude-plugin/plugin.json '.mcpServers.loki.args[1] = "github.com/incu6us/loki-mcp-server/cmd/loki-mcp-server@latest"'
expect_caught_jq homelab-obs-pinned 'the Loki server is switched to HTTP' \
  plugins/homelab-obs/.claude-plugin/plugin.json '.mcpServers.loki.env.MCP_HTTP_ADDR = "127.0.0.1:8080"'
expect_caught_jq homelab-obs-pinned 'the Prometheus server is unpinned' \
  plugins/homelab-obs/.claude-plugin/plugin.json '.mcpServers.prometheus.args[-1] = "prometheus-mcp-server"'
expect_caught_jq homelab-obs-pinned 'the Loki URL gets a tracked default' \
  plugins/homelab-obs/.claude-plugin/plugin.json '.userConfig.loki_url.default = "http://loki.invalid:3100"'
expect_caught_jq homelab-obs-pinned 'a third server is added' \
  plugins/homelab-obs/.claude-plugin/plugin.json '.mcpServers.grafana = {command: "mcp-grafana"}'
expect_caught_jq xcode-personal 'xcode is not enabled on the personal side' \
  home/.claude/settings.personal.json 'del(.enabledPlugins["xcode@dotfiles"])'
expect_caught_jq xcode-not-work 'xcode moves to the common settings' \
  home/.claude/settings.common.json '.enabledPlugins["xcode@dotfiles"] = true'
expect_caught_jq xcode-listed 'the marketplace drops xcode' \
  .claude-plugin/marketplace.json '.plugins |= map(select(.name != "xcode"))'
expect_caught_jq xcode-server 'the xcode server is swapped for a third-party one' \
  plugins/xcode/.claude-plugin/plugin.json '.mcpServers.xcode = {command: "npx", args: ["-y", "xcodebuildmcp@latest", "mcp"]}'
expect_caught_jq no-ipv4-settings 'an obs-01 address is committed to the plugin' \
  plugins/homelab-obs/.claude-plugin/plugin.json '.mcpServers.loki.env.LOKI_URL = "http://10.0.0.60:3100"'
expect_caught_jq no-tracked-plugin-configs 'the UniFi options are committed to the personal settings' \
  home/.claude/settings.personal.json '.pluginConfigs = {"unifi-network@unifi-plugins": {options: {host: "unifi.invalid"}}}'
expect_caught_jq no-telemetry-work 'the work profile carries the exporter shape' \
  profiles/work.example/claude/settings.work.json '.env.OTEL_METRICS_EXPORTER = "otlp"'
expect_caught_jq env-strings-personal 'an env value is not a string' \
  home/.claude/settings.personal.json '.env.OTEL_METRICS_INCLUDE_SESSION_ID = false'
expect_caught 'telemetry-local leak-file' 'the local file is not read' "$generator" \
  'if [[ $profile == personal && -f $local_json ]]; then' 'if [[ $profile == personal && -f $local_json.off ]]; then'
expect_caught local-not-work 'the work side reads the local file' "$generator" \
  'if [[ $profile == personal && -f $local_json ]]; then' 'if [[ -f $local_json ]]; then'
expect_caught activation-work-mac 'work-mac activates the personal profile' hosts/work-mac.nix \
  'profile = "work";' 'profile = "personal";'
expect_caught 'activation-personal-mac activation-work-mac activation-wsl' 'no activation writes settings.json' nix/agents-home.nix \
  'home.activation.claudeSettings =' 'home.activation.claudeSettingsOff ='
expect_caught 'order-personal-mac order-work-mac' 'the drop-in is written after home-manager has written settings.json' nix/darwin.nix \
  'system.activationScripts.extraActivation.text = '"''" \
  'system.activationScripts.postActivation.text = pkgs.lib.mkAfter '"''"
expect_caught 'order-needs-dropin order-needs-guards' 'settings.json is written whatever the drop-in holds' "$generator" \
  'if [[ -n $dropin ]] && ! jq' 'if false && ! jq'
expect_caught order-needs-guards 'settings.json waits for the drop-in but not for its guards' "$generator" \
  "'[\$g[0].hooks.PreToolUse[].hooks[]] - [.hooks.PreToolUse[]?.hooks[]?] == []'" "'true'"
expect_caught order-after-dropin 'settings.json is refused even after the drop-in holds the guards' "$generator" \
  "'[\$g[0].hooks.PreToolUse[].hooks[]] - [.hooks.PreToolUse[]?.hooks[]?] == []'" "'false'"
expect_caught 'activation-personal-mac activation-work-mac' "home-manager on macOS does not wait for the drop-in" nix/agents-home.nix \
  'lib.optionalString (managedSettings != null)' 'lib.optionalString false'
expect_caught activation-wsl 'wsl is given a drop-in' flake.nix \
  'managedSettings = null;' 'managedSettings = "/etc/claude-code/managed-settings.d/50-dotfiles.json";'
expect_caught dropin-deny-work "the drop-in leaves out the profile's deny rules" "$generator" \
  'managed=$(merge_layers "${layers[@]}" |' 'managed=$(merge_layers "$common_json" |'
expect_caught 'dropin-only-guards-personal dropin-only-guards-work' 'the drop-in carries the checker too' "$generator" \
  'managed=$(merge_layers "${layers[@]}" | jq --slurpfile g "$guard_hooks_json"' \
  'managed=$(merge_layers "${layers[@]}" | jq --slurpfile g "$hooks_json"'
expect_caught 'dropin-keys-personal dropin-keys-work' 'the drop-in carries every profile key' "$generator" \
  "'{hooks: \$g[0].hooks, permissions: {deny: (.permissions.deny // [])}}'" "'. + {hooks: \$g[0].hooks}'"
expect_caught 'dropin-mode-personal dropin-mode-work' 'the drop-in is readable by its owner alone' "$generator" \
  'write_file "$dropin" 644 "$managed"' 'write_file "$dropin" 600 "$managed"'
expect_caught dropin-unwritable-fails 'a drop-in that cannot be written lets the switch go on' "$generator" \
  'write_file "$dropin" 644 "$managed"' 'write_file "$dropin" 644 "$managed" || true'
expect_caught 'status-line-personal status-line-work' 'the status line runs through npx' nix/agents.nix \
  'command = pkgs.lib.getExe claude-statusline;' 'command = "npx -y ccstatusline@latest";'
expect_caught 'status-line-personal status-line-work' 'the status line finds git on PATH, so a GUI launch draws no branch' nix/agents.nix \
  '      pkgs.git
      pkgs.coreutils' '      pkgs.coreutils'
expect_caught 'status-line-personal status-line-work' 'settings.json names no status line' nix/agents.nix \
  '  settingsHooks.statusLine = {' '  settingsHooks.statusLineOff = {'
expect_caught 'status-line-personal status-line-work' 'the status line ignores the terminal width' home/.claude/statusline/statusline.sh \
  '--argjson cols "$cols"' '--argjson cols 200'
expect_caught 'status-line-personal status-line-work' 'the status line leaves no margin at the right edge' home/.claude/statusline/statusline.jq \
  '($cols - 4) as $max' '$cols as $max'
expect_caught 'status-line-personal status-line-work' 'the status line takes its narrowest variant whatever the width' home/.claude/statusline/statusline.jq \
  'def fit($max): (map(select(width <= $max)) | first) // last;' 'def fit($max): last;'
expect_caught 'status-line-personal status-line-work' 'the status line takes its widest variant whatever the width' home/.claude/statusline/statusline.jq \
  'def fit($max): (map(select(width <= $max)) | first) // last;' 'def fit($max): first;'
expect_caught 'status-line-personal status-line-work' 'the status line counts colour codes as columns' home/.claude/statusline/statusline.jq \
  'def width: plain | units' 'def width: units'
expect_caught status-line-fits 'the status line counts wide characters as one column' home/.claude/statusline/statusline.jq \
  '$c <= .[1]) then 2' '$c <= .[1]) then 1'
expect_caught 'status-line-personal status-line-work' 'the status line never cuts a long branch' home/.claude/statusline/statusline.jq \
  'build($d; $w; $g.branch | clip($room); $c; $p)' 'build($d; $w; $g.branch; $c; $p)'
expect_caught status-line-worktree 'the status line never shortens the directory' home/.claude/statusline/statusline.jq \
  'variant($base; $wt; $counts; ""), variant($base; ""; $counts; ""), ' ''
expect_caught 'status-line-personal status-line-work' 'the status line puts the git branch on line two' home/.claude/statusline/statusline.jq \
  'line1($max) + "\n" + line2($max)' 'line2($max) + "\n" + line1($max)'
expect_caught status-line-resets-90 'the status line drops the reset times before the cache'"'"'s time left' home/.claude/statusline/statusline.jq \
  'full(6; 5; 5; true; $cache_icon; false), ' ''
expect_caught status-line-counts 'the status line never counts untracked files' home/.claude/statusline/statusline.jq \
  'startswith("? ")' 'startswith("?? ")'
expect_caught status-line-counts 'the status line never counts conflicts' home/.claude/statusline/statusline.jq \
  'startswith("u ")' 'startswith("U ")'
expect_caught status-line-counts 'the status line draws behind as ahead' home/.claude/statusline/statusline.jq \
  '"⇣\($g.ab[1])"' '"⇡\($g.ab[1])"'
expect_caught status-line-pr-state 'the status line drops the review state' home/.claude/statusline/statusline.jq \
  '[$pr.review_state // "" | clean] // "")' '[""] // "")'
expect_caught status-line-cold 'the status line draws an expired cache as warm' home/.claude/statusline/statusline.jq \
  '($expiry == null or $expiry > $now)' '($expiry == null or true)'
expect_caught status-line-clean 'the status line passes escapes from the session through' home/.claude/statusline/statusline.jq \
  'map(if . < 32 or (. >= 127 and . < 160) then 63 else . end)' 'map(.)'
expect_caught status-line-no-locks 'the status line lets git status rewrite the index' home/.claude/statusline/statusline.sh \
  'git -C "$dir" --no-optional-locks status' 'git -C "$dir" status'
expect_caught status-line-cache-dirs 'the status line keys the cache by session alone' home/.claude/statusline/statusline.sh \
  'key=$(printf '"'"'%s'"'"' "$dir" | cksum | cut -d '"'"' '"'"' -f 1)' 'key=0'
expect_caught status-line-cache-age 'the status line keeps the cache forever' home/.claude/statusline/statusline.sh \
  'age >= 0 && age < 5' 'age >= 0 && age < 999999999'
expect_caught status-line-cache-age 'the status line trusts a cache dated in the future' home/.claude/statusline/statusline.sh \
  'age >= 0 && age < 5' 'age < 5'
expect_caught status-line-cache-age 'the status line leaves a world-readable cache' home/.claude/statusline/statusline.sh \
  'mv -fT "$tmp" "$cache"' 'chmod 644 "$tmp" && mv -fT "$tmp" "$cache"'
expect_caught status-line-cache-xdg 'the status line uses a cache directory it cannot write' home/.claude/statusline/statusline.sh \
  '[[ -n $candidate && -d $candidate && -w $candidate ]]' '[[ -n $candidate ]]'
expect_caught status-line-odd-dir 'the status line reads the directory as tab-separated text' home/.claude/statusline/statusline.sh \
  '"" | tostring), "\u0000",' '"" | tostring | [.] | @tsv), "\u0000",'
expect_caught status-line-big 'the status line passes the git status as an argument' home/.claude/statusline/statusline.sh \
  '--rawfile git "$1"' '--arg git "$(<"$1")"'
expect_caught status-line-types 'the status line indexes a field of another type' home/.claude/statusline/statusline.jq \
  '((.effort | obj).level as $e' '(.effort.level as $e'
expect_caught status-line-types 'the status line indexes input that is not an object' home/.claude/statusline/statusline.jq \
  'obj | ($cols - 4) as $max' '($cols - 4) as $max'
expect_caught status-line-fits 'the status line counts an emoji with U+FE0F as one column' home/.claude/statusline/statusline.jq \
  'if length > 1 and .[1] == 65039 and (.[0] | cell) == 1 then 2 else' 'if false then 2 else'
expect_caught status-line-cache-blocked 'the status line moves the status into a directory at the cache'"'"'s path' home/.claude/statusline/statusline.sh \
  'if mv -fT "$tmp" "$cache" 2>/dev/null; then' 'if mv -f "$tmp" "$cache" 2>/dev/null; then'
expect_caught status-line-cache-sweep 'the status line removes files another render may be reading' home/.claude/statusline/statusline.sh \
  '((now - $(stat -c %Y "$old" 2>/dev/null || echo "$now") >= 10))' 'true'
expect_caught status-line-cache-sweep 'the status line never removes other sessions'"'"' old files' home/.claude/statusline/statusline.sh \
  '      find "$cache_dir" -maxdepth 1 -name '"'"'claude-statusline-*'"'"' -user "$(id -u)" -mmin +1440 -delete 2>/dev/null || true
' ''
expect_caught status-line-cache-xdg 'the status line uses a cache directory it cannot write' home/.claude/statusline/statusline.sh \
  '[[ -n $candidate && -d $candidate && -w $candidate ]]' '[[ -n $candidate && -d $candidate ]]'
expect_caught status-line-cold 'the status line draws a warm cache with no expiry as cold' home/.claude/statusline/statusline.jq \
  '($expiry == null or $expiry > $now)' '($expiry != null and $expiry > $now)'
expect_caught status-line-clean 'the status line passes escapes in the model name through' home/.claude/statusline/statusline.jq \
  '$m.display_name // $m.id // "?" | clean) as $name' '$m.display_name // $m.id // "?") as $name'
expect_caught status-line-cache-lock 'the status line runs git while another render holds the lock' home/.claude/statusline/statusline.sh \
  'elif mkdir "$lock" 2>/dev/null; then' 'elif true; then'
expect_caught status-line-cache-lock 'the status line never takes over a stale lock' home/.claude/statusline/statusline.sh \
  '      rmdir "$lock" 2>/dev/null || true
' '      true
'
expect_caught status-line-cancel 'the status line throws a finished status away when cancelled' home/.claude/statusline/statusline.sh \
  'trap '"'"'cancelled=1'"'"' TERM INT HUP' 'trap '"'"'exit 143'"'"' TERM INT HUP'
expect_caught 'status-line-colours-personal status-line-colours-work' 'the status line draws in the 256-colour palette' home/.claude/statusline/statusline.jq \
  'def fg($r; $g; $b): "\u001b[38;2;' 'def fg($r; $g; $b): "\u001b[38;5;'
expect_caught 'links-personal-mac links-work-mac links-wsl' 'an entry of ~/.claude is not linked' nix/agents-home.nix \
  '    "statusline.sh"
' ''
expect_caught links-work-mac "work-mac links the personal profile's skills" nix/agents-home.nix \
  'lib.genAttrs (skillsOf host.profile) (_: host.profile)' 'lib.genAttrs (skillsOf "personal") (_: "personal")'
expect_caught 'links-own-personal-mac links-own-work-mac links-own-wsl' 'an entry the repository lacks is linked' nix/agents-home.nix \
  'lib.filter (entry: builtins.pathExists (claudeSource + "/${entry}"))' 'lib.filter (entry: true)'
expect_caught links-clash 'a skill in common and a profile evaluates' nix/agents-home.nix \
  'lib.throwIf (clashes != [ ])' 'lib.throwIf false'
expect_caught links-wsl 'drop portable skills from shared discovery' nix/agents-home.nix \
  '// links ".agents" portable' ''
expect_caught links-personal-mac 'export Claude common skills' nix/agents-home.nix \
  'links ".agents" portable' 'links ".agents" (claude // portable)'
expect_caught links-work-mac 'claim a runtime parent' nix/agents-home.nix \
  '// links ".agents" portable' '// links ".agents" portable // { ".codex".source = linkHome "agents"; }'
expect_caught links-wsl 'add a native skill alias' nix/agents-home.nix \
  '// links ".agents" portable' '// links ".agents" portable // links ".gemini/config" portable'
expect_caught links-portable-clash 'remove portable collision guard' nix/agents-home.nix \
  'lib.throwIf (portableClashes != [ ])' 'lib.throwIf false'
expect_caught links-own-work-mac 'redirect Codex to a private Claude rule' nix/agents-home.nix \
  '(_: {
            source = linkHome ".claude/rules/verification.md";' \
  '(target: {
            source = linkHome (if target == ".codex/AGENTS.md" then ".claude/rules/only-what-is-needed.md" else ".claude/rules/verification.md");'
expect_caught links-own-personal-mac 'drop Codex global instructions' nix/agents-home.nix \
  '".codex/AGENTS.md" ' ''
expect_caught links-own-wsl 'drop Antigravity global instructions' nix/agents-home.nix \
  ' ".gemini/config/AGENTS.md"' ''
expect_caught_jq orca-copy "the copy of Orca's entries loses one" nix/orca-hooks.json 'del(.hooks.PostCompact)'
expect_caught_jq work-example-rules 'the work example adds no rule of its own' \
  profiles/work.example/claude/settings.work.json '.permissions.deny = []'

expect_caught agent-signing-env 'the generator ignores the layer the activation names' "$generator" \
  'if [[ -n ${DOTFILES_AGENT_SIGNING_JSON-} ]]; then' 'if false; then'
expect_caught_jq agent-signing-env-off 'the personal profile carries the agent environment for every personal host' \
  home/.claude/settings.personal.json '.["env"].GIT_CONFIG_COUNT = "1"'
expect_caught 'activation-work-mac activation-wsl' 'every host gets the agent signing environment' \
  nix/agents-home.nix '${lib.optionalString (host ? agentSigningKey) "env DOTFILES_AGENT_SIGNING_JSON=${../home/.claude/settings.agent-signing.json} "}' \
  'env DOTFILES_AGENT_SIGNING_JSON=${../home/.claude/settings.agent-signing.json} '
expect_caught activation-personal-mac 'personal-mac gets no agent signing environment' \
  nix/agents-home.nix '${lib.optionalString (host ? agentSigningKey) "env DOTFILES_AGENT_SIGNING_JSON=${../home/.claude/settings.agent-signing.json} "}' ''

mutate_finish
