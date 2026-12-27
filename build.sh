#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

VERSION="0.3.0"
ROOTFS_STAGE="/tmp/prismos-rootfs-stage"

cleanup() {
  sudo umount -lf "$ROOTFS_STAGE/dev/pts" 2>/dev/null || true
  sudo umount -lf "$ROOTFS_STAGE/dev" 2>/dev/null || true
  sudo umount -lf "$ROOTFS_STAGE/proc" 2>/dev/null || true
  sudo umount -lf "$ROOTFS_STAGE/sys" 2>/dev/null || true
  sudo rm -rf "$ROOTFS_STAGE"
}
trap cleanup EXIT

echo "[1/6] Ensuring curated upstream blocklist..."
if [ ! -f etc/adblock/blocklist.txt ] || [ "$(grep -vc '^#' etc/adblock/blocklist.txt)" -lt 1000 ]; then
  ./tools/update-blocklist.sh
fi
mkdir -p dist

echo "[2/6] Building static Go binaries (amd64 & arm64)..."
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -ldflags="-s -w" -o dist/prism-adblockd-amd64 ./cmd/vesper-adblockd
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -ldflags="-s -w" -o dist/prism-ctl-amd64      ./cmd/prism-ctl
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -ldflags="-s -w" -o dist/prism-init-amd64     ./cmd/vesper-init
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -ldflags="-s -w" -o dist/prism-adblockd-arm64 ./cmd/vesper-adblockd
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -ldflags="-s -w" -o dist/prism-ctl-arm64      ./cmd/prism-ctl
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -ldflags="-s -w" -o dist/prism-init-arm64     ./cmd/vesper-init

echo "[3/6] Bootstrapping Debian Trixie rootfs with Phosh + Wine + live-boot..."
sudo rm -rf "$ROOTFS_STAGE"
sudo mmdebstrap \
  --variant=minbase \
  --aptopt='Apt::Install-Recommends "false"' \
  --include="systemd-sysv,libpam-systemd,dbus,dbus-user-session,polkitd,linux-image-amd64,live-boot,initramfs-tools,iproute2,iputils-ping,ca-certificates,curl,dnsutils,sudo,nano,less,procps,kmod,gnupg,netbase,kbd,xkb-data,wine,wine64,lxc,python3,python3-dbus,python3-gi,gir1.2-glib-2.0,phosh,phoc,squeekboard,xwayland,foot,wl-clipboard,gnome-session-bin,gnome-session-common,gnome-settings-daemon,libglib2.0-bin,libgl1-mesa-dri,libegl-mesa0,adwaita-icon-theme,librsvg2-common,fonts-dejavu-core,fonts-cantarell,dconf-gsettings-backend,gsettings-desktop-schemas,xdg-utils,desktop-file-utils" \
  trixie "$ROOTFS_STAGE" http://deb.debian.org/debian

echo "[4/6] Installing upstream Waydroid, user 'prism', and Phosh desktop inside rootfs..."
sudo curl -fsSL https://repo.waydro.id/waydroid.gpg -o "$ROOTFS_STAGE/usr/share/keyrings/waydroid.gpg"
echo "deb [signed-by=/usr/share/keyrings/waydroid.gpg] https://repo.waydro.id/ trixie main" | sudo tee "$ROOTFS_STAGE/etc/apt/sources.list.d/waydroid.list" >/dev/null

sudo mount --bind /dev "$ROOTFS_STAGE/dev"
sudo mount --bind /proc "$ROOTFS_STAGE/proc"
sudo mount --bind /sys "$ROOTFS_STAGE/sys"

sudo chroot "$ROOTFS_STAGE" /bin/bash -euo pipefail -c '
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends waydroid
  apt-get clean
  rm -rf /var/lib/apt/lists/* /usr/share/doc/* /usr/share/man/* /usr/share/info/*

  echo "prismos" > /etc/hostname
  printf "127.0.0.1 localhost\n127.0.1.1 prismos\n" > /etc/hosts
  echo "root:prismos" | chpasswd

  # Create real non-root user prism (password: prism) for Phosh Wayland session
  if ! id -u prism >/dev/null 2>&1; then
    useradd -m -s /bin/bash -G sudo,video,render,input,audio prism
  fi
  echo "prism:prism" | chpasswd
  echo "prism ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/prism
  chmod 0440 /etc/sudoers.d/prism

  # Disable system phosh.service if present so tty1 autologin cleanly owns seat0/Phosh
  systemctl disable phosh.service 2>/dev/null || true
'

sudo umount -lf "$ROOTFS_STAGE/dev" "$ROOTFS_STAGE/proc" "$ROOTFS_STAGE/sys"

# Install PrismOS binaries, blocklist, services, networking, and Phosh launchers
sudo install -m 0755 dist/prism-adblockd-amd64 "$ROOTFS_STAGE/usr/local/bin/prism-adblockd"
sudo install -m 0755 dist/prism-ctl-amd64      "$ROOTFS_STAGE/usr/local/bin/prism-ctl"
sudo install -m 0755 os/prism-android          "$ROOTFS_STAGE/usr/local/bin/prism-android"
sudo install -m 0755 os/prism-phosh-session    "$ROOTFS_STAGE/usr/local/bin/prism-phosh-session"

sudo install -d "$ROOTFS_STAGE/etc/adblock" "$ROOTFS_STAGE/opt/prismos/apps/ohos" "$ROOTFS_STAGE/usr/share/applications" "$ROOTFS_STAGE/usr/share/glib-2.0/schemas"
sudo install -m 0644 etc/adblock/blocklist.txt "$ROOTFS_STAGE/etc/adblock/blocklist.txt"
sudo install -m 0644 apps/ohos/org.prismos.sysmonitor.hap "$ROOTFS_STAGE/opt/prismos/apps/ohos/org.prismos.sysmonitor.hap"
sudo install -m 0644 os/prism-adblockd.service "$ROOTFS_STAGE/etc/systemd/system/prism-adblockd.service"
sudo install -d "$ROOTFS_STAGE/etc/systemd/system/multi-user.target.wants"
sudo ln -sf /etc/systemd/system/prism-adblockd.service "$ROOTFS_STAGE/etc/systemd/system/multi-user.target.wants/prism-adblockd.service"

sudo install -d "$ROOTFS_STAGE/etc/systemd/network"
sudo install -m 0644 os/20-wired.network "$ROOTFS_STAGE/etc/systemd/network/20-wired.network"
sudo ln -sf /usr/lib/systemd/system/systemd-networkd.service "$ROOTFS_STAGE/etc/systemd/system/multi-user.target.wants/systemd-networkd.service"

# Install clean Phosh app drawer launchers and GSettings overrides
sudo install -m 0644 os/applications/prismos-terminal.desktop "$ROOTFS_STAGE/usr/share/applications/prismos-terminal.desktop"
sudo install -m 0644 os/applications/prismos-waydroid.desktop "$ROOTFS_STAGE/usr/share/applications/prismos-waydroid.desktop"
sudo install -m 0644 os/applications/prismos-winecfg.desktop  "$ROOTFS_STAGE/usr/share/applications/prismos-winecfg.desktop"
sudo install -m 0644 os/applications/prismos-adblock.desktop  "$ROOTFS_STAGE/usr/share/applications/prismos-adblock.desktop"
sudo install -m 0644 os/99-prismos-phosh.gschema.override     "$ROOTFS_STAGE/usr/share/glib-2.0/schemas/99-prismos-phosh.gschema.override"

sudo chroot "$ROOTFS_STAGE" /bin/bash -c '
  glib-compile-schemas /usr/share/glib-2.0/schemas
  update-desktop-database /usr/share/applications 2>/dev/null || true
'

# Route system DNS to prism-adblockd
sudo rm -f "$ROOTFS_STAGE/etc/resolv.conf"
printf "# PrismOS system-wide non-root DNS adblock\nnameserver 127.0.0.1\n" | sudo tee "$ROOTFS_STAGE/etc/resolv.conf" >/dev/null

# Autologin prism on tty1 (launches Phosh) and root on serial ttyS0 (for QEMU/debug)
sudo install -d "$ROOTFS_STAGE/etc/systemd/system/getty@tty1.service.d" "$ROOTFS_STAGE/etc/systemd/system/serial-getty@ttyS0.service.d"
printf "[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin prism --noclear %%I \$TERM\n" | sudo tee "$ROOTFS_STAGE/etc/systemd/system/getty@tty1.service.d/autologin.conf" >/dev/null
printf "[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin root --keep-baud 115200,38400,9600 %%I \$TERM\n" | sudo tee "$ROOTFS_STAGE/etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf" >/dev/null

# Auto-start Phosh Wayland session when prism logs in on tty1
printf 'if [ "$(tty 2>/dev/null)" = "/dev/tty1" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then\n  exec /usr/local/bin/prism-phosh-session\nfi\n' | sudo tee "$ROOTFS_STAGE/home/prism/.bash_profile" >/dev/null
sudo chroot "$ROOTFS_STAGE" chown prism:prism /home/prism/.bash_profile

sudo install -m 0644 os/motd "$ROOTFS_STAGE/etc/motd"

# Verify real binaries inside rootfs before packing
echo "[4.5/6] Verifying installed runtimes & Phosh desktop inside rootfs..."

sudo chroot "$ROOTFS_STAGE" /bin/bash <<'EOF'
  echo "  phosh      : $(dpkg-query -W -f='${Version}' phosh)"
  echo "  phoc       : $(phoc --version 2>/dev/null || dpkg-query -W -f='${Version}' phoc)"
  echo "  squeekboard: $(dpkg-query -W -f='${Version}' squeekboard)"
  echo "  xwayland   : $(dpkg-query -W -f='${Version}' xwayland)"
  echo "  gnome-sess : $(dpkg-query -W -f='${Version}' gnome-session-bin)"
  echo "  foot       : $(foot --version)"
  echo "  wine       : $(dpkg-query -W -f='${Version}' wine)"
  echo "  waydroid   : $(waydroid --version)"
  echo "  adblockd   : $(ls -lh /usr/local/bin/prism-adblockd)"
  echo "  blocklist  : $(grep -vc '^#' /etc/adblock/blocklist.txt) domains"
EOF

echo "[5/6] Extracting kernel/initrd and building SquashFS..."
mkdir -p iso/boot iso/live
rm -f iso/boot/initramfs.cpio.gz iso/boot/vmlinuz iso/boot/initrd.img iso/live/filesystem.squashfs
sudo cp "$ROOTFS_STAGE"/boot/vmlinuz-* iso/boot/vmlinuz
sudo cp "$ROOTFS_STAGE"/boot/initrd.img-* iso/boot/initrd.img
sudo chown "$(id -u):$(id -g)" iso/boot/vmlinuz iso/boot/initrd.img
chmod 644 iso/boot/vmlinuz iso/boot/initrd.img
sudo rm -rf "$ROOTFS_STAGE"/boot/*

sudo mksquashfs "$ROOTFS_STAGE" "dist/prismos-${VERSION}-rootfs.squashfs" -noappend -comp zstd -Xcompression-level 15 -quiet
sudo chown "$(id -u):$(id -g)" "dist/prismos-${VERSION}-rootfs.squashfs"

echo "[6/6] Building hybrid BIOS+UEFI ISO..."
cp "dist/prismos-${VERSION}-rootfs.squashfs" iso/live/filesystem.squashfs
grub-mkrescue -o "dist/prismos-${VERSION}-hybrid.iso" iso -- -volid PRISMOS_0_3_0 2>&1 | tail -n 5
rm -f iso/live/filesystem.squashfs

(cd dist && sha256sum \
  "prismos-${VERSION}-hybrid.iso" \
  "prismos-${VERSION}-rootfs.squashfs" \
  prism-adblockd-amd64 prism-adblockd-arm64 \
  prism-ctl-amd64 prism-ctl-arm64 \
  prism-init-amd64 prism-init-arm64 > SHA256SUMS)

ls -lh "dist/prismos-${VERSION}-hybrid.iso" "dist/prismos-${VERSION}-rootfs.squashfs"
