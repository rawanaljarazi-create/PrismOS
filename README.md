# PrismOS v0.2.0

PrismOS is a cross-platform privacy and app-compatibility project built on real upstream components—zero fake mocks, zero HTML stubs.

## What Works Natively in v0.2.0

### 1. PrismOS Linux OS (`prismos-0.2.0-hybrid.iso` & `prismos-0.2.0-rootfs.squashfs`)
A minimal live-bootable **Debian 13 (Trixie)** Linux OS (`Linux 6.12`, `systemd`) with real upstream runtimes preinstalled:
- **System-Wide Non-Root AdBlock (`prism-adblockd`):** A Go UDP + TCP DNS sinkhole and upstream forwarder (`127.0.0.1:53` → `1.1.1.1:53` / `9.9.9.9:53`) backed by **91,974 curated domains** from [StevenBlack/hosts](https://github.com/StevenBlack/hosts). Blocked A/AAAA queries sinkhole to `0.0.0.0` / `::` (other types return `NXDOMAIN`), and live JSON metrics are served at `http://127.0.0.1:8053/stats`.
- **PC Windows Runtime (Upstream Wine 10.0):** Run Windows `.exe` / `.msi` apps via `prism-ctl pc <app.exe>` or directly with `wine`.
- **Android App Runtime (Upstream Waydroid 1.6.3):** Managed via `prism-ctl android init|start|stop|status|install <apk>` (`/usr/local/bin/prism-android`), which routes Waydroid's container DNS through host `prism-adblockd`.
- **OpenHarmony `.hap` Inspector:** `prism-ctl ohos inspect <file.hap>` unpacks and inspects Stage-model `module.json` metadata.

### 2. Non-Root Android AdBlock App (`PrismOS-0.2.0-arm64.apk`)
- Implements a real Android `VpnService` (`PrismVpnService.java`) with a local TUN interface (`10.215.173.1/32`, virtual DNS `10.215.173.2`, routing only DNS traffic).
- Intercepts IPv4 UDP port 53 DNS packets, checks queries against the bundled 91,974-domain StevenBlack blocklist, sinkholes ads/trackers to `0.0.0.0` / `::` / `NXDOMAIN`, and forwards allowed queries over a `VpnService.protect()`-ed UDP socket to `1.1.1.1:53` / `9.9.9.9:53`.
- Live Start/Stop toggle and real-time query/block counters in `MainActivity`.

### 3. iOS System-Wide Encrypted DNS AdBlock (`PrismOS-AdBlock.mobileconfig`)
- Real Apple Configuration Profile (`com.apple.dnsSettings.managed`) using encrypted DNS-over-HTTPS (`https://dns.adguard-dns.com/dns-query`).
- Works system-wide across all apps on any unjailbroken iPhone or iPad—no root, no jailbreak, no paid Apple Developer account required.
- The `ios-app/` directory is jointly maintained with **iOS & App Studio** for the StikJIT-compatible JIT iOS app (see `ios-app/README.md`).

## Installation

### PC / VM (BIOS & UEFI Hybrid ISO)
- Flash `prismos-0.2.0-hybrid.iso` to USB or boot directly in QEMU/VirtualBox/VMware.
- Auto-logs in as `root` (password: `prismos`).
- Quick verification commands:
  ```bash
  prism-ctl adblock status
  prism-ctl adblock test doubleclick.net
  prism-ctl adblock test cloudflare.com
  wine --version
  waydroid --version
  ```

### Android (ARM64, Android 8.0+)
1. Download and install `PrismOS-0.2.0-arm64.apk`.
2. Open **PrismOS** and tap **Start AdBlock VPN** (accept the Android VPN prompt).

### iPhone / iPad (iOS / iPadOS)
1. Download `PrismOS-AdBlock.mobileconfig` in Safari.
2. Open **Settings → General → VPN & Device Management** → tap **PrismOS AdBlock DNS (v0.2.0)** → **Install**.

## Honest Platform Limitations
- **OpenHarmony `.hap` execution:** Native ArkUI/ArkTS execution requires an OpenHarmony runtime; on x86_64 Linux, `prism-ctl ohos inspect` parses and verifies `.hap` metadata only.
- **iOS apps on Linux (`tiann/iDroid`):** `iDroid` executes ARM64 Mach-O binaries on an ARM64 Linux/Android host and does not run natively on x86_64 PCs. Run `prism-ctl idroid-guide` for details.
- **iOS app sandbox:** Standard iOS apps cannot boot a second Linux kernel; use `PrismOS-AdBlock.mobileconfig` for system-wide ad blocking on iOS.
