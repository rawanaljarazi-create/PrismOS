#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:-0.1.0}"
OUT_DIR="releases/prismos-${VERSION}"
KEY_DIR="release-keys"

echo "[1/5] Verifying upstream dist/SHA256SUMS..."
(cd dist && sha256sum -c SHA256SUMS)

echo "[2/5] Preparing durable release directory: ${OUT_DIR}"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR" "$KEY_DIR"

cp "dist/prismos-${VERSION}.iso"              "$OUT_DIR/prismos-${VERSION}-hybrid.iso"
cp "dist/prismos-${VERSION}-rootfs.squashfs"  "$OUT_DIR/prismos-${VERSION}-rootfs.squashfs"
cp dist/prism-init-amd64                      "$OUT_DIR/prism-init-${VERSION}-amd64"
cp dist/prism-init-arm64                      "$OUT_DIR/prism-init-${VERSION}-arm64"
cp dist/prism-adblockd-amd64                  "$OUT_DIR/prism-adblockd-${VERSION}-amd64"
cp dist/prism-adblockd-arm64                  "$OUT_DIR/prism-adblockd-${VERSION}-arm64"

echo "[3/5] Building in-place OTA update archive..."
OTA_STAGE="$(mktemp -d)"
trap 'rm -rf "$OTA_STAGE"' EXIT
mkdir -p "$OTA_STAGE"/{bin,etc/adblock,apps/ohos,installers/android,installers/ios}
cp dist/prism-init-amd64 dist/prism-init-arm64 dist/prism-adblockd-amd64 dist/prism-adblockd-arm64 "$OTA_STAGE/bin/"
cp etc/adblock/blocklist.txt "$OTA_STAGE/etc/adblock/"
cp apps/ohos/org.prismos.sysmonitor.hap "$OTA_STAGE/apps/ohos/"
cp installers/android/vesper-android-setup.sh "$OTA_STAGE/installers/android/"
cp installers/ios/VesperCompanionApp.swift "$OTA_STAGE/installers/ios/"
cp tools/prismos-update.sh "$OTA_STAGE/bin/prismos-update"
tar -czf "$OUT_DIR/prismos-${VERSION}-ota.tar.gz" -C "$OTA_STAGE" .

echo "[4/5] Generating SHA256SUMS & Ed25519 signature..."
if [ ! -f "$KEY_DIR/prismos-release.key" ]; then
  openssl genpkey -algorithm ED25519 -out "$KEY_DIR/prismos-release.key"
  chmod 600 "$KEY_DIR/prismos-release.key"
  openssl pkey -in "$KEY_DIR/prismos-release.key" -pubout -out "$KEY_DIR/prismos-release.pub"
fi
cp "$KEY_DIR/prismos-release.pub" "$OUT_DIR/prismos-release.pub"

(
  cd "$OUT_DIR"
  sha256sum \
    "prismos-${VERSION}-hybrid.iso" \
    "prismos-${VERSION}-rootfs.squashfs" \
    "prismos-${VERSION}-ota.tar.gz" \
    "prism-init-${VERSION}-amd64" \
    "prism-init-${VERSION}-arm64" \
    "prism-adblockd-${VERSION}-amd64" \
    "prism-adblockd-${VERSION}-arm64" > SHA256SUMS
)

openssl pkeyutl -sign -inkey "$KEY_DIR/prismos-release.key" \
  -rawin -in "$OUT_DIR/SHA256SUMS" -out "$OUT_DIR/SHA256SUMS.sig"

echo "[5/5] Verifying signature, checksums & writing release-manifest.json..."
openssl pkeyutl -verify -pubin -inkey "$OUT_DIR/prismos-release.pub" \
  -rawin -in "$OUT_DIR/SHA256SUMS" -sigfile "$OUT_DIR/SHA256SUMS.sig"
(cd "$OUT_DIR" && sha256sum -c SHA256SUMS)

python3 - "$OUT_DIR" "$VERSION" <<'PY'
import hashlib, json, os, sys, datetime
out_dir, ver = sys.argv[1], sys.argv[2]
pub_hash = hashlib.sha256(open(os.path.join(out_dir, "prismos-release.pub"), "rb").read()).hexdigest()[:16]
artifacts = []
with open(os.path.join(out_dir, "SHA256SUMS")) as f:
    for line in f:
        digest, name = line.strip().split("  ", 1)
        size = os.path.getsize(os.path.join(out_dir, name))
        artifacts.append({"name": name, "size_bytes": size, "sha256": digest})
manifest = {
    "product": "PrismOS",
    "version": ver,
    "channel": "alpha",
    "architectures": ["amd64", "arm64"],
    "built_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "signing_algorithm": "Ed25519",
    "signing_key_fingerprint": f"SHA256:{pub_hash}",
    "artifacts": artifacts,
}
with open(os.path.join(out_dir, "release-manifest.json"), "w") as f:
    json.dump(manifest, f, indent=2)
print(f"[OK] Wrote {out_dir}/release-manifest.json (key SHA256:{pub_hash}, {len(artifacts)} signed artifacts)")
PY
