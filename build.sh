#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

VERSION="0.4.0"
ARCH="amd64"
while [ $# -gt 0 ]; do
  case "$1" in
    --arch)
      ARCH="${2:?missing arch}"
      shift 2
      ;;
    --arch=*)
      ARCH="${1#*=}"
      shift
      ;;
    *)
      echo "Usage: $0 [--arch amd64|arm64]" >&2
      exit 1
      ;;
  esac
done

if [ "$ARCH" != "amd64" ] && [ "$ARCH" != "arm64" ]; then
  echo "Unsupported --arch: $ARCH (expected amd64 or arm64)" >&2
  exit 1
fi

ROOTFS_STAGE="/tmp/prismos-rootfs-stage-${ARCH}"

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

BASE_PKGS="systemd-sysv,libpam-systemd,dbus,dbus-user-session,polkitd,live-boot,initramfs-tools,iproute2,iputils-ping,ca-certificates,curl,dnsutils,sudo,nano,less,procps,kmod,gnupg,netbase,kbd,xkb-data,phosh,phoc,squeekboard,xwayland,foot,wl-clipboard,gnome-session-bin,gnome-session-common,gnome-settings-daemon,libglib2.0-bin,libgl1-mesa-dri,libegl-mesa0,adwaita-icon-theme,librsvg2-common,fonts-dejavu-core,fonts-cantarell,dconf-gsettings-backend,gsettings-desktop-schemas,xdg-utils,desktop-file-utils"

if [ "$ARCH" = "amd64" ]; then
  KERNEL_PKG="linux-image-amd64"
  EXTRA_PKGS=",wine,wine64,lxc,python3,python3-dbus,python3-gi,gir1.2-glib-2.0"
else
  KERNEL_PKG="linux-image-arm64"
  EXTRA_PKGS=""
  # Ensure qemu-aarch64 binfmt is registered for cross-chroot on x86_64 host
  if [ "$(dpkg --print-architecture)" != "arm64" ]; then
    sudo update-binfmts --enable qemu-aarch64 2>/dev/null || true
  fi
fi

echo "[3/6] Bootstrapping Debian Trixie (${ARCH}) rootfs with Phosh + live-boot..."
sudo rm -rf "$ROOTFS_STAGE"
sudo mmdebstrap \
  --architectures="$ARCH" \
  --variant=minbase \
  --aptopt='Apt::Install-Recommends "false"' \
  --include="${BASE_PKGS},${KERNEL_PKG}${EXTRA_PKGS}" \
  trixie "$ROOTFS_STAGE" http://deb.debian.org/debian

echo "[4/6] Configuring user 'prism', Phosh desktop, and runtimes (${ARCH})..."
sudo mount --bind /dev "$ROOTFS_STAGE/dev"
sudo mount --bind /proc "$ROOTFS_STAGE/proc"
sudo mount --bind /sys "$ROOTFS_STAGE/sys"

if [ "$ARCH" = "amd64" ]; then
  sudo curl -fsSL https://repo.waydro.id/waydroid.gpg -o "$ROOTFS_STAGE/usr/share/keyrings/waydroid.gpg"
  echo "deb [signed-by=/usr/share/keyrings/waydroid.gpg] https://repo.waydro.id/ trixie main" | sudo tee "$ROOTFS_STAGE/etc/apt/sources.list.d/waydroid.list" >/dev/null
  sudo chroot "$ROOTFS_STAGE" /bin/bash -euo pipefail -c '
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq --no-install-recommends waydroid
    apt-get clean
    rm -rf /var/lib/apt/lists/*
  '
fi

sudo chroot "$ROOTFS_STAGE" /bin/bash -euo pipefail -c '
  rm -rf /var/lib/apt/lists/* /usr/share/doc/* /usr/share/man/* /usr/share/info/*

  echo "prismos" > /etc/hostname
  printf "127.0.0.1 localhost\n127.0.1.1 prismos\n" > /etc/hosts
  echo "root:prismos" | chpasswd

  if ! id -u prism >/dev/null 2>&1; then
    useradd -m -s /bin/bash -G sudo,video,render,input,audio prism
  fi
  echo "prism:prism" | chpasswd
  echo "prism ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/prism
  chmod 0440 /etc/sudoers.d/prism

  systemctl disable phosh.service 2>/dev/null || true
'

sudo umount -lf "$ROOTFS_STAGE/dev" "$ROOTFS_STAGE/proc" "$ROOTFS_STAGE/sys"

# Install PrismOS binaries, blocklist, services, networking, and Phosh launchers
sudo install -m 0755 "dist/prism-adblockd-${ARCH}" "$ROOTFS_STAGE/usr/local/bin/prism-adblockd"
sudo install -m 0755 "dist/prism-ctl-${ARCH}"      "$ROOTFS_STAGE/usr/local/bin/prism-ctl"
sudo install -m 0755 os/prism-phosh-session         "$ROOTFS_STAGE/usr/local/bin/prism-phosh-session"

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
sudo install -m 0644 os/applications/prismos-adblock.desktop  "$ROOTFS_STAGE/usr/share/applications/prismos-adblock.desktop"
if [ "$ARCH" = "amd64" ]; then
  sudo install -m 0755 os/prism-android "$ROOTFS_STAGE/usr/local/bin/prism-android"
  sudo install -m 0644 os/applications/prismos-waydroid.desktop "$ROOTFS_STAGE/usr/share/applications/prismos-waydroid.desktop"
  sudo install -m 0644 os/applications/prismos-winecfg.desktop  "$ROOTFS_STAGE/usr/share/applications/prismos-winecfg.desktop"
else
  sudo install -d "$ROOTFS_STAGE/etc/phosh"
  sudo install -m 0644 os/phoc-arm64.ini "$ROOTFS_STAGE/etc/phosh/phoc.ini"
fi
sudo install -m 0644 os/99-prismos-phosh.gschema.override "$ROOTFS_STAGE/usr/share/glib-2.0/schemas/99-prismos-phosh.gschema.override"

sudo chroot "$ROOTFS_STAGE" /bin/bash -c '
  glib-compile-schemas /usr/share/glib-2.0/schemas
  update-desktop-database /usr/share/applications 2>/dev/null || true
'

# Route system DNS to prism-adblockd
sudo rm -f "$ROOTFS_STAGE/etc/resolv.conf"
printf "# PrismOS system-wide non-root DNS adblock\nnameserver 127.0.0.1\n" | sudo tee "$ROOTFS_STAGE/etc/resolv.conf" >/dev/null

# Autologin prism on tty1 (launches Phosh) and root on serial console
sudo install -d "$ROOTFS_STAGE/etc/systemd/system/getty@tty1.service.d"
printf "[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin prism --noclear %%I $TERM\n" | sudo tee "$ROOTFS_STAGE/etc/systemd/system/getty@tty1.service.d/autologin.conf" >/dev/null
if [ "$ARCH" = "amd64" ]; then
  SERIAL_TTY="ttyS0"
else
  SERIAL_TTY="ttyAMA0"
fi
sudo install -d "$ROOTFS_STAGE/etc/systemd/system/serial-getty@${SERIAL_TTY}.service.d"
printf "[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin root --keep-baud 115200,38400,9600 %%I $TERM\n" | sudo tee "$ROOTFS_STAGE/etc/systemd/system/serial-getty@${SERIAL_TTY}.service.d/autologin.conf" >/dev/null

# Auto-start Phosh Wayland session when prism logs in on tty1
printf 'if [ "$(tty 2>/dev/null)" = "/dev/tty1" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then\n  exec /usr/local/bin/prism-phosh-session\nfi\n' | sudo tee "$ROOTFS_STAGE/home/prism/.bash_profile" >/dev/null
sudo chroot "$ROOTFS_STAGE" chown prism:prism /home/prism/.bash_profile

sudo install -m 0644 os/motd "$ROOTFS_STAGE/etc/motd"

# Verify real binaries inside rootfs before packing
echo "[4.5/6] Verifying installed runtimes & Phosh desktop (${ARCH}) inside rootfs..."
sudo chroot "$ROOTFS_STAGE" /bin/bash <<'EOF'
  echo "  arch       : $(dpkg --print-architecture)"
  echo "  phosh      : $(dpkg-query -W -f='${Version}' phosh)"
  echo "  phoc       : $(dpkg-query -W -f='${Version}' phoc)"
  echo "  squeekboard: $(dpkg-query -W -f='${Version}' squeekboard)"
  echo "  xwayland   : $(dpkg-query -W -f='${Version}' xwayland)"
  echo "  gnome-sess : $(dpkg-query -W -f='${Version}' gnome-session-bin)"
  echo "  foot       : $(dpkg-query -W -f='${Version}' foot)"
  echo "  adblockd   : $(ls -lh /usr/local/bin/prism-adblockd)"
  echo "  blocklist  : $(grep -vc '^#' /etc/adblock/blocklist.txt) domains"
EOF

if [ "$ARCH" = "amd64" ]; then
  echo "[5/6] Extracting kernel/initrd and building SquashFS (amd64)..."
  mkdir -p iso/boot iso/live
  rm -f iso/boot/initramfs.cpio.gz iso/boot/vmlinuz iso/boot/initrd.img iso/live/filesystem.squashfs
  sudo cp "$ROOTFS_STAGE"/boot/vmlinuz-* iso/boot/vmlinuz
  sudo cp "$ROOTFS_STAGE"/boot/initrd.img-* iso/boot/initrd.img
  sudo chown "$(id -u):$(id -g)" iso/boot/vmlinuz iso/boot/initrd.img
  chmod 644 iso/boot/vmlinuz iso/boot/initrd.img
  sudo rm -rf "$ROOTFS_STAGE"/boot/*

  sudo mksquashfs "$ROOTFS_STAGE" "dist/prismos-${VERSION}-rootfs.squashfs" -noappend -comp zstd -Xcompression-level 15 -quiet
  sudo chown "$(id -u):$(id -g)" "dist/prismos-${VERSION}-rootfs.squashfs"

  echo "[6/6] Building hybrid BIOS+UEFI ISO (amd64)..."
  cp "dist/prismos-${VERSION}-rootfs.squashfs" iso/live/filesystem.squashfs
  grub-mkrescue -o "dist/prismos-${VERSION}-hybrid.iso" iso -- -volid "PRISMOS_${VERSION//./_}" 2>&1 | tail -n 5
  rm -f iso/live/filesystem.squashfs

  ls -lh "dist/prismos-${VERSION}-hybrid.iso" "dist/prismos-${VERSION}-rootfs.squashfs"
else
  echo "[5/6] Extracting ARM64 kernel/initrd and building SquashFS..."
  VM_STAGE="/tmp/prismos-arm64-vm-stage"
  rm -rf "$VM_STAGE"
  mkdir -p "$VM_STAGE/iso/live"
  sudo cp "$ROOTFS_STAGE"/boot/vmlinuz-* "$VM_STAGE/vmlinuz"
  sudo cp "$ROOTFS_STAGE"/boot/initrd.img-* "$VM_STAGE/initrd.img"
  sudo chown "$(id -u):$(id -g)" "$VM_STAGE/vmlinuz" "$VM_STAGE/initrd.img"
  chmod 644 "$VM_STAGE/vmlinuz" "$VM_STAGE/initrd.img"
  sudo rm -rf "$ROOTFS_STAGE"/boot/*

  sudo mksquashfs "$ROOTFS_STAGE" "$VM_STAGE/iso/live/filesystem.squashfs" -noappend -comp zstd -Xcompression-level 15 -quiet
  sudo chown "$(id -u):$(id -g)" "$VM_STAGE/iso/live/filesystem.squashfs"

  echo "[6/6] Packing ARM64 QEMU VM bundle (prismos-${VERSION}-arm64-vm.zip)..."
  xorriso -as mkisofs -R -J -V "PRISMOS_ARM64" -o "$VM_STAGE/prismos-arm64.iso" "$VM_STAGE/iso" 2>&1 | tail -n 5
  rm -rf "$VM_STAGE/iso"

  rm -f "dist/prismos-${VERSION}-arm64-vm.zip"
  (cd "$VM_STAGE" && zip -0 -q "/workspace/vesper-mobile-os/dist/prismos-${VERSION}-arm64-vm.zip" vmlinuz initrd.img prismos-arm64.iso)
  rm -rf "$VM_STAGE"

  ls -lh "dist/prismos-${VERSION}-arm64-vm.zip"
fi
