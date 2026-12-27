# Credits & Licensing

The One UI Linux Switcher (`oneui-switcher.sh`) is MIT-licensed and packages or downloads the following upstream open-source projects:

1. **Nura (formerly postmarketOS) v26.12** — https://nura.eco/
   - Upstream official image: `20261213-2259-nura-v26.12-phosh-pine64-pinephone.img.xz` (SHA-256 `0ecf45fe67cd071ec6ae9da198879e037f2e8e8ebbb53025f5e354cb2b6a3f2f`)
   - Repackaged as `nura-26.12-arm64-phosh-rootfs.tar.gz` with 100% real upstream Nura v26.12 / Alpine / systemd / Phosh userspace (hardware-specific PinePhone kernel modules/firmware excluded).
   - Licensed under upstream Alpine Linux, postmarketOS/Nura (GPLv3 / MIT), Phosh (GPLv3+), and respective package licenses.

2. **PrismOS 0.4.2** — https://github.com/rawanaljarazi-create/PrismOS
   - Debian 13 (trixie) ARM64 + Phosh + `prism-ctl` + `prism-adblockd`.
   - Login: `prism` / `prism`.

3. **Zygone v1.6.0** — https://github.com/ravindu644/zygone (GPLv3)
   - Downloaded directly at install time from upstream GitHub Releases with SHA-256 verification.
   - Provides native Android SurfaceFlinger -> Wayland socket and safe One UI takeover/restore.

4. **Droidspaces v7.6.0** — https://github.com/ravindu644/Droidspaces-OSS (GPLv3)
   - Downloaded directly at install time from upstream GitHub Releases with SHA-256 verification.
   - Optional static ARM64 container runtime used automatically when the host kernel supports required namespaces/cgroups.
