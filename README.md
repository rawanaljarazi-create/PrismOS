# PrismOS v0.3.0

PrismOS is a cross-platform privacy and app-compatibility project built on real upstream components—zero fake mocks, zero HTML stubs.

## What's New in v0.3.0

- **Real Upstream Phosh Mobile Wayland Desktop:**
  - Ships real Debian 13 (Trixie) **Phosh 0.46.0**, **Phoc 0.46.0** (wlroots Wayland compositor), **Squeekboard 1.43.1** (built-in on-screen keyboard), **XWayland 24.1.6** (for Wine and X11 GUI apps), **foot 1.21.0** (Wayland terminal), **GNOME Session 48.0**, **Mesa DRI/EGL** (hardware GPU or automatic `llvmpipe` / `pixman` software fallback in VMs), and crisp Adwaita SVG icons (`librsvg2-common`).
  - Boots directly into Phosh via automatic graphical login as non-root user **`prism`** (password: **`prism`**, passwordless `sudo` in live session) on `tty1`, while keeping `ttyS0` serial root login (`root` / `prismos`) for QEMU and hardware debugging.
  - Preconfigured Phosh app drawer launchers:
    - **PrismOS Terminal** (`foot`)
    - **Waydroid (Android)** (starts `prism-android` and opens `waydroid show-full-ui`)
    - **Wine Config (PC Apps)** (`winecfg`)
    - **PrismOS AdBlock** (displays `prism-ctl adblock status` and live `/stats` metrics)

## What Works Natively in PrismOS

### 1. PrismOS Linux OS (`prismos-0.3.0-hybrid.iso` & `prismos-0.3.0-rootfs.squashfs`)
A live-bootable **Debian 13 (Trixie)** Linux OS (`Linux 6.12`, `systemd`) with the **Phosh** Wayland desktop and real upstream runtimes preinstalled:
- **System-Wide Non-Root AdBlock (`prism-adblockd`):** A Go UDP + TCP DNS sinkhole and upstream forwarder (`127.0.0.1:53` → `1.1.1.1:53` / `9.9.9.9:53`) backed by **91,974 curated domains** from [StevenBlack/hosts](https://github.com/StevenBlack/hosts). Blocked A/AAAA queries sinkhole to `0.0.0.0` / `::` (other types return `NXDOMAIN`), and live JSON metrics are served at `http://127.0.0.1:8053/stats`.
- **PC Windows Runtime (Upstream Wine 10.0):** Run Windows `.exe` / `.msi` apps via `prism-ctl pc <app.exe>`, `wine`, or the **Wine Config (PC Apps)** launcher over XWayland.
- **Android App Runtime (Upstream Waydroid 1.6.3):** Managed via `prism-ctl android init|start|stop|status|install <apk>` (`/usr/local/bin/prism-android`) or the **Waydroid (Android)** launcher, routing Waydroid's container DNS through host `prism-adblockd`.
- **OpenHarmony `.hap` Inspector:** `prism-ctl ohos inspect <file.hap>` unpacks and inspects Stage-model `module.json` metadata.

### 2. Non-Root Android AdBlock App (`PrismOS-0.2.0-arm64.apk`)
- Available on the [v0.2.0 release](https://github.com/rawanaljarazi-create/PrismOS/releases/tag/prismos-v0.2.0) (unchanged in v0.3.0).
- Implements a real Android `VpnService` (`PrismVpnService.java`) with a local TUN interface routing DNS traffic through the bundled 91,974-domain StevenBlack blocklist and forwarding allowed queries to `1.1.1.1:53` / `9.9.9.9:53`.

### 3. iOS System-Wide Encrypted DNS AdBlock (`PrismOS-AdBlock.mobileconfig`)
- Available on the [v0.2.0 release](https://github.com/rawanaljarazi-create/PrismOS/releases/tag/prismos-v0.2.0) (unchanged in v0.3.0).
- Real Apple Configuration Profile (`com.apple.dnsSettings.managed`) using encrypted DNS-over-HTTPS (`https://dns.adguard-dns.com/dns-query`).
- The `ios-app/` directory is jointly maintained with **iOS & App Studio** for the StikJIT-compatible JIT iOS app (see `ios-app/README.md`).

## Installation

### PC / VM (BIOS & UEFI Hybrid ISO)
- Flash `prismos-0.3.0-hybrid.iso` to USB or boot directly in QEMU/VirtualBox/VMware (`-m 2048 -device virtio-vga` recommended in QEMU).
- Auto-logs into **Phosh** as user `prism` (password: `prism`, passwordless `sudo`). Serial console `ttyS0` auto-logs in as `root` (password: `prismos`).
- Quick verification commands (in **PrismOS Terminal** or `ttyS0`):
  ```bash
  pgrep -a phoc; pgrep -a -f /usr/libexec/phosh
  prism-ctl adblock status
  prism-ctl adblock test doubleclick.net
  prism-ctl adblock test cloudflare.com
  wine --version
  waydroid --version
  ```

### Android (ARM64, Android 8.0+)
1. Download and install `PrismOS-0.2.0-arm64.apk` from the [v0.2.0 release](https://github.com/rawanaljarazi-create/PrismOS/releases/tag/prismos-v0.2.0).
2. Open **PrismOS** and tap **Start AdBlock VPN** (accept the Android VPN prompt).

### iPhone / iPad (iOS / iPadOS)
1. Download `PrismOS-AdBlock.mobileconfig` in Safari from the [v0.2.0 release](https://github.com/rawanaljarazi-create/PrismOS/releases/tag/prismos-v0.2.0).
2. Open **Settings → General → VPN & Device Management** → tap **PrismOS AdBlock DNS** → **Install**.

## Honest Platform Limitations
- **OpenHarmony `.hap` execution:** Native ArkUI/ArkTS execution requires an OpenHarmony runtime; on x86_64 Linux, `prism-ctl ohos inspect` parses and verifies `.hap` metadata only.
- **iOS apps on Linux (`tiann/iDroid`):** `iDroid` executes ARM64 Mach-O binaries on an ARM64 Linux/Android host and does not run natively on x86_64 PCs. Run `prism-ctl idroid-guide` for details.
- **iOS app sandbox:** Standard iOS apps cannot boot a second Linux kernel; use `PrismOS-AdBlock.mobileconfig` for system-wide ad blocking on iOS.
