# One UI Linux Switcher 0.4.0 experimental

**This tool is experimental.** It is a root shell script for rooted Android phones. It can stop the Android UI, show a Linux desktop, and bring the Android UI back. A failed switch, a stuck guest, or a reboot can interrupt the phone until Android returns.

**Root is required.** This switcher does not work on unrooted phones.

**Landscape mode in Phosh will never be fixed.** That is a deliberate, permanent decision. Phosh landscape mode keeps the vertical controls.

The switcher lives in `tools/oneui-switcher/oneui-switcher.sh`. Current version: **0.4.0 experimental**.

## What it is

On a rooted Android phone, the switcher lets you leave the stock Android UI and run a real upstream guest:

- **Nura 26.12** (Alpine / systemd userspace, Phosh). This is the current postmarketOS project after the 2026 rename.
- **PrismOS 0.4.2** (Debian 13 ARM64, Phosh, `prism-ctl`, `prism-adblockd`)
- **Ubuntu Touch 24.04.2** (official UBports android9plus ARM64 rootfs, real Lomiri)
- **Debian 13** (official Debian ARM64 minbase, then real Debian Phosh packages from apt)

`postmarketos` is an alias for `nura`. Official postmarketOS images are now published as Nura, and the existing Nura guest is that Phosh userspace. A second copy of the same project is not installed under the old name.

It does **not** flash the phone, unlock the bootloader, or modify Android system partitions. Guest files stay on `/data`. Display takeover is **Zygone v1.6.0** only. If Zygone is missing, `zygone check` fails, or `zygone takeover` is refused, the switch is aborted and the Android UI is left running. There is no raw DRM fallback that stops Android by hand as the primary path.

The Linux guest runs in a **root chroot**. When the kernel allows it, that chroot is inside a private mount namespace (`unshare -m`). systemd-nspawn is not used. Droidspaces is not downloaded or used.

Hardware, root manager, Wi-Fi, storage, display, touch, and Volume Down nodes are detected at runtime. Samsung / One UI extras run only when Samsung is detected.

## Compatibility

**Root is required.** Magisk, KernelSU, KernelSU Next, and APatch are detected, including their busybox paths. An unknown `su` that yields uid 0 is accepted and reported as unknown.

**Android 9 (SDK 28) and newer** is the supported range. Older releases are refused before the Android UI is stopped.

**CPU:** ARM64 / `aarch64` is the primary target. 32-bit ARM (`armv7`, `armhf`, `armv8l`) is detected. The published guest images, and the Zygone zip used here, are ARM64. On 32-bit userspace the script prints a clear message and does not install or switch. Other architectures are refused.

**Android UI:** restore uses generic `zygote` / `zygote64` / SurfaceFlinger start, plus Samsung touch-wake only on Samsung. One UI, AOSP, Pixel, Xiaomi / HyperOS / MIUI, and other OEM skins share that restore path.

### Tested device

Only this phone has been tested:

- **Samsung Galaxy A35** (`SM-A356E`, codename `a35x`)
- Android 17
- Kernel 5.15
- KernelSU root

Other rooted Android phones are expected to work because detection is generic. They are **untested**. Do not treat an untested device as verified.

Ubuntu Touch Lomiri, Debian Phosh, guest Wi-Fi join, and guest mobile data have **not** been switched on a real phone in this release.

## Requirements

- Root through Magisk, KernelSU, KernelSU Next, APatch, or another `su` that accepts `su -c`.
- ARM64 userspace for the current guest images.
- Android 9 or newer.
- Termux (recommended). Termux supplies `curl`. The root shell `PATH` does not include Termux, so **`curl` must stay outside `su -c`**.
- `curl` to download Zygone and the OS rootfs tarballs.
- `unzip` (or busybox `unzip`) to extract Zygone.
- `xz` (or busybox `xz`, or Python 3) to extract the Ubuntu Touch `.tar.xz` rootfs.
- Network access while installing components. Debian also needs network during `install debian` so apt can install Phosh.
- Free space on `/data` for the chosen rootfs. Approximate download sizes: Nura 816 MB, PrismOS 279 MB, Ubuntu Touch 605 MB, Debian minbase 48 MB plus Phosh packages.

The script also needs Android toybox tools (`mount`, `chroot`, `start`, `stop`) which are already on the phone.

## Install

Default branch: **`main`**. The script is at `tools/oneui-switcher/oneui-switcher.sh` on that branch.

From Termux:

```sh
curl -fsSL https://raw.githubusercontent.com/rawanaljarazi-create/PrismOS/main/tools/oneui-switcher/oneui-switcher.sh | su -c sh
```

Backup one-line installs if `raw.githubusercontent.com` does not resolve:

```sh
curl -fsSL https://cdn.jsdelivr.net/gh/rawanaljarazi-create/PrismOS@main/tools/oneui-switcher/oneui-switcher.sh | su -c sh
```

```sh
curl -fsSL https://github.com/rawanaljarazi-create/PrismOS/raw/main/tools/oneui-switcher/oneui-switcher.sh | su -c sh
```

Download to a file first (useful when a pipe cannot refresh itself):

```sh
curl -fsSL https://cdn.jsdelivr.net/gh/rawanaljarazi-create/PrismOS@main/tools/oneui-switcher/oneui-switcher.sh -o /data/local/tmp/oneui-switcher.sh && su -c 'sh /data/local/tmp/oneui-switcher.sh'
```

Do not put `curl` inside `su -c`.

The first run copies the script to `/data/local/oneui-switcher/bin/oneui-switcher`, creates `/data/local/bin/oneui-switcher`, and, if Termux is present, installs these Termux wrappers:

- `switcher` — open the full-screen menu
- `oneui-switcher` — same as `switcher`
- `nura` — `switch nura`
- `prism` — `switch prismos`
- `ubuntu-touch` — `switch ubuntu-touch`
- `debian` — `switch debian`
- `postmarketos` — `switch nura`

With no arguments, the script opens the full-screen CUI menu. Installing the script does **not** download a guest or Zygone by itself. Use the menu or `install` for that.

On startup, already installed guests get the new **Back to Android** helpers without redownloading the rootfs. The old `back-to-oneui` and `oneui-back` names stay as aliases.

Reopen the menu later with:

```sh
su -c /data/local/oneui-switcher/bin/oneui-switcher
```

or, from Termux after the wrappers exist:

```sh
switcher
```

## Troubleshooting downloads

If Termux prints `curl: (6) Could not resolve host: raw.githubusercontent.com`:

1. Try the jsDelivr or `github.com/raw/...` one-liners above.
2. Check **Private DNS** (Settings → Network → Private DNS). A broken Private DNS hostname can make GitHub names fail while other sites work. Set Private DNS to Automatic or Off, then retry.
3. Disconnect a **VPN** or VPN-based ad blocker and retry. Some VPNs break DNS for `raw.githubusercontent.com` only.
4. Toggle airplane mode, or switch between Wi-Fi and mobile data, then retry.
5. The script itself retries downloads with short timeouts, public DNS-over-HTTPS (`1.1.1.1` / Google) when `curl` supports `--doh-url`, and a public DNS hint when `nslookup` can ask `1.1.1.1` or `8.8.8.8`. If every mirror fails, it prints the alternate commands.

Self-download and component downloads try, in order: `raw.githubusercontent.com`, jsDelivr `cdn.jsdelivr.net/gh/...`, the GitHub release asset on `github.com`, then `github.com` raw. Debian also tries the official debuerreotype GitHub artifact, jsDelivr, and the debian-docker Jenkins tarball. Ubuntu Touch is fetched from the official UBports system-image pool. SHA-256 checks still apply. An older release copy of the script is ignored so a fallback cannot downgrade `main`.

## What install changes

`oneui-switcher install [nura|prismos|ubuntu-touch|debian|postmarketos|runtime|all]` downloads and SHA-256-verifies components. With no target, `install` means `all`.

**`install all` still installs only Zygone, Nura, and PrismOS.** Ubuntu Touch and Debian are opt-in so existing users do not suddenly download several large new images.

| Target | What is installed | Where |
| --- | --- | --- |
| `runtime` | Zygone v1.6.0 from [ravindu644/zygone](https://github.com/ravindu644/zygone) | `/data/local/zygone/` |
| `nura` / `postmarketos` | Nura 26.12 ARM64 Phosh rootfs | `/data/local/oneui-switcher/rootfs/nura` |
| `prismos` | PrismOS 0.4.2 ARM64 Phosh rootfs | `/data/local/oneui-switcher/rootfs/prismos` |
| `ubuntu-touch` | Ubuntu Touch 24.04.2 ARM64 Lomiri rootfs | `/data/local/oneui-switcher/rootfs/ubuntu-touch` |
| `debian` | Debian 13 ARM64 minbase, then Phosh via apt | `/data/local/oneui-switcher/rootfs/debian` |
| `all` | Zygone, then Nura, then PrismOS | those paths |

Nura and PrismOS tarballs stay pinned to GitHub release `oneui-switcher-0.1.0`. Ubuntu Touch is pinned to the UBports 24.04.2 stable system-image pool object `rootfs-e55afe7d9175080db4c0422876f2a9478592bc1205541bf8853a4a6ae0797469.tar.xz` (SHA-256 `78c2886e373f30d4e71acba7265d14a7e1bea9987628220f32604d2b32e8b4db`). Debian is pinned to the official trixie ARM64 `rootfs.tar.gz` (SHA-256 `9eeb2fc611872e0b9548f57d45db97ff33c103cc7aa489d2a5e9ff497a7a23c0`). Cached downloads live under `/data/local/oneui-switcher/cache`. Switch logs live under `/data/local/oneui-switcher/logs` and are copied to the detected shared-storage `Download/oneui-switcher-logs` directory (`/data/media/0`, `/sdcard`, `/storage/emulated/0`, and other detected media roots when those directories exist).

Installing a distro also:

- Extracts the rootfs while preserving numeric ownership.
- Flattens the Ubuntu Touch system-image layout (`system/` prefix) into a normal rootfs.
- Creates the Ubuntu Touch `phablet` user and the Debian `debian` user when those accounts are missing from the official images.
- Remaps the guest user off Android UIDs when needed. Nura's `user` is UID 10000 and is remapped to 61000 (or the next free UID) when 10000 is already an Android app UID. PrismOS's `prism` and Debian's `debian` start as UID 1000 (`AID_SYSTEM`) and are remapped to a free UID in that same 61000 range. Ubuntu Touch's `phablet` starts as UID 32011 and is remapped only if that UID collides. The remap runs before Zygone takeover.
- Adds the guest user to Android groups `aid_inet` (3003) and `aid_net_raw` (3004), and to `netdev` so NetworkManager will talk to the desktop user.
- Installs guest helpers `back-to-android` and `android-back`, plus the compatibility aliases `back-to-oneui` and `oneui-back`.
- Installs a touch-accessible **Back to Android** desktop entry in the guest app list.
- Writes guest polkit rule `/etc/polkit-1/rules.d/49-oneui-switcher.rules` and D-Bus allow `/etc/dbus-1/system.d/49-oneui-switcher-bluez.conf` so the desktop user can control NetworkManager, ModemManager, oFono, UPower, Bluetooth, GeoClue, and iio-sensor-proxy without a logind session.

On a later switch, if PrismOS or Debian is missing NetworkManager, `wpa_supplicant`, `bluetoothd`, ModemManager, GeoClue, or iio-sensor-proxy, the script tries a bounded `apt-get` install (10 minutes) while Android networking is still up. A previous package stamp is ignored when NetworkManager or `wpa_supplicant` is still missing.

Android system partitions are not modified.

## Switch from Android to Linux

Install the distro first. Then:

```sh
su -c '/data/local/oneui-switcher/bin/oneui-switcher switch nura'
su -c '/data/local/oneui-switcher/bin/oneui-switcher switch prismos'
su -c '/data/local/oneui-switcher/bin/oneui-switcher switch ubuntu-touch'
su -c '/data/local/oneui-switcher/bin/oneui-switcher switch debian'
```

From Termux: `nura`, `prism`, `ubuntu-touch`, `debian`, or `postmarketos`.

What a switch does:

1. Confirms root, architecture, Android version, the distro install, and Zygone. If Zygone is missing it tries to install it. If Zygone is still not ready, it refuses to switch.
2. Detaches a background switch process, writes a diagnostic log, and warns that the Android UI will shut down in about 2 seconds. The Termux session closing is expected.
3. Remaps the guest user if needed, sets up guest `/proc`, `/sys`, and `/dev`, and checks that essential device nodes work. If `/dev` is unusable, it exits without stopping Android.
4. Starts the Zygone daemon and runs `zygone takeover` (without `-n`). Takeover stops the Android UI. The next desktop that connects gets the phone.
5. Unblocks Wi-Fi rfkill, brings the detected Wi-Fi interface back up, adds an `ip rule` that bypasses leftover Android `netd` unreachable routing, keeps cellular interfaces that are already up, and starts guest daemons: system D-Bus, `systemd-udevd`, polkit, UPower, `wpa_supplicant`, NetworkManager, ModemManager, oFono when present, `bluetoothd`, GeoClue, and iio-sensor-proxy, when those binaries exist in the guest.
6. Starts the real guest desktop as the guest user:
   - Nura, PrismOS, and Debian: nested `phoc` and Phosh. `phoc` uses scale 3 for the nested Wayland output.
   - Ubuntu Touch: nested `lomiri-system-compositor` on the Zygone Wayland socket, then Lomiri, plus the Lomiri NetworkManager secret agent.

The guest is a chroot, not a full systemd boot. Services that need systemd or logind are not started.

During takeover, Android's UI stops, and Zygone sets Wi-Fi down. The guest then runs its own Wi-Fi stack. Mobile data is handed to the guest when the kernel still exposes a live cellular interface or a modem that ModemManager or oFono can drive. Stock Samsung Shannon and other Android-HAL-only radios may still have no Linux modem device.

If display, touch, or Volume Down nodes cannot be detected, the script prints a clear message. Restore paths stay available: `back-to-android`, the **Back to Android** app, `oneui-switcher back`, and reboot.

## Back to Android

Any of these returns the phone to the Android UI:

1. **Hold Volume Down for 5 seconds.** The switcher scans `/dev/input` and `getevent` for the key. Zygone also watches Volume Down.
2. In the guest, tap **Back to Android** in the app list, or run **`back-to-android`** (or `android-back`). The old names `back-to-oneui` and `oneui-back` still work. Logging out of Phosh or Lomiri also returns.
3. **Reboot the phone.** A reboot always comes back to Android. The switcher does not replace the boot path.
4. From a root shell while the guest is running: `oneui-switcher back`.

Return stops the guest desktop, stops guest daemons, restores `net.ipv4.ip_forward`, removes the guest `netd` bypass rule, unmounts the guest, stops Zygone, starts zygote / SurfaceFlinger if the Android UI is not already running, and asks Android to enable Wi-Fi again. On Samsung, it also re-enables the Samsung touchscreen node when that node exists.

If the screen stays dark after restore, reboot. A reboot is the safe path back and does not flash anything.

## Guest login

- **Nura 26.12:** user `user`, default password `147147` (from the packaged image; the switcher does not set this password).
- **PrismOS 0.4.2:** user `prism`, password `prism`.
- **Ubuntu Touch 24.04.2:** user `phablet`, password `phablet` (set by the switcher because the official rootfs has no `phablet` account until first boot).
- **Debian 13:** user `debian`, password `debian`.

## Update

There is no separate `update` command.

To refresh the installed script, run the same install one-liner again from Termux, or one of the backup URLs:

```sh
curl -fsSL https://raw.githubusercontent.com/rawanaljarazi-create/PrismOS/main/tools/oneui-switcher/oneui-switcher.sh | su -c sh
```

Running the script from a real file also copies that file over `/data/local/oneui-switcher/bin/oneui-switcher` when the contents differ.

To refresh a guest image, run `install nura`, `install prismos`, `install ubuntu-touch`, or `install debian` again. That replaces the previous rootfs for that distro.

When the script is started from a pipe (`$0` is `sh`), it re-downloads from the mirror list before writing the installed copy. The first URL is `https://raw.githubusercontent.com/rawanaljarazi-create/PrismOS/main/tools/oneui-switcher/oneui-switcher.sh`.

## Uninstall

Remove one guest and keep the switcher:

```sh
su -c '/data/local/oneui-switcher/bin/oneui-switcher remove nura'
su -c '/data/local/oneui-switcher/bin/oneui-switcher remove prismos'
su -c '/data/local/oneui-switcher/bin/oneui-switcher remove ubuntu-touch'
su -c '/data/local/oneui-switcher/bin/oneui-switcher remove debian'
```

Remove every guest, Zygone, and the switcher files:

```sh
su -c '/data/local/oneui-switcher/bin/oneui-switcher remove all'
```

`remove all` deletes:

- `/data/local/oneui-switcher`
- `/data/local/zygone`
- `/data/local/bin/oneui-switcher`
- Termux wrapper `/data/data/com.termux/files/usr/bin/oneui-switcher`

It does **not** delete the Termux wrappers `nura`, `prism`, `ubuntu-touch`, `debian`, `postmarketos`, or `switcher`, and it does **not** delete copies of switch logs under Download. Remove those by hand if you want them gone. If a guest filesystem is still mounted, uninstall stops rather than deleting through the mount.

`clear-logs` deletes switcher `switch-*.log` files only, after confirmation (`-y` skips the prompt).

## Commands

```
oneui-switcher                       Full-screen CUI menu
oneui-switcher install [nura|prismos|ubuntu-touch|debian|postmarketos|runtime|all]
oneui-switcher switch <nura|prismos|ubuntu-touch|debian|postmarketos>
oneui-switcher back                  Stop the guest and restore the Android UI
oneui-switcher status                Kernel, runtime, display path, root manager, installed distros
oneui-switcher logs [list|latest|clear]
oneui-switcher clear-logs [-y]       Delete switcher logs
oneui-switcher remove <nura|prismos|ubuntu-touch|debian|postmarketos|all>
oneui-switcher help
```

Flags: `--dry-run` simulates actions; `-y` / `--yes` skips the `clear-logs` prompt.

Menu items match those commands: install or switch each guest, Back to Android, status, logs, clear logs, remove / uninstall.

## Logs

Switch logs: `/data/local/oneui-switcher/logs`. Copies go to the detected shared Download folder, typically `/data/media/0/Download/oneui-switcher-logs`. Saved diagnostics include `/data/local/zygone/log` and the guest daemon log `/tmp/oneui-daemons.log`.

## Limitations

- **Experimental.** Expect rough edges on untested devices and kernels.
- **Root is required.** Unrooted phones are not supported.
- **Only the Galaxy A35 listed above was tested.** Other rooted phones are expected to work and are untested.
- **Landscape mode in Phosh will never be fixed.** This is permanent.
- Guest images are ARM64. 32-bit ARM userspace is detected and refused until a matching rootfs exists.
- Guest is a chroot, not a full systemd boot.
- Ubuntu Touch in this switcher is the official Lomiri userspace running nested on Zygone. It is not a flashed Halium port, and Android HALs are only available when the stock kernel and binder nodes already expose them.
- Debian starts as official minbase. Phosh is installed from Debian apt on the phone. That step needs network and free space, and it was not run on a real ARM64 phone here.
- postmarketOS is not a separate image. The project now ships as Nura, which this switcher already runs.
- Mobile data depends on a Linux-visible modem or a cellular interface that stays up after the Android UI stops. ModemManager and oFono cannot drive every stock Android radio.
- Wi-Fi join and the password prompt need NetworkManager, `wpa_supplicant`, and the desktop secret agent. Those pieces are started, but a real phone join was not tested here.
- Bluetooth, GPS, gyroscope, and the built-in camera depend on Android-only drivers on the stock kernel. Standard Linux daemons cannot drive them without Android HAL bridges or a custom kernel. Optional `/dev/rfkill`, `/dev/uhid`, `/dev/iio:device*`, `/dev/video*`, `/dev/media0`, and `/dev/dri/*` nodes are exposed only if the host kernel already provides them.
- The switch process tries to leave the Termux app cgroup. Android process killers differ by root solution.
- Hardware notes from the Galaxy A35 / Exynos 1380 work still apply on that class of device: Samsung Shannon cellular, Android HAL Bluetooth when there is no `hci0`, Sensor Hub gyro when there is no `iio:device*`, and Exynos cameras without V4L2 are not driven by the guest daemons.

## Credits

See [CREDITS.md](CREDITS.md). The switcher script is MIT-licensed. Zygone is GPLv3 and is downloaded at install time.
