# One UI Linux Switcher 0.2.3 experimental

**This tool is experimental.** It is a root shell script for ARM64 Android phones. It can stop the One UI session, show a Linux Phosh desktop, and bring One UI back. A failed switch, a stuck guest, or a reboot can interrupt the phone until One UI returns.

**Landscape mode in Phosh will never be fixed.** That is a deliberate, permanent decision. Phosh landscape mode keeps the vertical controls.

The switcher lives in `tools/oneui-switcher/oneui-switcher.sh`. Current version: **0.2.3 experimental**. It was merged to the default branch `main` in [PR #1](https://github.com/rawanaljarazi-create/PrismOS/pull/1).

## What it is

On a rooted ARM64 Samsung / Android phone, the switcher lets you leave One UI and run a real upstream Phosh desktop from either:

- **Nura 26.12** (Alpine / systemd userspace, Phosh)
- **PrismOS 0.4.2** (Debian 13 ARM64, Phosh, `prism-ctl`, `prism-adblockd`)

It does **not** flash the phone, unlock the bootloader, or modify One UI system partitions. Guest files stay on `/data`. Display takeover is **Zygone v1.6.0** only. If Zygone is missing, `zygone check` fails, or `zygone takeover` is refused, the switch is aborted and One UI is left running. There is no raw `stop` / DRM fallback.

The Linux guest runs in a **root chroot**. When the kernel allows it, that chroot is inside a private mount namespace (`unshare -m`). systemd-nspawn is not used. Droidspaces is not downloaded or used.

## Tested device

- **Samsung Galaxy A35** (`SM-A356E`, codename `a35x`)
- Android 17
- Kernel 5.15
- KernelSU root

Other rooted ARM64 devices may work. They are not the tested target.

## Requirements

- ARM64 / `aarch64` CPU. The script exits on any other architecture.
- Root through a KernelSU- or Magisk-style `su` that accepts `su -c`.
- Termux (recommended). Termux supplies `curl`. The root shell `PATH` does not include Termux, so **`curl` must stay outside `su -c`**.
- `curl` to download Zygone and the OS rootfs tarballs.
- `unzip` (or busybox `unzip`) to extract Zygone.
- Network access while installing components.
- Free space on `/data` for the chosen rootfs. The menu lists Nura as 816 MB and PrismOS as 279 MB before extraction overhead.

The script also needs Android toybox tools (`mount`, `chroot`, `start`, `stop`) which are already on the phone.

## Install

Default branch: **`main`**. The script is at `tools/oneui-switcher/oneui-switcher.sh` on that branch.

From Termux:

```sh
curl -fsSL https://raw.githubusercontent.com/rawanaljarazi-create/PrismOS/main/tools/oneui-switcher/oneui-switcher.sh | su -c sh
```

Do not put `curl` inside `su -c`.

The first run copies the script to `/data/local/oneui-switcher/bin/oneui-switcher`, creates `/data/local/bin/oneui-switcher`, and, if Termux is present, installs these Termux wrappers:

- `switcher` — open the full-screen menu
- `oneui-switcher` — same as `switcher`
- `nura` — `switch nura`
- `prism` — `switch prismos`

With no arguments, the script opens the full-screen CUI menu. Installing the script does **not** download Nura, PrismOS, or Zygone by itself. Use the menu or `install` for that.

Reopen the menu later with:

```sh
su -c /data/local/oneui-switcher/bin/oneui-switcher
```

or, from Termux after the wrappers exist:

```sh
switcher
```

## What install changes

`oneui-switcher install [nura|prismos|runtime|all]` downloads and SHA-256-verifies components. With no target, `install` means `all`.

| Target | What is installed | Where |
| --- | --- | --- |
| `runtime` | Zygone v1.6.0 from [ravindu644/zygone](https://github.com/ravindu644/zygone) | `/data/local/zygone/` |
| `nura` | Nura 26.12 ARM64 Phosh rootfs | `/data/local/oneui-switcher/rootfs/nura` |
| `prismos` | PrismOS 0.4.2 ARM64 Phosh rootfs | `/data/local/oneui-switcher/rootfs/prismos` |
| `all` | Zygone, then Nura, then PrismOS | those paths |

Rootfs tarballs are pinned to GitHub release `oneui-switcher-0.1.0`. Cached downloads live under `/data/local/oneui-switcher/cache`. Switch logs live under `/data/local/oneui-switcher/logs` and are copied to `/data/media/0/Download/oneui-switcher-logs` (also `/sdcard/Download/oneui-switcher-logs` and `/storage/emulated/0/Download/oneui-switcher-logs` when those directories exist).

Installing a distro also:

- Extracts the rootfs while preserving numeric ownership.
- Remaps the guest user off Android UIDs when needed. Nura's `user` is UID 10000 and is remapped to 61000 (or the next free UID) when 10000 is already an Android app UID. PrismOS's `prism` starts as UID 1000 (`AID_SYSTEM`) and is remapped to a free UID in that same 61000 range. The remap runs before Zygone takeover.
- Adds the guest user to Android groups `aid_inet` (3003) and `aid_net_raw` (3004).
- Installs guest helpers `back-to-oneui` and `oneui-back`.
- Writes guest polkit rule `/etc/polkit-1/rules.d/49-oneui-switcher.rules` and D-Bus allow `/etc/dbus-1/system.d/49-oneui-switcher-bluez.conf` so the desktop user can control NetworkManager, ModemManager, UPower, Bluetooth, GeoClue, and iio-sensor-proxy without a logind session.

On a later switch, if PrismOS is missing NetworkManager, `wpa_supplicant`, `bluetoothd`, ModemManager, GeoClue, or iio-sensor-proxy, the script tries a bounded `apt-get` install (10 minutes) while Android networking is still up.

One UI partitions are not modified.

## Switch from One UI to Linux (Phosh)

Install the distro first. Then:

```sh
su -c '/data/local/oneui-switcher/bin/oneui-switcher switch nura'
su -c '/data/local/oneui-switcher/bin/oneui-switcher switch prismos'
```

From Termux: `nura` or `prism`.

What a switch does:

1. Confirms the distro is installed and Zygone is ready. If Zygone is missing it tries to install it. If Zygone is still not ready, it refuses to switch.
2. Detaches a background switch process, writes a diagnostic log, and warns that One UI will shut down in about 2 seconds. The Termux session closing is expected.
3. Remaps the guest user if needed, sets up guest `/proc`, `/sys`, and `/dev`, and checks that essential device nodes work. If `/dev` is unusable, it exits without stopping One UI.
4. Starts the Zygone daemon and runs `zygone takeover` (without `-n`). Takeover stops One UI. The next desktop that connects gets the phone.
5. Unblocks Wi-Fi rfkill, brings the Wi-Fi interface (usually `wlan0`) back up, and starts guest daemons: system D-Bus, `systemd-udevd`, polkit, UPower, `wpa_supplicant`, NetworkManager, ModemManager, `bluetoothd`, GeoClue, and iio-sensor-proxy, when those binaries exist in the guest.
6. Starts nested `phoc` and Phosh as the guest user. `phoc` uses scale 3 for the nested Wayland output.

The guest is a chroot, not a full systemd boot. Services that need systemd or logind are not started.

During takeover, Android's UI and netd stop, and Zygone sets Wi-Fi down. The guest then runs its own Wi-Fi stack so Phosh can use Wi-Fi. Mobile data stays unavailable until One UI returns.

## Switch back to One UI

Any of these returns the phone to One UI:

1. **Hold Volume Down for 5 seconds** (Zygone shortcut).
2. In the guest terminal, run **`back-to-oneui`** (or `oneui-back`), or log out of Phosh.
3. **Reboot the phone.** A reboot always comes back to One UI. The switcher does not replace the boot path.
4. From a root shell while the guest is running: `oneui-switcher back`.

Return stops Phosh/`phoc`, stops guest daemons, restores `net.ipv4.ip_forward`, unmounts the guest, stops Zygone, starts the Android UI if it is not already running, and asks Android to enable Wi-Fi again.

## Guest login

- **Nura 26.12:** user `user`, default password `147147` (from the packaged image; the switcher does not set this password).
- **PrismOS 0.4.2:** user `prism`, password `prism`.

## Update

There is no separate `update` command.

To refresh the installed script, run the same install one-liner again from Termux:

```sh
curl -fsSL https://raw.githubusercontent.com/rawanaljarazi-create/PrismOS/main/tools/oneui-switcher/oneui-switcher.sh | su -c sh
```

Running the script from a real file also copies that file over `/data/local/oneui-switcher/bin/oneui-switcher` when the contents differ.

To refresh a guest image, run `install nura` or `install prismos` again. That replaces the previous rootfs for that distro.

**0.2.3 note:** the merged script's built-in `SELF_URL` still names the old feature branch `cursor/oneui-switcher-wifi-udev-a05d`. When the script is started from a pipe (`$0` is `sh`), it re-downloads from that `SELF_URL` before writing the installed copy. That branch currently serves the same 0.2.3 script as `main`. Prefer the `main` one-liner above. This documentation change does not alter the script.

## Uninstall

Remove one guest and keep the switcher:

```sh
su -c '/data/local/oneui-switcher/bin/oneui-switcher remove nura'
su -c '/data/local/oneui-switcher/bin/oneui-switcher remove prismos'
```

Remove both guests, Zygone, and the switcher files:

```sh
su -c '/data/local/oneui-switcher/bin/oneui-switcher remove all'
```

`remove all` deletes:

- `/data/local/oneui-switcher`
- `/data/local/zygone`
- `/data/local/bin/oneui-switcher`
- Termux wrapper `/data/data/com.termux/files/usr/bin/oneui-switcher`

It does **not** delete the Termux wrappers `nura`, `prism`, or `switcher`, and it does **not** delete copies of switch logs under Download. Remove those by hand if you want them gone. If a guest filesystem is still mounted, uninstall stops rather than deleting through the mount.

`clear-logs` deletes switcher `switch-*.log` files only, after confirmation (`-y` skips the prompt).

## Commands

```
oneui-switcher                       Full-screen CUI menu
oneui-switcher install [nura|prismos|runtime|all]
oneui-switcher switch <nura|prismos> Shut down One UI and launch Phosh
oneui-switcher back                  Stop the guest and restore One UI
oneui-switcher status                Kernel, runtime, display path, installed distros
oneui-switcher logs [list|latest|clear]
oneui-switcher clear-logs [-y]       Delete switcher logs
oneui-switcher remove <nura|prismos|all>
oneui-switcher help
```

Flags: `--dry-run` simulates actions; `-y` / `--yes` skips the `clear-logs` prompt.

Menu items match those commands: install Nura, install PrismOS, switch to Nura, switch to PrismOS, return to One UI, status, logs, clear logs, remove / uninstall.

## Logs

Switch logs: `/data/local/oneui-switcher/logs`. Copies: `/data/media/0/Download/oneui-switcher-logs`. Saved diagnostics include `/data/local/zygone/log` and the guest daemon log `/tmp/oneui-daemons.log`.

## Limitations

- **Experimental.** Expect rough edges on untested devices and kernels.
- **Landscape mode in Phosh will never be fixed.** This is permanent.
- Guest is a chroot, not a full systemd boot.
- Mobile data is unavailable while the guest is active.
- Mobile data, Bluetooth, GPS, gyroscope, and the built-in camera depend on Android-only drivers on the stock kernel. Standard Linux daemons cannot drive them without Android HAL bridges or a custom kernel. Optional `/dev/rfkill`, `/dev/uhid`, `/dev/iio:device*`, `/dev/video*`, `/dev/media0`, and `/dev/dri/*` nodes are exposed only if the host kernel already provides them.
- The switch process tries to leave the Termux app cgroup. Android process killers differ by root solution.
- Hardware notes from the 0.2.0 work on this Galaxy A35 / Exynos 1380 class of device still apply: Samsung Shannon cellular, Android HAL Bluetooth when there is no `hci0`, Sensor Hub gyro when there is no `iio:device*`, and Exynos cameras without V4L2 are not driven by the guest daemons.

## Credits

See [CREDITS.md](CREDITS.md). The switcher script is MIT-licensed. Zygone is GPLv3 and is downloaded at install time.
