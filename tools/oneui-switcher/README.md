# One UI Linux Switcher (Nura 26.12 & PrismOS 0.4.2 ARM64)

Dedicated root switcher with a full-screen ANSI CUI for rooted ARM64 Samsung / Android devices (e.g., Galaxy A22 4G with DFRoot). Shuts down One UI when switching into real upstream **Nura v26.12** (Phosh) or **PrismOS 0.4.2** (Phosh), and restores One UI cleanly without ever flashing or modifying system partitions.

## Quick Install & Launch (Termux or `adb shell` with `su`)

```sh
su -c 'curl -fsSL https://raw.githubusercontent.com/rawanaljarazi-create/PrismOS/main/tools/oneui-switcher/oneui-switcher.sh | sh'
```

After the first run, the script installs itself to `/data/local/oneui-switcher/bin/oneui-switcher` (and symlinks `oneui-switcher` in Termux and `/data/local/bin`), so you can launch the CUI anytime with:

```sh
su -c oneui-switcher
```

## Commands

- `oneui-switcher` — Full-screen CUI menu
- `oneui-switcher install [nura|prismos|runtime|all]` — Download & verify (SHA-256) runtime and OS rootfs
- `oneui-switcher switch <nura|prismos>` — Detach, shut down One UI, and boot real Phosh GUI on the phone screen
- `oneui-switcher back` — Stop guest and restore One UI
- `oneui-switcher status` — Show kernel, runtime, display path, and installed distros
- `oneui-switcher logs [list|latest|clear]` — View diagnostic switch logs (also mirrored in `/sdcard/Download/oneui-switcher-logs/`)
- `oneui-switcher clear-logs` — Delete switcher logs only (asks confirmation, reports space freed)
- `oneui-switcher remove <nura|prismos|all>` — Remove a distro or uninstall completely

## Returning to One UI

1. **Hold Volume Down for 5 seconds** (Zygone built-in shortcut)
2. **Hold Volume Up + Volume Down together for 3 seconds** (hardware-key watcher)
3. **Run `back-to-oneui`** inside the guest terminal (or log out of Phosh)
4. **Reboot the phone** — always boots directly back into One UI

## Guest Credentials

- **Nura 26.12**: user `user` (UID 10000), default password `147147`
- **PrismOS 0.4.2**: user `prism` (UID 1000), password `prism`
