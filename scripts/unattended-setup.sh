#!/usr/bin/env bash
# Make personal-mac the unattended host Orca Mobile reaches over Tailscale
# (docs/design.md "Unattended host", ADR 0010). Run it by hand at the desk,
# after the bootstrap: it brings the node onto the tailnet with Tailscale SSH
# (sudo, then a sign-in in the browser), installs Orca's server as a
# LaunchAgent, and prints what is left for a person to do. A step already done
# is skipped, so a second run changes nothing.
# Usage: scripts/unattended-setup.sh
# Exit:  0 done (the person-only steps it prints may remain); 1 a step failed
#        or this is not the host it is for.
set -uo pipefail

tailscale=/run/current-system/sw/bin/tailscale
orca_app=/Applications/Orca.app
orca=$orca_app/Contents/Resources/bin/orca
# The port the phone dials. Without one, `orca serve` moves off 6768 when it
# is taken, and a paired phone would dial the old port.
orca_port=6768
# The LaunchAgent keeps the PATH it is installed under. These are links that
# every switch repoints, never store paths a garbage collection removes;
# /usr/local/bin holds op (programs._1password), after the Nix directories so
# it shadows none of them.
service_path=/etc/profiles/per-user/$USER/bin:/run/current-system/sw/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin

say() { echo "unattended-setup: $*"; }
die() {
  echo "unattended-setup: $*" >&2
  exit 1
}

# <key path> read from JSON on stdin, empty when it is missing.
json_field() { plutil -extract "$1" raw -o - - 2>/dev/null; }

[[ $(uname -s) == Darwin ]] || die "this is for personal-mac, a Mac"
[[ -d $orca_app ]] || die "$orca_app is missing; the switch installs it (run 'just switch')"
[[ -x $tailscale ]] || die "$tailscale is missing; is this personal-mac, switched with 'tailscale = true;'?"

# 1. Tailscale: the node on the tailnet, as a Tailscale SSH server.
backend=$("$tailscale" status --json 2>/dev/null | json_field BackendState)
if [[ $backend == Running ]]; then
  say "tailscale: already up, skipped"
else
  say "tailscale: state '${backend:-unknown}'; bringing it up (sign in in the browser when asked)"
  sudo "$tailscale" up --ssh || die "tailscale up --ssh failed"
fi
status=$("$tailscale" status --json 2>/dev/null)
tailnet_ip=$(json_field Self.TailscaleIPs.0 <<<"$status")
[[ -n $tailnet_ip ]] || die "tailscale reports no address for this node"
key_expiry=$(json_field Self.KeyExpiry <<<"$status")

# 2. Orca's server as a LaunchAgent, independent of the desktop app. Skipped
# only when the unit in place equals the one it would write and the server
# runs; otherwise installed again, so a changed port, PATH or Orca build takes
# effect, a unit launchd never loaded is loaded, and a supervisor that gave up
# starts over (a reinstall clears its give-up).
install_args=(serve service install --command "$orca" --port "$orca_port")
if ! planned=$(PATH=$service_path "$orca" "${install_args[@]}" --dry-run); then
  die "orca serve service install --dry-run failed"
fi
service=$(PATH=$service_path "$orca" serve service status --json 2>/dev/null)
unit=$(json_field result.unitPath <<<"$service")
# The dry run prints "Would write <path>:" and a blank line before the unit.
current=false
[[ $(json_field result.installed <<<"$service") == true && -r $unit ]] &&
  [[ $(tail -n +3 <<<"$planned") == "$(cat "$unit")" ]] &&
  [[ $(json_field result.verdict <<<"$service") == live ]] &&
  [[ -z $(json_field result.gaveUp <<<"$service") ]] &&
  current=true
if [[ $current == true ]]; then
  say "orca service: installed as planned and running, skipped"
else
  say "orca service: installing on port $orca_port"
  PATH=$service_path "$orca" "${install_args[@]}" || die "orca serve service install failed"
fi

# 3. Sleep: nix-darwin's power.sleep.computer sets it on each switch. A laptop
# lists each power source (Battery Power, AC Power) with its own sleep line.
sleep_minutes=$(pmset -g custom 2>/dev/null | awk '$1 == "sleep" && $2 != 0 { print $2; exit }')
if [[ -n $sleep_minutes ]]; then
  say "warning: the Mac sleeps after $sleep_minutes minutes on at least one power source; run 'just switch'"
fi

# 4. What only a person can do.
say "left for you:"
if [[ -n $key_expiry ]]; then
  echo "  - Disable key expiry for this device in Tailscale's admin console (it expires $key_expiry)."
fi
echo "  - On the phone: install Tailscale and sign in to the same tailnet."
echo "  - Pair Orca Mobile with the QR code from:"
echo "      $orca pair --mobile --address $tailnet_ip"
