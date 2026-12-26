#!/usr/bin/env bash
set -euo pipefail
# PrismOS Atomic A/B In-Place Updater (verifies Ed25519 signature + SHA-256 before slot flip)
RELEASE_DIR="${1:?usage: prismos-update.sh <release-dir> [sysroot]}"
SYSROOT="${2:-/var/lib/prismos}"

echo "[prismos-update] Verifying Ed25519 signature on SHA256SUMS..."
openssl pkeyutl -verify -pubin \
  -inkey "$RELEASE_DIR/prismos-release.pub" \
  -rawin -in "$RELEASE_DIR/SHA256SUMS" \
  -sigfile "$RELEASE_DIR/SHA256SUMS.sig"

echo "[prismos-update] Verifying SHA-256 checksums..."
(cd "$RELEASE_DIR" && sha256sum -c SHA256SUMS >/dev/null)

mkdir -p "$SYSROOT/slot_a" "$SYSROOT/slot_b"
ACTIVE="$(readlink "$SYSROOT/current" 2>/dev/null || echo "slot_a")"
TARGET="slot_b"
[ "$ACTIVE" = "slot_b" ] && TARGET="slot_a"

echo "[prismos-update] Staging rootfs + OTA bundle into $TARGET..."
cp "$RELEASE_DIR"/prismos-*-rootfs.squashfs "$SYSROOT/$TARGET/rootfs.squashfs"
tar -xzf "$RELEASE_DIR"/prismos-*-ota.tar.gz -C "$SYSROOT/$TARGET"

ln -sfn "$TARGET" "$SYSROOT/current.tmp"
mv -Tf "$SYSROOT/current.tmp" "$SYSROOT/current"
echo "[prismos-update] Atomic flip complete: $ACTIVE -> $TARGET"
