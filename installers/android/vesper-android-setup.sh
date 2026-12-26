#!/usr/bin/env bash
# PrismOS Mobile OS - Non-Root Android Host Installer (arm64)
# Runs inside Termux/PRoot or Android companion app without rooting the phone.
set -euo pipefail
INSTALL_DIR="${HOME}/vesper-harmony-os"
mkdir -p "${INSTALL_DIR}"/{bin,etc/adblock,apps/ohos,mnt/games}
echo "[PrismOS] Preparing non-root Linux + OpenHarmony base in ${INSTALL_DIR}..."
echo "[PrismOS] OS-level DNS ad-blocker (vesper-adblockd) covers Android, iOS (iDroid), OpenHarmony, and PC apps."
echo "[PrismOS] Optional bridges: Waydroid (Android container), tiann/iDroid (unencrypted IPAs), Box64/Wine (PC games)."
