#!/bin/sh
# One UI Linux Switcher (Nura 26.12 & PrismOS 0.4.2 ARM64)
# Runs real upstream Phosh GUI on rooted ARM64 Samsung/Android devices,
# shutting down One UI on switch and restoring One UI reliably on return.
#
# Install & launch:
#   su -c 'curl -fsSL https://raw.githubusercontent.com/rawanaljarazi-create/PrismOS/main/tools/oneui-switcher/oneui-switcher.sh | sh'
#
# License: MIT (see tools/oneui-switcher/CREDITS.md for upstream Nura, PrismOS,
# Zygone GPLv3, and Droidspaces GPLv3 credits).

set -u

VERSION="0.1.0"
REPO_SLUG="rawanaljarazi-create/PrismOS"
RELEASE_TAG="oneui-switcher-0.1.0"
RELEASE_BASE="https://github.com/${REPO_SLUG}/releases/download/${RELEASE_TAG}"
SELF_URL="https://raw.githubusercontent.com/${REPO_SLUG}/main/tools/oneui-switcher/oneui-switcher.sh"

# Pinned rootfs & runtime artifacts with SHA-256 verification
NURA_TARBALL="nura-26.12-arm64-phosh-rootfs.tar.gz"
NURA_URL="${RELEASE_BASE}/${NURA_TARBALL}"
NURA_SHA256="4118fb7232e58907456ec831f2c79ea3c9097a2f1d2037c425b816075ffd070d"
NURA_USER="user"
NURA_UID="10000"

PRISM_TARBALL="prismos-0.4.2-arm64-rootfs.tar.gz"
PRISM_URL="${RELEASE_BASE}/${PRISM_TARBALL}"
PRISM_SHA256="1fe357e19a8f2d3f10e9114e46ad54f1a5cea8edfdd3e573d636e97364b8311a"
PRISM_USER="prism"
PRISM_UID="1000"

ZYGONE_ZIP="zygone-v1.6.0-22575f1.zip"
ZYGONE_URL="https://github.com/ravindu644/zygone/releases/download/v1.6.0/${ZYGONE_ZIP}"
ZYGONE_SHA256="2e378bd1aa5526ca259f58de1f51f471aab52b538f4a96df9500cba9e7b5c32d"

DROIDSPACES_TGZ="droidspaces-v7.6.0-863eed3c.tar.gz"
DROIDSPACES_URL="https://github.com/ravindu644/Droidspaces-OSS/releases/download/v7.6.0/${DROIDSPACES_TGZ}"
DROIDSPACES_SHA256="600736689959a302b31893e20274b63b9c557dfb0f93b3aea566d7a86d2dd4b9"

# Directories (strictly on /data and /sdcard/Download — never touches One UI partitions)
BASE_DIR="/data/local/oneui-switcher"
BIN_DIR="${BASE_DIR}/bin"
SELF_BIN="${BIN_DIR}/oneui-switcher"
ROOTFS_DIR="${BASE_DIR}/rootfs"
CACHE_DIR="${BASE_DIR}/cache"
STATE_DIR="${BASE_DIR}/state"
DATA_LOG_DIR="${BASE_DIR}/logs"
SDCARD_LOG_DIR="/sdcard/Download/oneui-switcher-logs"
ZYGONE_DIR="/data/local/zygone"
ZYGONE_BIN="${ZYGONE_DIR}/bin/zygone"
ZYGONE_GUEST="${ZYGONE_DIR}/guest"
DS_BIN="${BIN_DIR}/droidspaces"

DRY_RUN=0
ASSUME_YES=0
TTY_IN="/dev/tty"

# ANSI colors (disabled if NO_COLOR is set)
if [ -z "${NO_COLOR:-}" ]; then
  C_RESET="$(printf '\033[0m')"
  C_BOLD="$(printf '\033[1m')"
  C_DIM="$(printf '\033[2m')"
  C_RED="$(printf '\033[31m')"
  C_GREEN="$(printf '\033[32m')"
  C_YELLOW="$(printf '\033[33m')"
  C_CYAN="$(printf '\033[36m')"
  C_CLEAR="$(printf '\033[2J\033[H')"
else
  C_RESET=""; C_BOLD=""; C_DIM=""; C_RED=""; C_GREEN=""; C_YELLOW=""; C_CYAN=""; C_CLEAR=""
fi

info()  { printf '%s[INFO]%s %s\n' "$C_CYAN" "$C_RESET" "$*"; }
ok()    { printf '%s[ OK ]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn()  { printf '%s[WARN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
err()   { printf '%s[ERR ]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; }

TTY_REPLY=""
read_tty() {
  _prompt="$1"
  TTY_REPLY=""
  printf '%s' "$_prompt"
  if ( : < "$TTY_IN" ) 2>/dev/null; then
    IFS= read -r TTY_REPLY < "$TTY_IN" || return 1
  else
    IFS= read -r TTY_REPLY || return 1
  fi
}

pause_tty() {
  printf '\n%sPress Enter to continue...%s' "$C_DIM" "$C_RESET"
  if ( : < "$TTY_IN" ) 2>/dev/null; then
    IFS= read -r _dummy < "$TTY_IN" || true
  else
    IFS= read -r _dummy || true
  fi
}

check_arch() {
  _arch="$(uname -m 2>/dev/null || echo unknown)"
  case "$_arch" in
    aarch64|arm64) return 0 ;;
    *)
      if [ "$DRY_RUN" -eq 1 ]; then
        warn "Dry-run on non-ARM64 host ($_arch). Real execution is blocked on non-ARM64 devices."
        return 0
      fi
      err "Unsupported CPU architecture: $_arch (requires arm64 / aarch64)."
      exit 1
      ;;
  esac
}

check_root() {
  if [ "$DRY_RUN" -eq 1 ]; then
    warn "Dry-run mode: skipping root requirement."
    return 0
  fi
  if [ "$(id -u)" -ne 0 ]; then
    err "Root privileges (su) are required."
    printf 'Run from Termux or adb shell as root:\n' >&2
    printf '  su -c "curl -fsSL %s | sh"\n' "$SELF_URL" >&2
    printf 'Or if already installed:\n' >&2
    printf '  su -c "%s"\n' "$SELF_BIN" >&2
    exit 1
  fi
}

ensure_dirs() {
  if [ "$DRY_RUN" -eq 1 ]; then return 0; fi
  mkdir -p "$BIN_DIR" "$ROOTFS_DIR" "$CACHE_DIR" "$STATE_DIR" "$DATA_LOG_DIR"
  if [ -d /sdcard/Download ] && [ -w /sdcard/Download ]; then
    mkdir -p "$SDCARD_LOG_DIR" 2>/dev/null || true
  fi
}

self_install() {
  if [ "$DRY_RUN" -eq 1 ]; then return 0; fi
  ensure_dirs
  if [ -f "$0" ] && [ "$0" != "$SELF_BIN" ] && [ "$0" != "sh" ] && [ "$0" != "-sh" ] && [ "$0" != "bash" ]; then
    cp "$0" "$SELF_BIN" 2>/dev/null || true
    chmod 755 "$SELF_BIN" 2>/dev/null || true
  elif [ ! -x "$SELF_BIN" ]; then
    if command -v curl >/dev/null 2>&1; then
      if curl -fsSL "$SELF_URL" -o "$SELF_BIN.tmp" 2>/dev/null; then mv "$SELF_BIN.tmp" "$SELF_BIN" && chmod 755 "$SELF_BIN"; fi
    fi
  fi
  # Convenience symlinks so user can run 'oneui-switcher' directly
  if [ -x "$SELF_BIN" ]; then
    mkdir -p /data/local/bin 2>/dev/null || true
    ln -sf "$SELF_BIN" /data/local/bin/oneui-switcher 2>/dev/null || true
    if [ -d /data/data/com.termux/files/usr/bin ]; then
      ln -sf "$SELF_BIN" /data/data/com.termux/files/usr/bin/oneui-switcher 2>/dev/null || true
    fi
  fi
}

verify_sha256() {
  _file="$1"
  _expected="$2"
  if [ -z "$_expected" ]; then
    warn "No SHA-256 checksum configured for $_file; skipping verification."
    return 0
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    _got="$(sha256sum "$_file" | awk '{print $1}')"
  elif command -v busybox >/dev/null 2>&1; then
    _got="$(busybox sha256sum "$_file" | awk '{print $1}')"
  else
    warn "sha256sum not found; cannot verify $_file."
    return 0
  fi
  if [ "$_got" != "$_expected" ]; then
    err "SHA-256 mismatch for $_file!"
    err "  Expected: $_expected"
    err "  Got:      $_got"
    return 1
  fi
  ok "SHA-256 verified: $_file"
  return 0
}

download_verified() {
  _url="$1"
  _dest="$2"
  _sha="$3"
  if [ "$DRY_RUN" -eq 1 ]; then
    info "[DRY-RUN] curl -fSL -o $_dest $_url (sha256: $_sha)"
    return 0
  fi
  if ! command -v curl >/dev/null 2>&1; then
    err "curl is required to download components. Install curl (e.g. pkg install curl in Termux)."
    return 1
  fi
  if [ -f "$_dest" ]; then
    if verify_sha256 "$_dest" "$_sha" >/dev/null 2>&1; then
      ok "Using cached verified file: $_dest"
      return 0
    fi
    rm -f "$_dest"
  fi
  info "Downloading $(basename "$_dest")..."
  if ! curl -fL --progress-bar --retry 3 -o "$_dest.part" "$_url"; then
    rm -f "$_dest.part"
    err "Download failed: $_url"
    return 1
  fi
  mv "$_dest.part" "$_dest"
  if ! verify_sha256 "$_dest" "$_sha"; then
    rm -f "$_dest"
    return 1
  fi
  return 0
}

detect_runtime() {
  # 1. systemd-nspawn (only if binary exists AND kernel has PID namespace + cgroups)
  if command -v systemd-nspawn >/dev/null 2>&1 && [ -e /proc/self/ns/pid ] && [ -d /sys/fs/cgroup ]; then
    echo "systemd-nspawn"
    return 0
  fi
  # 2. Droidspaces (if installed and passes kernel check)
  if [ -x "$DS_BIN" ]; then
    if "$DS_BIN" check >/dev/null 2>&1; then
      echo "droidspaces"
      return 0
    fi
  fi
  # 3. Root chroot (with unshare --mount if available) — universal on stock Android vendor kernels
  if command -v unshare >/dev/null 2>&1 && unshare --mount true >/dev/null 2>&1; then
    echo "chroot-unshare"
  else
    echo "chroot"
  fi
}

detect_display_backend() {
  if [ -x "$ZYGONE_BIN" ]; then
    if "$ZYGONE_BIN" check >/dev/null 2>&1; then
      echo "zygone"
      return 0
    fi
  fi
  if [ -e /dev/dri/card0 ]; then
    echo "drm-kms"
    return 0
  fi
  if [ -x "$ZYGONE_BIN" ]; then
    echo "zygone-unverified"
  else
    echo "not-installed"
  fi
}

is_distro_installed() {
  _d="$1"
  [ -d "${ROOTFS_DIR}/${_d}/usr/bin" ] && [ -x "${ROOTFS_DIR}/${_d}/usr/bin/phoc" ]
}

install_zygone() {
  info "Installing Zygone v1.6.0 (native Android Wayland display + One UI takeover)..."
  _zip="${CACHE_DIR}/${ZYGONE_ZIP}"
  download_verified "$ZYGONE_URL" "$_zip" "$ZYGONE_SHA256" || return 1
  if [ "$DRY_RUN" -eq 1 ]; then return 0; fi

  _tmp="${CACHE_DIR}/zygone-extract"
  rm -rf "$_tmp"
  mkdir -p "$_tmp" "${ZYGONE_DIR}/bin"
  if command -v unzip >/dev/null 2>&1; then
    unzip -qo "$_zip" -d "$_tmp"
  elif command -v busybox >/dev/null 2>&1; then
    busybox unzip -qo "$_zip" -d "$_tmp"
  else
    err "unzip is required to extract Zygone. Install unzip (e.g. pkg install unzip in Termux)."
    return 1
  fi

  _found="$(find "$_tmp" -type f -name 'zygone' | head -n 1)"
  if [ -z "$_found" ] || [ ! -f "$_found" ]; then
    err "Could not locate arm64 zygone binary inside $ZYGONE_ZIP."
    return 1
  fi
  cp "$_found" "$ZYGONE_BIN"
  chown 0:0 "$ZYGONE_BIN" 2>/dev/null || true
  chmod 755 "$ZYGONE_BIN"
  rm -rf "$_tmp"
  ok "Zygone installed at $ZYGONE_BIN"
  info "Running zygone check..."
  "$ZYGONE_BIN" check || warn "zygone check reported warnings; see details above."
}

install_droidspaces() {
  info "Installing Droidspaces v7.6.0 static ARM64 container runtime (optional, auto-tested against kernel)..."
  _tgz="${CACHE_DIR}/${DROIDSPACES_TGZ}"
  download_verified "$DROIDSPACES_URL" "$_tgz" "$DROIDSPACES_SHA256" || return 1
  if [ "$DRY_RUN" -eq 1 ]; then return 0; fi

  _tmp="${CACHE_DIR}/ds-extract"
  rm -rf "$_tmp"
  mkdir -p "$_tmp"
  tar -xzf "$_tgz" -C "$_tmp"
  _found="$(find "$_tmp" -type f \( -name 'droidspaces-arm64' -o -name 'droidspaces-aarch64' -o -name 'droidspaces' \) | head -n 1)"
  if [ -n "$_found" ] && [ -f "$_found" ]; then
    cp "$_found" "$DS_BIN"
    chmod 755 "$DS_BIN"
    ok "Droidspaces installed at $DS_BIN"
    if "$DS_BIN" check >/dev/null 2>&1; then
      ok "Kernel supports Droidspaces containers!"
    else
      warn "This vendor kernel lacks some namespace/cgroup features for Droidspaces; switcher will automatically use root chroot."
    fi
  else
    warn "Droidspaces arm64 binary not found in tarball; switcher will use root chroot."
  fi
  rm -rf "$_tmp"
}

install_guest_helpers() {
  _rootfs="$1"
  mkdir -p "${_rootfs}/usr/local/bin" "${_rootfs}/etc/phosh"
  cat > "${_rootfs}/usr/local/bin/back-to-oneui" <<'EOF'
#!/bin/sh
echo "Returning to One UI..."
touch /run/oneui-switcher-return 2>/dev/null || true
pkill -TERM phosh 2>/dev/null || true
pkill -TERM phoc 2>/dev/null || true
exit 0
EOF
  chmod 755 "${_rootfs}/usr/local/bin/back-to-oneui"
  ln -sf /usr/local/bin/back-to-oneui "${_rootfs}/usr/local/bin/oneui-back"

  # Ensure DNS works inside guest
  if [ ! -f "${_rootfs}/etc/resolv.conf" ] || [ ! -s "${_rootfs}/etc/resolv.conf" ]; then
    printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "${_rootfs}/etc/resolv.conf"
  fi
}

install_distro() {
  _d="$1"
  case "$_d" in
    nura)
      _label="Nura v26.12 (ARM64 Phosh)"
      _url="$NURA_URL"
      _file="${CACHE_DIR}/${NURA_TARBALL}"
      _sha="$NURA_SHA256"
      ;;
    prismos)
      _label="PrismOS 0.4.2 (Debian 13 ARM64 Phosh)"
      _url="$PRISM_URL"
      _file="${CACHE_DIR}/${PRISM_TARBALL}"
      _sha="$PRISM_SHA256"
      ;;
    runtime)
      install_zygone
      install_droidspaces
      return 0
      ;;
    all)
      install_zygone
      install_droidspaces
      install_distro nura
      install_distro prismos
      return 0
      ;;
    *)
      err "Unknown install target: $_d (use: nura, prismos, runtime, all)"
      return 1
      ;;
  esac

  ensure_dirs
  if [ ! -x "$ZYGONE_BIN" ]; then
    install_zygone || warn "Zygone install failed; continuing with distro install."
  fi
  if [ ! -x "$DS_BIN" ]; then
    install_droidspaces || true
  fi

  info "Installing $_label..."
  download_verified "$_url" "$_file" "$_sha" || return 1
  if [ "$DRY_RUN" -eq 1 ]; then
    info "[DRY-RUN] Would extract $_file into ${ROOTFS_DIR}/${_d}"
    return 0
  fi

  _dest="${ROOTFS_DIR}/${_d}"
  if [ -d "$_dest" ]; then
    info "Replacing previous ${_d} rootfs at $_dest..."
    unmount_guest "$_dest"
    rm -rf "$_dest"
  fi
  mkdir -p "$_dest"
  info "Extracting rootfs to $_dest (this may take 1-2 minutes on flash storage)..."
  if ! tar -xzf "$_file" -C "$_dest"; then
    err "Extraction failed for $_file (check free space on /data)."
    return 1
  fi
  install_guest_helpers "$_dest"
  rm -f "$_file"
  ok "$_label installed at $_dest"
}

unmount_guest() {
  _rootfs="$1"
  for _sub in run/zygone dev/shm dev/pts dev proc sys; do
    if [ -d "${_rootfs}/${_sub}" ]; then
      umount -l "${_rootfs}/${_sub}" 2>/dev/null || true
    fi
  done
}

sync_log_to_sdcard() {
  _log_path="$1"
  if [ -f "$_log_path" ] && [ -d /sdcard/Download ]; then
    mkdir -p "$SDCARD_LOG_DIR" 2>/dev/null || true
    cp -f "$_log_path" "${SDCARD_LOG_DIR}/$(basename "$_log_path")" 2>/dev/null || true
  fi
}

write_switch_diagnostics() {
  _distro="$1"
  _runtime="$2"
  _display="$3"
  {
    echo "================================================================"
    echo "One UI Linux Switcher v${VERSION} — Switch Diagnostic Log"
    echo "Timestamp: $(date -Iseconds 2>/dev/null || date)"
    echo "Target Distro: ${_distro}"
    echo "Selected Runtime: ${_runtime}"
    echo "Selected Display Backend: ${_display}"
    echo "================================================================"
    echo ""
    echo "--- DEVICE & KERNEL ---"
    uname -a 2>&1 || true
    cat /proc/version 2>&1 || true
    if command -v getprop >/dev/null 2>&1; then
      echo "Model: $(getprop ro.product.model 2>/dev/null)"
      echo "Device: $(getprop ro.product.device 2>/dev/null)"
      echo "Android: $(getprop ro.build.version.release 2>/dev/null) (SDK $(getprop ro.build.version.sdk 2>/dev/null))"
      echo "OneUI/Build: $(getprop ro.build.display.id 2>/dev/null)"
    fi
    echo ""
    echo "--- NAMESPACES & CGROUPS ---"
    ls -la /proc/self/ns/ 2>&1 || echo "(no /proc/self/ns)"
    find /sys/fs/cgroup -maxdepth 1 2>&1 | head -n 20 || echo "(no /sys/fs/cgroup)"
    if [ -r /proc/config.gz ] && command -v zcat >/dev/null 2>&1; then
      zcat /proc/config.gz 2>/dev/null | grep -E 'CONFIG_(PID_NS|UTS_NS|IPC_NS|NET_NS|USER_NS|CGROUPS|CGROUP_PIDS|MEMCG|NAMESPACES|DRM|FB)=' || true
    fi
    echo ""
    echo "--- DISPLAY DEVICES (/dev/fb*, /dev/graphics/*, /dev/dri/*) ---"
    ls -la /dev/fb* /dev/graphics/* /dev/dri/* 2>&1 || true
    echo ""
    echo "--- INPUT DEVICES (/dev/input/*) ---"
    ls -la /dev/input/* 2>&1 || true
    if [ -r /proc/bus/input/devices ]; then
      grep -E '^(I:|N:|H:)' /proc/bus/input/devices 2>&1 || true
    fi
    echo ""
    echo "--- ZYGONE CHECK ---"
    if [ -x "$ZYGONE_BIN" ]; then
      "$ZYGONE_BIN" check 2>&1 || true
    else
      echo "(zygone not installed)"
    fi
    echo ""
    echo "--- GUEST LAUNCH & OUTPUT ---"
  }
}

watch_hwkeys() {
  # Watches for Volume Up + Volume Down held together for 3 seconds using Android getevent
  if ! command -v getevent >/dev/null 2>&1; then
    return 0
  fi
  _vu=0
  _vd=0
  _both_since=0
  getevent -lt 2>/dev/null | while IFS= read -r _line; do
    case "$_line" in
      *KEY_VOLUMEUP*DOWN*)   _vu=1 ;;
      *KEY_VOLUMEUP*UP*)     _vu=0; _both_since=0 ;;
      *KEY_VOLUMEDOWN*DOWN*) _vd=1 ;;
      *KEY_VOLUMEDOWN*UP*)   _vd=0; _both_since=0 ;;
    esac
    if [ "$_vu" -eq 1 ] && [ "$_vd" -eq 1 ]; then
      _now="$(date +%s)"
      if [ "$_both_since" -eq 0 ]; then
        _both_since="$_now"
      elif [ $(( _now - _both_since )) -ge 3 ]; then
        echo "[HWKEY] Volume Up + Volume Down held for 3s -> restoring One UI!"
        touch "${STATE_DIR}/return-requested"
        pkill -TERM -f "/usr/bin/phoc" 2>/dev/null || true
        pkill -TERM -f "/usr/libexec/phosh" 2>/dev/null || true
        if [ -x "$ZYGONE_BIN" ]; then
          "$ZYGONE_BIN" stop 2>/dev/null || true
        fi
        break
      fi
    fi
  done
}

restore_oneui() {
  _mode="${1:-zygone}"
  echo "[RESTORE] Restoring One UI (mode=${_mode}) at $(date -Iseconds 2>/dev/null || date)..."
  # Stop any running guest Phosh/phoc
  pkill -TERM -f "/usr/libexec/phosh" 2>/dev/null || true
  pkill -TERM -f "/usr/bin/phoc" 2>/dev/null || true
  sleep 1
  pkill -KILL -f "/usr/bin/phoc" 2>/dev/null || true

  # Unmount both rootfses safely
  unmount_guest "${ROOTFS_DIR}/nura"
  unmount_guest "${ROOTFS_DIR}/prismos"

  # Stop Zygone takeover if active (Zygone restores netd + Android UI)
  if [ -x "$ZYGONE_BIN" ]; then
    "$ZYGONE_BIN" stop 2>&1 || true
  fi

  # Guarantee Android framework & SurfaceFlinger are started back up
  if [ "$_mode" = "drm-kms" ] || [ "$_mode" = "force" ]; then
    if command -v start >/dev/null 2>&1; then
      start surfaceflinger 2>/dev/null || true
      start zygote 2>/dev/null || true
      start zygote_secondary 2>/dev/null || true
      start 2>/dev/null || true
    fi
  else
    # Verify zygote came back after zygone stop; if not, call start
    sleep 2
    if ! pidof zygote >/dev/null 2>&1 && ! pidof zygote64 >/dev/null 2>&1; then
      echo "[RESTORE] zygote not yet running after zygone stop; invoking Android 'start'..."
      start surfaceflinger 2>/dev/null || true
      start 2>/dev/null || true
    fi
  fi

  rm -f "${STATE_DIR}/active" "${STATE_DIR}/return-requested" "${STATE_DIR}/hwkey.pid"
  echo "[RESTORE] One UI restore sequence complete."
}

daemon_switch() {
  _distro="$1"
  _log_file="$2"
  _rootfs="${ROOTFS_DIR}/${_distro}"

  case "$_distro" in
    nura)    _guser="$NURA_USER";  _guid="$NURA_UID" ;;
    prismos) _guser="$PRISM_USER"; _guid="$PRISM_UID" ;;
    *)       echo "[ERR] Unknown distro: $_distro"; exit 1 ;;
  esac

  _runtime="$(detect_runtime)"
  _display="$(detect_display_backend)"

  write_switch_diagnostics "$_distro" "$_runtime" "$_display"
  sync_log_to_sdcard "$_log_file"

  if [ "$_display" = "not-installed" ]; then
    echo "[ERR] Neither Zygone nor /dev/dri/card0 is available. Cannot display real GUI."
    echo "[ERR] Run 'oneui-switcher install runtime' first."
    sync_log_to_sdcard "$_log_file"
    exit 1
  fi

  echo "$_distro" > "${STATE_DIR}/active"
  rm -f "${STATE_DIR}/return-requested" "${_rootfs}/run/oneui-switcher-return"

  # Start hardware-key watcher (Vol Up + Vol Down held 3s)
  watch_hwkeys &
  _hw_pid=$!
  echo "$_hw_pid" > "${STATE_DIR}/hwkey.pid"

  # Ensure cleanup & One UI restore on ANY exit
  trap '
    kill "$_hw_pid" 2>/dev/null || true
    restore_oneui "$_display"
    sync_log_to_sdcard "$_log_file"
  ' EXIT INT TERM HUP

  # Step 1: Shut down One UI & prepare real display
  if [ "$_display" = "zygone" ] || [ "$_display" = "zygone-unverified" ]; then
    echo "[DISPLAY] Starting Zygone daemon & takeover (shuts down One UI, exposes native Wayland socket)..."
    "$ZYGONE_BIN" daemon 2>&1 || true
    sleep 1
    "$ZYGONE_BIN" takeover 2>&1 &
    _zygone_pid=$!

    # Wait up to 30s for /data/local/zygone/guest/wayland-0
    _w=0
    while [ ! -S "${ZYGONE_GUEST}/wayland-0" ] && [ "$_w" -lt 30 ]; do
      sleep 1
      _w=$(( _w + 1 ))
    done
    if [ ! -S "${ZYGONE_GUEST}/wayland-0" ]; then
      echo "[ERR] Zygone Wayland socket did not appear at ${ZYGONE_GUEST}/wayland-0 after 30s."
      kill "$_zygone_pid" 2>/dev/null || true
      exit 1
    fi
    chmod 777 "$ZYGONE_GUEST" 2>/dev/null || true
    chmod 666 "${ZYGONE_GUEST}/wayland-0" 2>/dev/null || true
    echo "[DISPLAY] Zygone Wayland socket ready at ${ZYGONE_GUEST}/wayland-0"
  elif [ "$_display" = "drm-kms" ]; then
    echo "[DISPLAY] Stopping One UI & SurfaceFlinger for direct DRM/KMS (/dev/dri/card0)..."
    stop 2>&1 || true
    stop surfaceflinger 2>&1 || true
    sleep 2
  fi

  # Step 2: Mount pseudo-filesystems & display socket into guest
  mkdir -p "${_rootfs}/proc" "${_rootfs}/sys" "${_rootfs}/dev" "${_rootfs}/dev/pts"            "${_rootfs}/dev/shm" "${_rootfs}/run/dbus" "${_rootfs}/run/zygone"            "${_rootfs}/run/user/${_guid}" "${_rootfs}/tmp"
  mount --bind /proc "${_rootfs}/proc" 2>/dev/null || mount -t proc proc "${_rootfs}/proc"
  mount --bind /sys "${_rootfs}/sys" 2>/dev/null || mount -t sysfs sysfs "${_rootfs}/sys"
  mount --bind /dev "${_rootfs}/dev"
  mount --bind /dev/pts "${_rootfs}/dev/pts" 2>/dev/null || true
  mount -t tmpfs -o mode=1777 tmpfs "${_rootfs}/dev/shm" 2>/dev/null || chmod 1777 "${_rootfs}/dev/shm"
  chmod 1777 "${_rootfs}/tmp"
  chown "${_guid}:${_guid}" "${_rootfs}/run/user/${_guid}"
  chmod 700 "${_rootfs}/run/user/${_guid}"
  if [ -d "$ZYGONE_GUEST" ]; then
    mount --bind "$ZYGONE_GUEST" "${_rootfs}/run/zygone"
  fi
  install_guest_helpers "$_rootfs"

  # Write guest launcher script inside rootfs
  if [ "$_display" = "drm-kms" ]; then
    _wlr_backend="drm,libinput"
    _wayland_env=""
  else
    _wlr_backend="wayland"
    _wayland_env="export WAYLAND_DISPLAY=/run/zygone/wayland-0"
  fi

  cat > "${_rootfs}/tmp/oneui-guest-launch.sh" <<EOF
#!/bin/sh
export XDG_RUNTIME_DIR=/run/user/${_guid}
export XDG_SESSION_TYPE=wayland
export XDG_CURRENT_DESKTOP=Phosh:GNOME
export XDG_SESSION_DESKTOP=phosh
export WLR_BACKENDS=${_wlr_backend}
export WLR_RENDERER=pixman
export WLR_NO_HARDWARE_CURSORS=1
export LIBGL_ALWAYS_SOFTWARE=1
export GSK_RENDERER=cairo
export GDK_BACKEND=wayland,x11
export QT_QPA_PLATFORM=wayland
export MOZ_ENABLE_WAYLAND=1
${_wayland_env}
exec dbus-run-session -- /usr/bin/phoc -E "/usr/libexec/phosh --unlocked"
EOF
  chmod 755 "${_rootfs}/tmp/oneui-guest-launch.sh"

  echo "[GUEST] Launching real Phosh desktop for ${_distro} as user '${_guser}' (UID ${_guid}) via ${_runtime}..."
  sync_log_to_sdcard "$_log_file"

  # Step 3: Run guest inside selected container runtime
  if [ "$_runtime" = "systemd-nspawn" ]; then
    systemd-nspawn -D "$_rootfs" --bind="${ZYGONE_GUEST}:/run/zygone"       /bin/sh -c "dbus-daemon --system --fork 2>/dev/null || true; su - ${_guser} -c /tmp/oneui-guest-launch.sh" 2>&1
    _rc=$?
  elif [ "$_runtime" = "chroot-unshare" ]; then
    unshare --mount chroot "$_rootfs"       /bin/sh -c "dbus-daemon --system --fork 2>/dev/null || true; su - ${_guser} -c /tmp/oneui-guest-launch.sh" 2>&1
    _rc=$?
  else
    chroot "$_rootfs"       /bin/sh -c "dbus-daemon --system --fork 2>/dev/null || true; su - ${_guser} -c /tmp/oneui-guest-launch.sh" 2>&1
    _rc=$?
  fi

  echo "[GUEST] Phosh session exited with code ${_rc} at $(date -Iseconds 2>/dev/null || date)"
  sync_log_to_sdcard "$_log_file"
}

cmd_switch() {
  _distro="${1:-}"
  case "$_distro" in
    nura|prismos) ;;
    *)
      err "Usage: oneui-switcher switch <nura|prismos>"
      return 1
      ;;
  esac

  if [ "$DRY_RUN" -eq 1 ]; then
    info "[DRY-RUN] Would detach switcher daemon, log diagnostics, shut down One UI via Zygone takeover, and launch real ${_distro} Phosh GUI."
    return 0
  fi

  if ! is_distro_installed "$_distro"; then
    err "${_distro} is not installed yet. Run: oneui-switcher install ${_distro}"
    return 1
  fi

  _display="$(detect_display_backend)"
  if [ "$_display" = "not-installed" ]; then
    warn "Zygone is not installed yet. Installing Zygone now..."
    install_zygone || return 1
  fi

  ensure_dirs
  _ts="$(date +%Y%m%d-%H%M%S)"
  _log_file="${DATA_LOG_DIR}/switch-${_distro}-${_ts}.log"
  touch "$_log_file"

  info "Switching to ${_distro}..."
  info "One UI will shut down in ~2 seconds. Your terminal will close — this is expected."
  info "Return to One UI anytime:"
  info "  - Hold Volume Down for 5 seconds (Zygone)"
  info "  - OR hold Volume Up + Volume Down together for 3 seconds"
  info "  - OR run 'back-to-oneui' inside the guest terminal"
  info "  - OR reboot the phone (always boots back to One UI)"
  info "Diagnostic log will be saved to: ${SDCARD_LOG_DIR}/switch-${_distro}-${_ts}.log"
  sleep 2

  # Launch completely detached from this terminal so stopping Android/Termux does not kill us
  if command -v setsid >/dev/null 2>&1; then
    _log_out="$_log_file"
    setsid "$SELF_BIN" _daemon-switch "$_distro" "$_log_file" </dev/null >>"$_log_out" 2>&1 &
  elif command -v nohup >/dev/null 2>&1; then
    _log_out="$_log_file"
    nohup "$SELF_BIN" _daemon-switch "$_distro" "$_log_file" </dev/null >>"$_log_out" 2>&1 &
  else
    _log_out="$_log_file"
    "$SELF_BIN" _daemon-switch "$_distro" "$_log_file" </dev/null >>"$_log_out" 2>&1 &
  fi
}

cmd_back() {
  if [ "$DRY_RUN" -eq 1 ]; then
    info "[DRY-RUN] Would stop guest Phosh, unmount guest rootfs, stop Zygone takeover, and restore One UI."
    return 0
  fi
  restore_oneui force
  ok "One UI restore triggered."
}

cmd_status() {
  _arch="$(uname -m 2>/dev/null || echo unknown)"
  _kern="$(uname -r 2>/dev/null || echo unknown)"
  _rt="$(detect_runtime)"
  _disp="$(detect_display_backend)"
  _nura_st="Not installed"
  _prism_st="Not installed"
  is_distro_installed nura && _nura_st="Installed ($(du -sh "${ROOTFS_DIR}/nura" 2>/dev/null | awk '{print $1}'))"
  is_distro_installed prismos && _prism_st="Installed ($(du -sh "${ROOTFS_DIR}/prismos" 2>/dev/null | awk '{print $1}'))"
  _active="One UI (host)"
  if [ -f "${STATE_DIR}/active" ]; then
    _active="$(cat "${STATE_DIR}/active")"
  fi

  printf '%s=== One UI Linux Switcher v%s Status ===%s\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '  Architecture : %s\n' "$_arch"
  printf '  Kernel       : %s\n' "$_kern"
  printf '  Active OS    : %s\n' "$_active"
  printf '  Runtime      : %s\n' "$_rt"
  printf '  Display Path : %s\n' "$_disp"
  printf '  Nura 26.12   : %s\n' "$_nura_st"
  printf '  PrismOS 0.4.2: %s\n' "$_prism_st"
  printf '  Logs (data)  : %s\n' "$DATA_LOG_DIR"
  printf '  Logs (One UI): %s\n' "$SDCARD_LOG_DIR"
  printf '  Display Devs : '
  _devs=""
  for _dev in /dev/fb* /dev/graphics/fb* /dev/dri/*; do [ -e "$_dev" ] && _devs="$_devs $_dev"; done
  printf '%s' "${_devs:- (none)}"
  printf '\n'
}

get_logs_bytes() {
  _total=0
  for _dir in "$DATA_LOG_DIR" "$SDCARD_LOG_DIR"; do
    if [ -d "$_dir" ]; then
      for _f in "$_dir"/switch-*.log; do
        if [ -f "$_f" ]; then
          _sz="$(wc -c < "$_f" 2>/dev/null || echo 0)"
          _total=$(( _total + _sz ))
        fi
      done
    fi
  done
  echo "$_total"
}

get_logs_count() {
  _cnt=0
  for _dir in "$DATA_LOG_DIR" "$SDCARD_LOG_DIR"; do
    if [ -d "$_dir" ]; then
      for _f in "$_dir"/switch-*.log; do
        [ -f "$_f" ] && _cnt=$(( _cnt + 1 ))
      done
    fi
  done
  echo "$_cnt"
}

format_bytes() {
  _b="$1"
  if [ "$_b" -ge 1048576 ]; then
    awk "BEGIN {printf \"%.2f MB\", $_b/1048576}"
  elif [ "$_b" -ge 1024 ]; then
    awk "BEGIN {printf \"%.1f KB\", $_b/1024}"
  else
    printf '%s bytes' "$_b"
  fi
}

cmd_clear_logs() {
  _cnt="$(get_logs_count)"
  _bytes="$(get_logs_bytes)"
  _human="$(format_bytes "$_bytes")"

  if [ "$_cnt" -eq 0 ]; then
    info "No switcher logs found to delete."
    return 0
  fi

  printf 'Switcher logs found: %s file(s), totaling %s\n' "$_cnt" "$_human"
  printf 'Locations (switcher logs ONLY — One UI logs are never touched):\n'
  printf '  - %s/switch-*.log\n' "$DATA_LOG_DIR"
  printf '  - %s/switch-*.log\n' "$SDCARD_LOG_DIR"

  if [ "$ASSUME_YES" -ne 1 ]; then
    read_tty "Delete all switcher logs and free $_human? [y/N]: " || return 1
    case "$TTY_REPLY" in
      y|Y|yes|YES) ;;
      *)
        info "Cancelled. No logs were deleted."
        return 0
        ;;
    esac
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    info "[DRY-RUN] Would delete $_cnt switcher log file(s) and free $_human."
    return 0
  fi

  for _dir in "$DATA_LOG_DIR" "$SDCARD_LOG_DIR"; do
    if [ -d "$_dir" ]; then
      for _f in "$_dir"/switch-*.log; do
        [ -f "$_f" ] && rm -f "$_f"
      done
    fi
  done
  ok "Deleted $_cnt switcher log file(s). Freed $_human."
}

cmd_logs() {
  _sub="${1:-list}"
  case "$_sub" in
    clear)
      cmd_clear_logs
      return $?
      ;;
    latest)
      _latest="$(find "$DATA_LOG_DIR" "$SDCARD_LOG_DIR" -maxdepth 1 -type f -name 'switch-*.log' 2>/dev/null | sort | tail -n 1)"
      if [ -z "$_latest" ]; then
        info "No switcher logs recorded yet."
        return 0
      fi
      printf '%s=== %s ===%s\n' "$C_BOLD" "$_latest" "$C_RESET"
      cat "$_latest"
      return 0
      ;;
    list|*)
      printf '%s=== Switcher Diagnostic Logs ===%s\n' "$C_BOLD" "$C_RESET"
      printf 'One UI accessible folder: %s\n\n' "$SDCARD_LOG_DIR"
      _found=0
      for _f in "$DATA_LOG_DIR"/switch-*.log; do
        if [ -f "$_f" ]; then
          _found=1
          _sz="$(format_bytes "$(wc -c < "$_f" 2>/dev/null || echo 0)")"
          printf '  - %s (%s)\n' "$(basename "$_f")" "$_sz"
        fi
      done
      if [ "$_found" -eq 0 ]; then
        printf '  (No switch logs yet. Run a switch to generate one.)\n'
      fi
      ;;
  esac
}

cmd_remove() {
  _target="${1:-}"
  case "$_target" in
    nura|prismos)
      if [ "$DRY_RUN" -eq 1 ]; then
        info "[DRY-RUN] Would remove ${ROOTFS_DIR}/${_target}"
        return 0
      fi
      unmount_guest "${ROOTFS_DIR}/${_target}"
      rm -rf "${ROOTFS_DIR:?}/${_target:?}"
      ok "Removed ${_target} rootfs."
      ;;
    all)
      if [ "$DRY_RUN" -eq 1 ]; then
        info "[DRY-RUN] Would remove all distros, Zygone, and switcher files."
        return 0
      fi
      unmount_guest "${ROOTFS_DIR}/nura"
      unmount_guest "${ROOTFS_DIR}/prismos"
      if [ -x "$ZYGONE_BIN" ]; then "$ZYGONE_BIN" stop 2>/dev/null || true; fi
      rm -rf "$BASE_DIR" "$ZYGONE_DIR" /data/local/bin/oneui-switcher /data/data/com.termux/files/usr/bin/oneui-switcher
      ok "Uninstalled One UI Linux Switcher and all guest rootfses. One UI was never modified."
      ;;
    *)
      err "Usage: oneui-switcher remove <nura|prismos|all>"
      return 1
      ;;
  esac
}

draw_cui() {
  while true; do
    _arch="$(uname -m 2>/dev/null || echo unknown)"
    _kern="$(uname -r 2>/dev/null || echo unknown)"
    _rt="$(detect_runtime)"
    _disp="$(detect_display_backend)"
    _model="$(getprop ro.product.model 2>/dev/null || hostname 2>/dev/null || echo Device)"
    _nura_badge="${C_RED}NOT INSTALLED${C_RESET}"
    _prism_badge="${C_RED}NOT INSTALLED${C_RESET}"
    is_distro_installed nura && _nura_badge="${C_GREEN}INSTALLED${C_RESET}"
    is_distro_installed prismos && _prism_badge="${C_GREEN}INSTALLED${C_RESET}"
    _log_cnt="$(get_logs_count)"
    _log_sz="$(format_bytes "$(get_logs_bytes)")"

    printf '%s' "$C_CLEAR"
    printf '%s+------------------------------------------------------------+%s\n' "$C_CYAN" "$C_RESET"
    printf '%s|%s  %sONE UI -> LINUX SWITCHER  v%s  (ARM64 Real Phosh GUI)%s   %s|%s\n' "$C_CYAN" "$C_RESET" "$C_BOLD" "$VERSION" "$C_RESET" "$C_CYAN" "$C_RESET"
    printf '%s+------------------------------------------------------------+%s\n' "$C_CYAN" "$C_RESET"
    printf '  Device  : %s (%s, kernel %s)\n' "$_model" "$_arch" "$_kern"
    printf '  Runtime : %s   |   Display: %s\n' "$_rt" "$_disp"
    printf '  Nura    : %s   |   PrismOS: %s\n' "$_nura_badge" "$_prism_badge"
    printf '  Logs    : %s file(s), %s (in /sdcard/Download/oneui-switcher-logs)\n' "$_log_cnt" "$_log_sz"
    printf '%s+------------------------------------------------------------+%s\n' "$C_CYAN" "$C_RESET"
    printf '  %s1)%s Install Nura v26.12         (Alpine/systemd + Phosh, 816 MB)\n' "$C_BOLD" "$C_RESET"
    printf '  %s2)%s Install PrismOS 0.4.2       (Debian 13 + Phosh, 279 MB)\n' "$C_BOLD" "$C_RESET"
    printf '  %s3)%s Switch to Nura v26.12       (Shuts down One UI -> Real GUI)\n' "$C_GREEN" "$C_RESET"
    printf '  %s4)%s Switch to PrismOS 0.4.2     (Shuts down One UI -> Real GUI)\n' "$C_GREEN" "$C_RESET"
    printf '  %s5)%s Return to One UI            (back)\n' "$C_YELLOW" "$C_RESET"
    printf '  %s6)%s System Status & Checks      (status)\n' "$C_BOLD" "$C_RESET"
    printf '  %s7)%s View Switcher Logs          (logs)\n' "$C_BOLD" "$C_RESET"
    printf '  %s8)%s Clear Switcher Logs         (clear-logs, frees storage)\n' "$C_BOLD" "$C_RESET"
    printf '  %s9)%s Remove Distro / Uninstall   (remove)\n' "$C_RED" "$C_RESET"
    printf '  %s0)%s Exit\n' "$C_DIM" "$C_RESET"
    printf '%s+------------------------------------------------------------+%s\n' "$C_CYAN" "$C_RESET"
    printf '  %sReturn keys:%s Vol-Down 5s | Vol-Up+Down 3s | back-to-oneui\n\n' "$C_DIM" "$C_RESET"

    read_tty "Select an option [0-9]: " || break
    _choice="$TTY_REPLY"
    printf '\n'
    case "$_choice" in
      1) install_distro nura; pause_tty ;;
      2) install_distro prismos; pause_tty ;;
      3) cmd_switch nura; pause_tty ;;
      4) cmd_switch prismos; pause_tty ;;
      5) cmd_back; pause_tty ;;
      6) cmd_status; pause_tty ;;
      7)
        cmd_logs list
        printf '\n'
        read_tty "View latest log in full? [y/N]: " || true
        case "$TTY_REPLY" in y|Y) cmd_logs latest ;; esac
        pause_tty
        ;;
      8) cmd_clear_logs; pause_tty ;;
      9)
        read_tty "Remove what? (nura / prismos / all / cancel): " || true
        case "$TTY_REPLY" in
          nura|prismos|all) cmd_remove "$TTY_REPLY" ;;
          *) info "Cancelled." ;;
        esac
        pause_tty
        ;;
      0|q|Q)
        info "Goodbye."
        break
        ;;
      *)
        warn "Invalid choice: $_choice"
        sleep 1
        ;;
    esac
  done
}

show_help() {
  cat <<EOF
One UI Linux Switcher v${VERSION} — Switch rooted ARM64 Android between One UI, Nura 26.12, and PrismOS 0.4.2

Usage:
  oneui-switcher                       Launch interactive full-screen CUI menu
  oneui-switcher install [nura|prismos|runtime|all]
  oneui-switcher switch <nura|prismos> Shut down One UI and launch real Phosh GUI
  oneui-switcher back                  Stop guest and restore One UI
  oneui-switcher status                Show device, runtime, display, and distro status
  oneui-switcher logs [list|latest|clear]
  oneui-switcher clear-logs [-y]       Delete switcher logs (asks confirmation first)
  oneui-switcher remove <nura|prismos|all>
  oneui-switcher help

Flags:
  --dry-run   Simulate actions without modifying the system
  -y, --yes   Skip confirmation prompts (for clear-logs)
EOF
}

# Parse global flags
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    -y|--yes)  ASSUME_YES=1; shift ;;
    *) break ;;
  esac
done

CMD="${1:-}"
[ $# -gt 0 ] && shift

# Internal detached daemon entrypoint
if [ "$CMD" = "_daemon-switch" ]; then
  daemon_switch "${1:-}" "${2:-}"
  exit $?
fi

if [ "$CMD" = "help" ] || [ "$CMD" = "-h" ] || [ "$CMD" = "--help" ]; then
  show_help
  exit 0
fi

check_arch
check_root
self_install

case "$CMD" in
  "")         draw_cui ;;
  install)    install_distro "${1:-all}" ;;
  switch)     cmd_switch "${1:-}" ;;
  back)       cmd_back ;;
  status)     cmd_status ;;
  logs)       cmd_logs "${1:-list}" ;;
  clear-logs) cmd_clear_logs ;;
  remove)     cmd_remove "${1:-}" ;;
  *)
    err "Unknown command: $CMD"
    show_help
    exit 1
    ;;
esac
