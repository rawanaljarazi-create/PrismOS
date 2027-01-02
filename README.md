# PrismOS v0.4.0

PrismOS is a cross-platform privacy and app-compatibility project built on real upstream components—zero fake mocks, zero HTML stubs.

## What's New in v0.4.0

- **Real Full-System ARM64 VM inside the Android App (`PrismOS-0.4.0-arm64.apk`):**
  - Bundles real upstream **QEMU 11.1.4** (`qemu-system-aarch64`) and its 69 bionic shared libraries directly inside the APK's `jniLibs/arm64-v8a/` — **no root, no KVM, and no external Termux or VNC app required**.
  - On first launch, downloads and SHA-256 verifies the real **ARM64 PrismOS guest image** (`prismos-0.4.0-arm64-vm.zip`, 381 MB) from the GitHub release, then boots Linux 6.12 (`aarch64`) into the real upstream **Phosh 0.46.0** mobile Wayland desktop (`540x960` `virtio-gpu-pci`).
  - Built-in native RFB 3.8 (VNC) display view with direct touch/drag/swipe mapping (`usb-tablet`), Android soft keyboard + special key bar (`Esc`, `Tab`, `Ctrl`, `Super`, `Enter`, arrows via `usb-kbd`), collapsible live QEMU serial log, and selectable guest RAM (**1024 / 1280 / 1536 MB**, tuned for 4 GB phones like the Samsung Galaxy A22 4G).
  - Keeps the existing non-root Android `VpnService` DNS AdBlocker (91,974 StevenBlack domains) alongside the VM.
- **Dual-Architecture Build Pipeline (`build.sh --arch amd64|arm64`):**
  - `./build.sh --arch amd64` builds the x86_64 hybrid BIOS+UEFI ISO with Phosh + Wine 10.0 + Waydroid 1.6.3 + `prism-adblockd`.
  - `./build.sh --arch arm64` builds the lean ARM64 VM guest (`prismos-0.4.0-arm64-vm.zip`) with Debian 13 (Trixie) `arm64`, Linux 6.12, Phosh 0.46.0, Phoc 0.46.0, Squeekboard 1.43.1, XWayland, `foot`, Mesa DRI/EGL, `prism-adblockd` (91,974 rules), and `prism-ctl`.
  - *Note on Wine & Waydroid in the ARM64 Android VM:* Both are intentionally omitted from the ARM64 guest image (Wine on ARM64 without x86 emulation cannot run standard x86 Windows `.exe` apps, and running an Android Waydroid container inside a Linux VM on an Android phone adds unnecessary overhead).

## Installation

### Android (ARM64, Android 8.0+ — e.g. Samsung Galaxy A22 4G)
1. Download **`PrismOS-0.4.0-arm64.apk`** from the [v0.4.0 release](https://github.com/rawanaljarazi-create/PrismOS/releases/tag/prismos-v0.4.0) and install it (enable "Install unknown apps" for your browser/file manager if prompted).
2. Open **PrismOS** and tap **Download PrismOS ARM64 Image (381 MB)** (needs ~800 MB free space during extraction; downloads and verifies SHA-256 automatically).
3. Keep Guest RAM at **1280 MB** (or **1024 MB** if background apps are open on a 4 GB phone) and tap **Boot PrismOS ARM64 VM**.
4. Wait ~60–120 seconds for Linux + Phosh to finish booting under TCG software emulation (tap **LOG** to watch live kernel/systemd boot progress).
5. Swipe up on the Phosh lockscreen to unlock (live user `prism` / password `prism`, passwordless `sudo`). Tap **KBD** to open the Android keyboard.
6. Optionally tap **Start AdBlock VPN** on the main screen for non-root system-wide DNS ad blocking on Android itself.

### PC / VM (x86_64 BIOS & UEFI Hybrid ISO)
- Download `prismos-0.3.0-hybrid.iso` from [v0.3.0](https://github.com/rawanaljarazi-create/PrismOS/releases/tag/prismos-v0.3.0) or build with `./build.sh --arch amd64`.

### iPhone / iPad (iOS / iPadOS)
- Download `PrismOS-AdBlock.mobileconfig` from [v0.2.0](https://github.com/rawanaljarazi-create/PrismOS/releases/tag/prismos-v0.2.0) for system-wide encrypted DNS ad blocking. The `ios-app/` directory is jointly maintained with **iOS & App Studio** (see `feat/ios-jit-app`).

## One UI Linux Switcher (0.4.0 experimental)

**Experimental.** Rooted Android phones can switch between the stock Android UI and a Linux session (Nura 26.12 / postmarketOS Phosh, PrismOS 0.4.2 Phosh, Ubuntu Touch 24.04 Lomiri, or Debian 13 Phosh) without flashing. **Root is required.** **Landscape mode in Phosh will never be fixed.**

Full documentation: [`tools/oneui-switcher/README.md`](tools/oneui-switcher/README.md).

Install from Termux (default branch `main`; keep `curl` outside `su -c`; needs Magisk, KernelSU, KernelSU Next, APatch, or another root `su`):

```sh
curl -fsSL https://raw.githubusercontent.com/rawanaljarazi-create/PrismOS/main/tools/oneui-switcher/oneui-switcher.sh | su -c sh
```

If `raw.githubusercontent.com` does not resolve:

```sh
curl -fsSL https://cdn.jsdelivr.net/gh/rawanaljarazi-create/PrismOS@main/tools/oneui-switcher/oneui-switcher.sh | su -c sh
```

```sh
curl -fsSL https://github.com/rawanaljarazi-create/PrismOS/raw/main/tools/oneui-switcher/oneui-switcher.sh | su -c sh
```

Tested only on Samsung Galaxy A35 (`SM-A356E`, `a35x`), Android 17, kernel 5.15, KernelSU. Other rooted devices are expected to work and are untested.
