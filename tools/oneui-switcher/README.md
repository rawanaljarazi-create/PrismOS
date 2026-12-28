# One UI Linux Switcher 0.2.3 experimental (Nura 26.12 & PrismOS 0.4.2 ARM64)

Dedicated root switcher with a full-screen ANSI CUI for rooted ARM64 Samsung / Android devices (e.g., Galaxy A22 4G with DFRoot, from Termux). Shuts down One UI through Zygone when switching into real upstream **Nura v26.12** (Phosh) or **PrismOS 0.4.2** (Phosh), and restores One UI without flashing or modifying system partitions.

## Quick Install & Launch (Termux)

Termux's `curl` downloads the script and pipes it into the root shell. Do not put `curl` inside `su -c`: the root shell PATH does not include Termux's curl.

```sh
curl -fsSL https://raw.githubusercontent.com/rawanaljarazi-create/PrismOS/cursor/oneui-switcher-wifi-udev-a05d/tools/oneui-switcher/oneui-switcher.sh | su -c sh
```

The first run installs the script to `/data/local/oneui-switcher/bin/oneui-switcher`. Running the install command again from the pipe updates that installed copy. Reopen the menu later with:

```sh
su -c /data/local/oneui-switcher/bin/oneui-switcher
```

## Commands

- `oneui-switcher` — Full-screen CUI menu
- `oneui-switcher install [nura|prismos|runtime|all]` — Download & verify (SHA-256) Zygone and the OS rootfs
- `oneui-switcher switch <nura|prismos>` — Detach, shut down One UI with Zygone, and boot the real Phosh GUI
- `oneui-switcher back` — Stop guest and restore One UI
- `oneui-switcher status` — Show kernel, runtime, display path, and installed distros
- `oneui-switcher logs [list|latest|clear]` — View diagnostic switch logs (also copied to `/data/media/0/Download/oneui-switcher-logs/`)
- `oneui-switcher clear-logs` — Delete switcher logs only (asks confirmation, reports space freed)
- `oneui-switcher remove <nura|prismos|all>` — Remove a distro or uninstall completely

## Runtime

The guest runs in a **root chroot**, inside a private mount namespace when `unshare -m` works. systemd-nspawn is not used (it is not available on Android), and Droidspaces is not downloaded or used.

The display is **Zygone v1.6.0** only. `zygone takeover` runs without `-n`, which does not require Droidspaces or systemd inside the guest: the next desktop that connects gets the phone. If Zygone is missing, its check fails, or takeover is refused, the switch is aborted and One UI is left alone. There is no raw `stop` / DRM fallback.

## Returning to One UI

1. **Hold Volume Down for 5 seconds** (Zygone built-in shortcut)
2. **Run `back-to-oneui`** inside the guest terminal (or log out of Phosh)
3. **Reboot the phone** — always boots directly back into One UI

## Logs

Switch logs are stored in `/data/local/oneui-switcher/logs` and copied to `/data/media/0/Download/oneui-switcher-logs` (and `/sdcard/Download/oneui-switcher-logs` when that path exists). The saved diagnostics include `/data/local/zygone/log`.

## Guest Credentials

- **Nura 26.12**: user `user`, default password `147147`. The image uses UID 10000, which collides with Android app UIDs, so the switcher remaps that user to UID 61000 (or the next free UID) when 10000 is an app UID.
- **PrismOS 0.4.2**: user `prism` (UID 1000), password `prism`.

Both guest users are added to Android groups `aid_inet` (3003) and `aid_net_raw` (3004) so they can open network sockets.

## Limitations

- Not yet tested on the Galaxy A22 itself.
- The guest is a chroot, not a full systemd boot, so services that need systemd or logind are not started.
- During a Zygone takeover Android's UI and netd stop, and Zygone sets the Wi-Fi interface down. The guest starts its own `wpa_supplicant` and NetworkManager so Phosh can use Wi-Fi. Mobile data stays unavailable until One UI returns.
- The switch process tries to leave the Termux app cgroup, but Android process killers differ by root solution.
- Landscape mode will never be fixed. Phosh landscape mode keeps the vertical controls.

## 0.2.3 experimental fixes

- Starting a switch no longer prints `can't open /proc/<pid>/cmdline` for kernel threads and processes that exit during cleanup. mksh reports that failed open before a later `2>/dev/null` takes effect. Cleanup now reads `/proc/<pid>/cmdline` quietly, skips empty kernel-thread cmdlines, and still stops guest daemons and leftover `udev-worker` processes.
- This branch has no GitHub release yet. The install command and script self-update read `oneui-switcher.sh` from the raw branch URL.

## 0.2.2 experimental fixes

- Wi-Fi adapters were missing in the guest because the desktop runs in a chroot. systemd `udevadm trigger` and `udevadm settle` refuse to run in a chroot, so existing interfaces such as `wlan0` never entered the udev database and NetworkManager did not realize them. The guest now sets `SYSTEMD_IGNORE_CHROOT=1`, waits for `udevd`, coldplugs net/rfkill/power/bluetooth/iio devices, and falls back to writing sysfs `uevent` files.
- After takeover the switcher unblocks Wi-Fi rfkill, brings the `wifi.interface` (usually `wlan0`) back up, and recreates a missing managed interface from its phy when `iw` is available.
- Returning to One UI stops the guest network daemons, hands the Wi-Fi interface back, and asks Android to enable Wi-Fi again (`wpa_supplicant`, `svc wifi enable`).
- Guest `systemd-udevd` is started with `--children-max=8`, `--event-timeout=30`, and `--resolve-names=never`. Stopping guest daemons also kills leftover `udev-worker` processes.
- PrismOS no longer hangs at "remapping user". The 0.4.2 rootfs is owned by uid/gid 1000, and the old remap ran one `chown` per file after One UI was already stopped. It also rewrote the account GID and left the UID at 1000, so the next switch walked the tree again. Remap now batches `find -exec`, skips `proc`/`sys`/`dev`/`run`, stops after 180 seconds, updates both UID and GID, and finishes leftover files if a previous attempt was interrupted, including a 0.2.1 run that changed only the GID. The remap runs before Zygone takeover.

## 0.2.1 experimental fixes

- Polkit rule `/etc/polkit-1/rules.d/49-oneui-switcher.rules` lets the guest user (Nura `user`, PrismOS `prism`) control NetworkManager, ModemManager, UPower, Bluetooth, GeoClue and iio-sensor-proxy even though the guest has no logind session. The user is added to the `bluetooth`, `netdev` and `plugdev` groups where those groups exist, and an explicit D-Bus allow for `org.bluez` is installed.
- The switch diagnostic log now includes the guest daemon log `/tmp/oneui-daemons.log`, which ends with a hardware summary (`nmcli device`, `rfkill list`, `upower -d`, Bluetooth, IIO sensor and camera sysfs listings).
- `systemd-udevd` is started in the foreground, so the recorded pid is the real daemon, and stopping guest daemons also checks udev pid files.
- The PrismOS `apt-get` install is limited to 10 minutes.
- `net.ipv4.ip_forward` is restored to its previous value when returning to One UI.

## Known limits

Mobile data, Bluetooth, GPS, gyroscope, and the built-in camera depend on Android-only drivers on the stock kernel, so standard Linux daemons cannot drive them without Android HAL bridges or a custom kernel.

## 0.2.0 fixes

- **Phosh home bar / app launch fix**: `phoc` now runs with `-S` and a session wrapper that calls `dbus-update-activation-environment WAYLAND_DISPLAY ...` after `phoc` opens its nested Wayland socket. Previously `dbus-daemon` inherited `WAYLAND_DISPLAY=/run/zygone/wayland-0`, so DBus-activated apps connected directly to Zygone and covered Phosh (hiding the home bar until Ctrl+Q).
- **Short Termux commands**: Installer creates `nura` (`switch nura`), `prism` (`switch prismos`), and `switcher` (full TUI menu with real PTY) in `/data/data/com.termux/files/usr/bin/` as `su -c` wrappers without modifying `~/.bashrc` (coexists with any existing `nura` alias).
- **Stale switch PID fix**: Verifies `/proc/<pid>/cmdline` for `oneui-switcher`, loops TERM+KILL in the return watcher, bounds `zygone stop` timeouts, stops guest daemons before unmounting, and automatically cleans up a lingering switch when Android UI is already back.
- **Guest daemons**: Fixes `dbus-daemon-launch-helper` permissions and starts `udevd`, `polkitd`, `upowerd` (battery from `/sys/class/power_supply`), `wpa_supplicant` + `NetworkManager` (Wi-Fi + Hotspot AP/shared mode + IPv4 forwarding), `ModemManager`, `bluetoothd`, `geoclue`, and `iio-sensor-proxy` directly inside the guest. On PrismOS, missing daemon packages are installed via `apt-get` before takeover while Android networking is still up.
- **Notifications**: With DBus activation environment fixed, Phosh owns `org.freedesktop.Notifications` on the session bus.
- **Hardware limits on stock Android 17 / Exynos 1380 (Galaxy A35)**: Optional `/dev/rfkill`, `/dev/uhid`, `/dev/iio:device*`, `/dev/video*`, `/dev/media0`, and `/dev/dri/*` nodes are exposed if present on host. Built-in Samsung Shannon cellular modem, Android HAL Bluetooth (if no `hci0`), Android Sensor Hub gyro (if no `iio:device*`), and Exynos IS cameras (no standard V4L2/v4l2loopback on stock kernel) cannot be driven directly by standard Linux daemons without Android HAL bridges or a custom kernel.

## 0.1.4 fixes

- Guest device nodes are created with `mknod`, using the host major/minor and permissions, instead of a placeholder file plus a bind mount. A failed bind no longer leaves an empty regular file, which made the guest user get Permission denied on `/dev/null`.
- Bind mounts try `mount -o bind` and then `mount --bind`.
- `/dev` is set up and checked before Zygone takeover. If the essential nodes are not character devices the guest user can use, the switcher binds Android's `/dev` and adds `/dev/shm`. If that is still unusable, it exits without stopping One UI.
- Private mount propagation logs the mount error and tries toybox and busybox syntaxes.
- Restore ignores SIGTERM, stops phoc and phosh by executable instead of `pkill -f`, and records completion only after One UI restore finishes. Background watchers clear the EXIT trap.

## 0.1.3 fixes

- The guest gets its own tmpfs `/dev`, with `/dev/shm`, `/dev/pts`, and the standard device nodes. Binding Android's `/dev` had hidden `/dev/shm`, and phoc then failed to allocate the keymap.
- The mount namespace is made private with commands Android toybox accepts, and diagnostics are written once.
- System dbus errors are logged, and stale pid files are removed.
- gvfs FUSE is disabled with `GIO_USE_VFS=local` and `GVFS_DISABLE_FUSE=1`.
- One UI restore uses global trap state, so mksh does not skip it after the switch function returns. The log is copied out every 5 seconds while the guest runs.
- phoc starts with scale 3 for the nested Wayland output on a 1080x2340 screen.
- If a remapped guest user's home is owned by a different high uid, ownership is corrected.
