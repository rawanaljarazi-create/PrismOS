#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

rm -f apps/ohos/org.vesper.sysmonitor.hap dist/vesper-*
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -ldflags="-s -w" -o dist/prism-init-amd64     ./cmd/vesper-init
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -ldflags="-s -w" -o dist/prism-adblockd-amd64 ./cmd/vesper-adblockd
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -ldflags="-s -w" -o dist/prism-init-arm64     ./cmd/vesper-init
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -ldflags="-s -w" -o dist/prism-adblockd-arm64 ./cmd/vesper-adblockd

python3 tools/make_artifacts.py
cp /workspace/vesper-next-qemu/vmlinuz iso/boot/vmlinuz
chmod 644 iso/boot/vmlinuz

ROOTFS_STAGE="dist/rootfs-stage"
rm -rf "$ROOTFS_STAGE"
mkdir -p "$ROOTFS_STAGE"/{bin,etc/adblock,apps/ohos,installers/android,installers/ios}
cp dist/prism-init-amd64 dist/prism-adblockd-amd64 dist/prism-init-arm64 dist/prism-adblockd-arm64 "$ROOTFS_STAGE/bin/"
cp etc/adblock/blocklist.txt "$ROOTFS_STAGE/etc/adblock/"
cp apps/ohos/org.prismos.sysmonitor.hap "$ROOTFS_STAGE/apps/ohos/"
cp installers/android/vesper-android-setup.sh "$ROOTFS_STAGE/installers/android/prismos-android-setup.sh"
cp installers/ios/VesperCompanionApp.swift "$ROOTFS_STAGE/installers/ios/PrismOSCompanionApp.swift"
mksquashfs "$ROOTFS_STAGE" dist/prismos-0.1.0-rootfs.squashfs -noappend -comp gzip -quiet

grub-mkrescue -o dist/prismos-0.1.0.iso iso -- -volid PRISMOS_0_1_0 2>&1 | tail -n 3
(cd dist && sha256sum prismos-0.1.0.iso prismos-0.1.0-rootfs.squashfs prism-init-amd64 prism-init-arm64 prism-adblockd-amd64 prism-adblockd-arm64 > SHA256SUMS)
ls -lh dist/prismos-0.1.0.iso dist/prismos-0.1.0-rootfs.squashfs
