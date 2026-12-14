#!/usr/bin/env bash
# Links the widget into the Omarchy shell and puts it on the bar.
# Re-running it is safe. Pulling the repo updates the widget in place.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
plugin="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins/jcontonio.unifi"
bin="$HOME/.local/bin/omarchy-unifi"

if [ -e "$plugin" ] && [ ! -L "$plugin" ]; then
  echo "$plugin exists and isn't a link to this repo. Move it away and run this again." >&2
  exit 1
fi

mkdir -p "${plugin%/*}" "${bin%/*}"
ln -sfn "$repo/jcontonio.unifi" "$plugin"
ln -sfn "$repo/jcontonio.unifi/bin/omarchy-unifi" "$bin"

# Start UniFi Endpoint, from the app launcher and from sign-in links, as a
# normal scaled window without a tray icon.
system_entry=/usr/share/applications/unifi-endpoint.desktop
user_entry="${XDG_DATA_HOME:-$HOME/.local/share}/applications/unifi-endpoint.desktop"
if [ -f "$system_entry" ]; then
  mkdir -p "${user_entry%/*}"
  sed "s|^Exec=.*|Exec=$bin app %u|" "$system_entry" >"$user_entry"
  update-desktop-database -q "${user_entry%/*}" 2>/dev/null || true
else
  echo "UniFi Endpoint isn't installed yet; run this again after installing it to set up its launcher." >&2
fi

# The shell picks up a new plugin folder a moment after it appears.
for _ in $(seq 20); do
  omarchy plugin list 2>/dev/null | grep -q '^jcontonio\.unifi ' && break
  sleep 0.5
done
omarchy bar put jcontonio.unifi --section right

echo
echo "The UniFi widget is on the bar."
echo "Next, import the VPN: omarchy-unifi setup-vpn"
