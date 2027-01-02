# Credits & Licensing

The One UI Linux Switcher (`oneui-switcher.sh`) is MIT-licensed and packages or downloads the following upstream open-source projects:

1. **Nura (formerly postmarketOS) v26.12** — https://nura.eco/
   - Upstream official image: `20261213-2259-nura-v26.12-phosh-pine64-pinephone.img.xz` (SHA-256 `0ecf45fe67cd071ec6ae9da198879e037f2e8e8ebbb53025f5e354cb2b6a3f2f`)
   - Repackaged as `nura-26.12-arm64-phosh-rootfs.tar.gz` with 100% real upstream Nura v26.12 / Alpine / systemd / Phosh userspace (hardware-specific PinePhone kernel modules/firmware excluded).
   - `postmarketos` is an alias for this guest. Official postmarketOS images are now published as Nura.
   - Licensed under upstream Alpine Linux, postmarketOS/Nura (GPLv3 / MIT), Phosh (GPLv3+), and respective package licenses.

2. **PrismOS 0.4.2** — https://github.com/rawanaljarazi-create/PrismOS
   - Debian 13 (trixie) ARM64 + Phosh + `prism-ctl` + `prism-adblockd`.
   - Login: `prism` / `prism`.

3. **Ubuntu Touch 24.04.2** — https://ubports.com/ / https://system-image.ubports.com/
   - Official UBports android9plus ARM64 system-image rootfs from the stable channel.
   - Pool object: `rootfs-e55afe7d9175080db4c0422876f2a9478592bc1205541bf8853a4a6ae0797469.tar.xz`
   - SHA-256 `78c2886e373f30d4e71acba7265d14a7e1bea9987628220f32604d2b32e8b4db`
   - Real Lomiri, `lomiri-system-compositor`, NetworkManager, and oFono from the upstream image.
   - Login after install: `phablet` / `phablet`.

4. **Debian 13 (trixie) ARM64** — https://www.debian.org/ / https://github.com/debuerreotype/docker-debian-artifacts
   - Official debuerreotype minbase `rootfs.tar.gz` (SHA-256 `9eeb2fc611872e0b9548f57d45db97ff33c103cc7aa489d2a5e9ff497a7a23c0`).
   - Phosh, Phoc, NetworkManager, and related packages are installed from Debian apt on the phone.
   - Login: `debian` / `debian`.

5. **Zygone v1.6.0** — https://github.com/ravindu644/zygone (GPLv3)
   - Downloaded directly at install time from upstream GitHub Releases with SHA-256 verification.
   - Provides native Android SurfaceFlinger -> Wayland socket and safe Android UI takeover/restore.

6. **Droidspaces** — https://github.com/ravindu644/Droidspaces-OSS (GPLv3)
   - Not downloaded or used by this switcher. The guest runs in a root chroot.
