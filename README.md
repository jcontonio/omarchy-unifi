# omarchy-unifi

An [Omarchy](https://omarchy.org) bar widget that turns your UniFi VPN on and off and mounts, opens and unmounts your UNAS drives. You don't need [Ubiquiti](https://ui.com)'s UniFi Endpoint app running for daily use, so its tray icon and window stay out of the way.

- Left-click the shield in the bar to open the panel: a VPN switch, your drives, and buttons to mount them all or add them to Folio.
- Right-click the shield to turn the VPN on or off.
- Click a mounted drive to open it in your file manager, or an unmounted one to mount it.

<img src="docs/panel.png" alt="The widget's panel: a VPN switch showing VPN connected, four UNAS drives with mount and unmount buttons, and an Open UniFi Endpoint button" width="380">

This project isn't affiliated with Ubiquiti. UniFi Endpoint is Ubiquiti's proprietary software. This repo doesn't include it: step 1 builds a package from Ubiquiti's own download.

## Contents

- [Quick setup](#quick-setup)
- [How it works](#how-it-works)
- [Requirements](#requirements)
- [1. Install UniFi Endpoint](#1-install-unifi-endpoint)
- [2. Install the widget](#2-install-the-widget)
- [3. Sign in and mount the drives once](#3-sign-in-and-mount-the-drives-once)
- [4. Move the VPN to NetworkManager](#4-move-the-vpn-to-networkmanager)
- [5. Add the drives to Folio](#5-add-the-drives-to-folio)
- [Command line](#command-line)
- [Demo mode](#demo-mode)
- [Troubleshooting](#troubleshooting)
- [Uninstall](#uninstall)
- [License](#license)

## Quick setup

1. Create the `PKGBUILD` and `unifi-endpoint.install` files from [step 1](#1-install-unifi-endpoint) in an empty folder, then build and install UniFi Endpoint from that folder:

   ```
   makepkg -si
   systemctl --user enable --now UniFi-Endpoint-Daemon.socket
   ```

2. Install the widget:

   ```
   git clone https://github.com/jcontonio/omarchy-unifi.git
   cd omarchy-unifi
   ./install.sh
   ```

3. Open UniFi Endpoint from the app launcher, then open your UniFi invitation link in Chrome to sign in. In the app, connect the VPN and turn on automount for your UNAS.
4. With the app's VPN still connected, move the VPN to NetworkManager, then quit the app:

   ```
   omarchy-unifi setup-vpn
   pkill -f /usr/lib/UniFi-Endpoint/UIDSTD.Avalonia
   ```

5. Turn the VPN on from the shield in the bar. To add your drives to Folio's sidebar, run `omarchy-unifi folio`.

## How it works

UniFi Endpoint is still needed once per machine. It signs you in, creates this machine's WireGuard config, and mounts your UNAS shares with a saved password. The widget then takes over:

- `omarchy-unifi setup-vpn` imports the app's WireGuard config into NetworkManager as a connection named `unifi`, and the widget's switch turns it on and off with `nmcli`.
- The drives are SMB shares mounted through gvfs. The widget remembers every UNAS share it has seen mounted and mounts it again with `gio`, using the password gvfs saved.

## Requirements

- Omarchy on x86_64, with NetworkManager and systemd-resolved
- A UniFi gateway with VPN set up for UniFi Endpoint, and a UniFi UNAS for the drives
- Chrome, or another browser that hands custom links to the system, for the one-time sign-in

Tested with Omarchy 4.6.1 and UniFi Endpoint 1.1.7.

## 1. Install UniFi Endpoint

Ubiquiti only ships a .deb for Linux. These steps build a pacman package straight from that .deb, so nothing comes from the AUR. The package contains Ubiquiti's files unchanged, plus Arch package names for the dependencies.

In an empty folder of your choice, create these two files.

`PKGBUILD`:

```bash
pkgname=unifi-endpoint
pkgver=1.1.7
_debrel=28
pkgrel=1
pkgdesc='UniFi Endpoint (VPN, WiFi auth, drive access), repackaged from the official Ubiquiti .deb'
arch=('x86_64')
url='https://www.ui.com/download/app/endpoint-desktop'
license=('LicenseRef-Ubiquiti-EULA')
depends=(
  'gcc-libs' 'glibc' 'icu' 'krb5' 'openssl' 'zlib'
  'fontconfig' 'libglvnd' 'libx11' 'libice' 'libsm' 'libxcursor' 'libxi' 'libxrandr' 'gtk3'
  'glib2' 'libnotify' 'libsecret' 'polkit' 'xdg-utils' 'ca-certificates'
  'networkmanager' 'wireguard-tools' 'systemd-resolvconf' 'iproute2'
  'gvfs' 'gvfs-smb'
)
optdepends=(
  'gnome-keyring: Secret Service credential storage'
  'wpa_supplicant: WiFi and wired 802.1X authentication'
)
backup=(
  'etc/NetworkManager/conf.d/90-unifi-endpoint-unmanaged-vpn.conf'
  'etc/apparmor.d/local/wg-quick'
  'etc/polkit-1/rules.d/50-unifi-endpoint.rules'
)
# Self-contained .NET single-file binaries: stripping corrupts the appended bundle.
options=('!strip' '!debug')
install=unifi-endpoint.install
source=("unifi-endpoint_${pkgver}-${_debrel}_amd64.deb::https://fw-download.ubnt.com/data/unifi-endpoint-desktop-app-deb/55c2-linux-1.1.7-28-54b0e439-ddb5-41be-9e6f-56739775cdd9.deb")
noextract=("unifi-endpoint_${pkgver}-${_debrel}_amd64.deb")
sha256sums=('996cd570c30dc3ec95203eef0bc85ef7683b999ade3e55cadc3ddbed75ae59ad')

package() {
  bsdtar -xf "unifi-endpoint_${pkgver}-${_debrel}_amd64.deb" -O data.tar.zst |
    bsdtar -xf - -C "$pkgdir" --no-same-owner

  # Match Arch's polkit rules.d ownership (root:polkitd 750) so pacman doesn't warn.
  chmod 750 "$pkgdir/etc/polkit-1/rules.d"
  chgrp 102 "$pkgdir/etc/polkit-1/rules.d"
}
```

`unifi-endpoint.install`, which keeps the parts of the .deb's own install scripts that matter on Arch:

```bash
_reload() {
  systemctl reload polkit 2>/dev/null || true
  systemctl reload NetworkManager 2>/dev/null || true
}

_teardown() {
  if [ -f /run/UniFi-Endpoint/wg/ui-vpn.conf ]; then
    wg-quick down /run/UniFi-Endpoint/wg/ui-vpn.conf 2>/dev/null || true
  elif ip link show ui-vpn >/dev/null 2>&1; then
    ip link delete dev ui-vpn 2>/dev/null || true
  fi
  rm -f /run/UniFi-Endpoint/wg/ui-vpn.conf

  local pid exe
  pid=$(cat /run/UniFi-Endpoint/utunnel.pid 2>/dev/null) || return 0
  case "$pid" in ''|*[!0-9]*) return 0 ;; esac
  exe=$(readlink -f "/proc/$pid/exe" 2>/dev/null) || return 0
  [ "$exe" = /usr/lib/UniFi-Endpoint/utunnel ] && kill -TERM "$pid" 2>/dev/null || true
}

post_install() {
  getent group unifi-endpoint >/dev/null || groupadd --system unifi-endpoint
  _reload
  echo 'Enable the daemon socket for your user:'
  echo '  systemctl --user enable --now UniFi-Endpoint-Daemon.socket'
}

pre_upgrade() {
  _teardown
}

post_upgrade() {
  getent group unifi-endpoint >/dev/null || groupadd --system unifi-endpoint
  _reload
  echo 'Restart UniFi Endpoint to use the new version.'
}

pre_remove() {
  _teardown
}

post_remove() {
  # Keyfiles the helper wrote can hold WiFi/802.1X secrets.
  rm -f /etc/NetworkManager/system-connections/UniFi-Endpoint-WiredAuth-*.nmconnection \
        /etc/NetworkManager/system-connections/UniFi-Endpoint-Wifi-*.nmconnection
  rm -rf /run/UniFi-Endpoint /etc/pki/unifi-endpoint
  nmcli connection reload 2>/dev/null || true
  getent group unifi-endpoint >/dev/null && groupdel unifi-endpoint || true
  _reload
}
```

### Check the download link

Ubiquiti's update API redirects to the current Linux .deb. The URL it prints must match `source` in the PKGBUILD:

```
curl -sI 'https://fw-update.ui.com/api/v2/firmware-latest/data?filter=eq~~product~~unifi-endpoint-desktop-app-deb&filter=eq~~platform~~linux&filter=eq~~channel~~release' | grep -i '^location'
```

If it prints a newer version, update `pkgver`, `_debrel`, the `source` URL, and `sha256sums` (`curl -sL <url> | sha256sum`).

### Build and install

From that folder:

```
makepkg -si
systemctl --user enable --now UniFi-Endpoint-Daemon.socket
```

`systemd-resolvconf` replaces `openresolv` if you have it. If pacman asks to remove anything else, stop and check why.

## 2. Install the widget

```
git clone https://github.com/jcontonio/omarchy-unifi.git
cd omarchy-unifi
./install.sh
```

Keep the clone where it is: `install.sh` links to it, so a `git pull` updates the widget. It does three things:

- Links the `jcontonio.unifi` plugin into `~/.config/omarchy/plugins/` and puts the widget on the right side of the bar.
- Links the `omarchy-unifi` command into `~/.local/bin/`.
- Writes `~/.local/share/applications/unifi-endpoint.desktop`, so the app launcher and sign-in links start UniFi Endpoint through `omarchy-unifi app`.

If you install UniFi Endpoint after the widget, run `./install.sh` again so it writes the launcher entry.

`omarchy-unifi app` works around two problems with the app on Omarchy:

- When a system tray is present, UniFi Endpoint makes its main window a tray popup that hides as soon as it loses focus. It checks for the tray by running `busctl`, so `omarchy-unifi app` puts a `busctl` wrapper (`bin/no-tray/busctl`) first on the app's PATH that fails that one check. The app then runs as a normal window and shows no tray icon.
- The app runs through XWayland, which Omarchy draws at 1x, so it's tiny on a scaled screen. `omarchy-unifi app` sets `AVALONIA_GLOBAL_SCALE_FACTOR` to your largest monitor scale. Set that variable yourself to override it.

To float and center the app's window instead of tiling it, add this to `~/.config/hypr/windows.lua`:

```lua
o.window("^UIDSTD\\.Avalonia$", { float = true, center = true })
```

## 3. Sign in and mount the drives once

1. Open UniFi Endpoint from the app launcher. If a copy started before `install.sh` is still running, quit it first with `pkill -f /usr/lib/UniFi-Endpoint/UIDSTD.Avalonia`. Opening the app again only brings back the running copy.
2. Open the link from your UniFi invitation email in Chrome and click the button on the page. Firefox doesn't pass the sign-in link to the app.
3. In the app, connect the VPN once (this creates the machine's WireGuard config), and turn on automount for your UNAS so it mounts the shares.

The drives the app mounted show up in the widget right away. The widget remembers them in `~/.local/state/omarchy-unifi/shares`.

## 4. Move the VPN to NetworkManager

With the VPN still connected in UniFi Endpoint, run this in a terminal:

```
omarchy-unifi setup-vpn
```

It copies the app's WireGuard config as root (the private key is never printed) and imports it into NetworkManager as a connection named `unifi` that never connects on its own. For a full-tunnel VPN, it changes the allowed IPs from wg-quick's `0.0.0.0/1, 128.0.0.0/1` split to `0.0.0.0/0`, so NetworkManager routes the tunnel's own traffic correctly.

Then quit UniFi Endpoint, which also disconnects its VPN, and use the widget's switch from now on. The widget won't connect while the app's VPN is up, because two tunnels would fight over the same routes.

## 5. Add the drives to Folio

Click the folder button next to "UNAS drives" in the widget, or run:

```
omarchy-unifi folio
```

This adds a bookmark for each remembered drive to Folio's sidebar (`~/.config/folio/bookmarks.json`), pointing at the drive's folder under `/run/user/<uid>/gvfs/`. Reopen Folio to see them. A bookmark only opens while its drive is mounted. Folio hides bookmarks whose folder doesn't exist when it starts, so after a reboot they come back once you mount the drives and reopen Folio.

Folio hangs on startup while a mounted drive's server is unreachable, for example when the VPN drops while you're away from home ([omacom/folio#551](https://github.com/omacom/folio/issues/551)). Turn the VPN back on, or unmount the drives from the widget, and Folio opens.

## Command line

```
omarchy-unifi status              # VPN and drive state as JSON
omarchy-unifi vpn up|down
omarchy-unifi mount-all
omarchy-unifi mount|unmount|open <uri>
omarchy-unifi folio
omarchy-unifi app                 # open UniFi Endpoint as a normal window
omarchy-unifi setup-vpn
```

## Demo mode

To take a screenshot without showing your own drives, turn on demo mode. The widget then shows sample data and its buttons do nothing:

```
omarchy bar set jcontonio.unifi demo true --json
omarchy bar set jcontonio.unifi demo false --json
```

## Troubleshooting

- The VPN switch fails after it worked before. UniFi may have replaced this machine's key. Delete the connection, connect once in UniFi Endpoint, and import again:

  ```
  nmcli connection delete unifi
  omarchy-unifi setup-vpn
  ```

- A drive won't mount. The saved drive password may have changed. Open UniFi Endpoint from the widget and mount the drives there once.

## Uninstall

```
omarchy plugin disable jcontonio.unifi
rm ~/.config/omarchy/plugins/jcontonio.unifi ~/.local/bin/omarchy-unifi ~/.local/share/applications/unifi-endpoint.desktop
rm -rf ~/.local/state/omarchy-unifi
nmcli connection delete unifi
sudo pacman -R unifi-endpoint
```

## License

MIT. See [LICENSE](LICENSE). This covers the widget, the `omarchy-unifi` script, and the README, not UniFi Endpoint itself.
