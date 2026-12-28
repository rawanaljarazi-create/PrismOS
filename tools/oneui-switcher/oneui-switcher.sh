#!/bin/sh
# One UI Linux Switcher (Nura 26.12 & PrismOS 0.4.2 ARM64)
# Runs real upstream Phosh GUI on rooted ARM64 Samsung/Android devices,
# shutting down One UI on switch and restoring One UI reliably on return.
#
# Install & launch (Termux's curl downloads; the root shell runs it):
#   curl -fsSL https://raw.githubusercontent.com/rawanaljarazi-create/PrismOS/cursor/oneui-switcher-wifi-udev-a05d/tools/oneui-switcher/oneui-switcher.sh | su -c sh
#
# License: MIT (see tools/oneui-switcher/CREDITS.md for upstream Nura, PrismOS,
# Zygone GPLv3, and Droidspaces GPLv3 credits).

set -u
# local is supported by Android mksh and by dash.
# shellcheck disable=SC3043

# Root shells on Android (su -c) do not have Termux's PATH, so curl/unzip from
# Termux are invisible. Put Android's own directories FIRST so start/stop/mount/
# umount/chroot stay Android's toybox tools, then append Termux for curl/unzip/tar.
PATH="/system/bin:/system/xbin:/vendor/bin:/product/bin:${PATH:-}:/data/data/com.termux/files/usr/bin"
export PATH

VERSION="0.2.3"
REPO_SLUG="rawanaljarazi-create/PrismOS"
RELEASE_TAG="oneui-switcher-0.1.0"
RELEASE_BASE="https://github.com/${REPO_SLUG}/releases/download/${RELEASE_TAG}"
# No GitHub release for this branch yet. Self-update and the curl installer
# read the script from the branch itself.
SELF_URL="https://raw.githubusercontent.com/${REPO_SLUG}/cursor/oneui-switcher-wifi-udev-a05d/tools/oneui-switcher/oneui-switcher.sh"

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


# Directories (strictly on /data and /sdcard/Download — never touches One UI partitions)
BASE_DIR="/data/local/oneui-switcher"
BIN_DIR="${BASE_DIR}/bin"
SELF_BIN="${BIN_DIR}/oneui-switcher"
ROOTFS_DIR="${BASE_DIR}/rootfs"
CACHE_DIR="${BASE_DIR}/cache"
STATE_DIR="${BASE_DIR}/state"
DATA_LOG_DIR="${BASE_DIR}/logs"
# /sdcard is often missing inside a root shell; /data/media/0 is the real path.
MEDIA_LOG_DIR="/data/media/0/Download/oneui-switcher-logs"
SDCARD_LOG_DIR="/sdcard/Download/oneui-switcher-logs"
PUBLIC_LOG_DIRS="${MEDIA_LOG_DIR} ${SDCARD_LOG_DIR} /storage/emulated/0/Download/oneui-switcher-logs"
ZYGONE_DIR="/data/local/zygone"
ZYGONE_BIN="${ZYGONE_DIR}/bin/zygone"
ZYGONE_GUEST="${ZYGONE_DIR}/guest"

TERMUX_BIN="/data/data/com.termux/files/usr/bin"
GUEST_PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
ANDROID_INET_GID=3003
ANDROID_NET_RAW_GID=3004
NURA_SAFE_UID=61000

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
  local _prompt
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
  local _arch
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
    printf 'Run from Termux (Termux curl downloads, root runs it):\n' >&2
    printf '  curl -fsSL %s | su -c sh\n' "$SELF_URL" >&2
    printf 'Or if already installed:\n' >&2
    printf '  su -c %s\n' "$SELF_BIN" >&2
    exit 1
  fi
}

ensure_dirs() {
  local _d _parent
  if [ "$DRY_RUN" -eq 1 ]; then return 0; fi
  mkdir -p "$BIN_DIR" "$ROOTFS_DIR" "$CACHE_DIR" "$STATE_DIR" "$DATA_LOG_DIR"
  for _d in $PUBLIC_LOG_DIRS; do
    _parent="$(dirname "$_d")"
    if [ -d "$_parent" ]; then
      mkdir -p "$_d" 2>/dev/null || true
    fi
  done
}

install_termux_shortcuts() {
  # Install short Termux wrapper commands (nura, prism, switcher) that call su.
  # Termux cannot execute /data/local directly, and wrapper scripts in Termux's
  # usr/bin work in all shells while coexisting cleanly with any ~/.bashrc alias.
  local _towner _f
  [ -d "$TERMUX_BIN" ] || return 0
  _towner="$(stat -c '%u:%g' "$TERMUX_BIN" 2>/dev/null || true)"

  cat > "${TERMUX_BIN}/nura" <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
exec su -c '/data/local/oneui-switcher/bin/oneui-switcher switch nura'
EOF

  cat > "${TERMUX_BIN}/prism" <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
exec su -c '/data/local/oneui-switcher/bin/oneui-switcher switch prismos'
EOF

  cat > "${TERMUX_BIN}/switcher" <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
if [ "$#" -eq 0 ]; then
  exec su -c '/data/local/oneui-switcher/bin/oneui-switcher'
fi
_args=""
for _a in "$@"; do
  _q="$(printf '%s' "$_a" | sed "s/'/'\\''/g")"
  _args="${_args} '${_q}'"
done
exec su -c "/data/local/oneui-switcher/bin/oneui-switcher${_args}"
EOF

  # Replace legacy symlink with a working su wrapper for Termux too.
  rm -f "${TERMUX_BIN}/oneui-switcher"
  cp "${TERMUX_BIN}/switcher" "${TERMUX_BIN}/oneui-switcher"

  for _f in nura prism switcher oneui-switcher; do
    chmod 755 "${TERMUX_BIN}/${_f}" 2>/dev/null || true
    if [ -n "$_towner" ]; then
      chown "$_towner" "${TERMUX_BIN}/${_f}" 2>/dev/null || true
    fi
  done
}

self_install() {
  local _self
  if [ "$DRY_RUN" -eq 1 ]; then return 0; fi
  ensure_dirs
  recover_stray_rootfs
  _self="$0"
  if [ -f "$_self" ] && [ "$_self" != "$SELF_BIN" ]; then
    # Run from a real file: install/update the installed copy from it.
    if ! cmp -s "$_self" "$SELF_BIN" 2>/dev/null; then
      cp "$_self" "${SELF_BIN}.tmp" 2>/dev/null && mv "${SELF_BIN}.tmp" "$SELF_BIN" && chmod 755 "$SELF_BIN"
    fi
  elif [ "$_self" != "$SELF_BIN" ]; then
    # Run from a pipe (curl ... | su -c sh): $0 is "sh", so re-download the
    # published script and ALWAYS replace an older installed copy.
    if command -v curl >/dev/null 2>&1; then
      if curl -fsSL "$SELF_URL" -o "${SELF_BIN}.tmp" 2>/dev/null && head -n 1 "${SELF_BIN}.tmp" | grep -q '^#!/bin/sh'; then
        if ! cmp -s "${SELF_BIN}.tmp" "$SELF_BIN" 2>/dev/null; then
          mv "${SELF_BIN}.tmp" "$SELF_BIN" && chmod 755 "$SELF_BIN"
          ok "Installed/updated $SELF_BIN"
        else
          rm -f "${SELF_BIN}.tmp"
        fi
      else
        rm -f "${SELF_BIN}.tmp"
        warn "Could not refresh $SELF_BIN from $SELF_URL"
      fi
    fi
  fi
  chmod 755 "$SELF_BIN" 2>/dev/null || true
  # Convenience symlinks (may be shadowed by PATH; the full path always works)
  if [ -x "$SELF_BIN" ]; then
    mkdir -p /data/local/bin 2>/dev/null || true
    ln -sf "$SELF_BIN" /data/local/bin/oneui-switcher 2>/dev/null || true
    install_termux_shortcuts
  fi
}

verify_sha256() {
  local _file _expected _got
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
  local _url _dest _sha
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
  # The guest always runs in a root chroot. When the kernel allows it, the
  # chroot runs inside a private mount namespace so its mounts never leak to
  # the host and disappear when the switch process exits.
  # systemd-nspawn is not available on Android; Droidspaces is not used.
  if command -v unshare >/dev/null 2>&1 && unshare -m true >/dev/null 2>&1; then
    echo "chroot (private mount namespace)"
  else
    echo "chroot"
  fi
}

detect_display_backend() {
  # Zygone is the only supported display path. There is no raw DRM/KMS
  # fallback: stopping Android by hand can trip RescueParty.
  if [ ! -x "$ZYGONE_BIN" ]; then
    echo "zygone-not-installed"
    return 0
  fi
  if "$ZYGONE_BIN" check >/dev/null 2>&1; then
    echo "zygone"
  else
    echo "zygone-check-failed"
  fi
}

is_distro_installed() {
  local _d
  _d="$1"
  [ -d "${ROOTFS_DIR}/${_d}/usr/bin" ] && [ -x "${ROOTFS_DIR}/${_d}/usr/bin/phoc" ]
}

install_zygone() {
  local _zip _tmp _found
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

# Droidspaces is intentionally not installed or used: the guest runs in a chroot.

guest_uid_of() {
  # Print the UID of user $2 inside rootfs $1
  awk -F: -v u="$2" '$1 == u { print $3; exit }' "${1}/etc/passwd" 2>/dev/null
}

android_uid_taken() {
  local _u
  # True if an installed Android package owns this uid (packages.list: "pkg uid ...")
  _u="$1"
  if [ -r /data/system/packages.list ] && awk -v u="$_u" '$2 == u { f = 1 } END { exit !f }' /data/system/packages.list; then
    return 0
  fi
  return 1
}

chown_tree_id() {
  local _rf _old _new _kind _to _rc _left _p
  # $1 rootfs, $2 old id, $3 new id, $4 u|g.
  # Batch with find -exec so a PrismOS tree owned entirely by uid 1000 does
  # not spawn one chown per file. Never enter proc/sys/dev/run, and bound the
  # walk so a stuck filesystem cannot hang the switch.
  _rf="$1"; _old="$2"; _new="$3"; _kind="$4"
  [ -d "$_rf" ] || return 1
  _to=""
  if command -v timeout >/dev/null 2>&1; then
    _to="timeout 180"
  fi
  _rc=0
  if find "$_rf" -maxdepth 0 -user "$_old" >/dev/null 2>&1; then
    if [ "$_kind" = "u" ]; then
      $_to find "$_rf" -xdev \
        \( -path "${_rf}/proc" -o -path "${_rf}/sys" -o -path "${_rf}/dev" -o -path "${_rf}/run" \) -prune -o \
        -user "$_old" -exec chown -h "$_new" {} +
      _rc=$?
    else
      $_to find "$_rf" -xdev \
        \( -path "${_rf}/proc" -o -path "${_rf}/sys" -o -path "${_rf}/dev" -o -path "${_rf}/run" \) -prune -o \
        -group "$_old" -exec chgrp -h "$_new" {} +
      _rc=$?
    fi
  else
    # Older find without -user/-group: still bound the walk and skip mounts.
    if [ "$_kind" = "u" ]; then
      $_to find "$_rf" -xdev \
        \( -path "${_rf}/proc" -o -path "${_rf}/sys" -o -path "${_rf}/dev" -o -path "${_rf}/run" \) -prune -o \
        -print 2>/dev/null | while IFS= read -r _p; do
          [ "$(stat -c %u "$_p" 2>/dev/null || echo)" = "$_old" ] || continue
          chown -h "$_new" "$_p" 2>/dev/null || true
        done
      _rc=$?
    else
      $_to find "$_rf" -xdev \
        \( -path "${_rf}/proc" -o -path "${_rf}/sys" -o -path "${_rf}/dev" -o -path "${_rf}/run" \) -prune -o \
        -print 2>/dev/null | while IFS= read -r _p; do
          [ "$(stat -c %g "$_p" 2>/dev/null || echo)" = "$_old" ] || continue
          chgrp -h "$_new" "$_p" 2>/dev/null || true
        done
      _rc=$?
    fi
  fi
  if [ "$_rc" -eq 124 ]; then
    warn "Remap of ${_rf} timed out after 180 s; rerun the switch to finish leftover files."
    return 1
  fi
  if [ "$_kind" = "u" ]; then
    _left="$(find "$_rf" -xdev \( -path "${_rf}/proc" -o -path "${_rf}/sys" -o -path "${_rf}/dev" -o -path "${_rf}/run" \) -prune -o -user "$_old" -print 2>/dev/null | head -n 1)"
  else
    _left="$(find "$_rf" -xdev \( -path "${_rf}/proc" -o -path "${_rf}/sys" -o -path "${_rf}/dev" -o -path "${_rf}/run" \) -prune -o -group "$_old" -print 2>/dev/null | head -n 1)"
  fi
  if [ -n "$_left" ]; then
    warn "Remap left ${_kind} ${_old} on ${_left}"
    return 1
  fi
  return 0
}

rewrite_guest_account_ids() {
  local _rf _user _old _new _pmode _gmode
  _rf="$1"; _user="$2"; _old="$3"; _new="$4"
  _pmode="$(stat -c %a "${_rf}/etc/passwd" 2>/dev/null || echo 644)"
  _gmode="$(stat -c %a "${_rf}/etc/group" 2>/dev/null || echo 644)"
  awk -F: -v OFS=: -v g="$_old" -v n="$_new" '$3 == g { $3 = n } { print }' \
    "${_rf}/etc/group" > "${_rf}/etc/group.tmp" && mv "${_rf}/etc/group.tmp" "${_rf}/etc/group"
  chmod "$_gmode" "${_rf}/etc/group" 2>/dev/null || true
  awk -F: -v OFS=: -v u="$_user" -v old="$_old" -v n="$_new" '
    $1 == u {
      if ($3 == old) $3 = n
      if ($4 == old) $4 = n
    }
    { print }
  ' "${_rf}/etc/passwd" > "${_rf}/etc/passwd.tmp" && mv "${_rf}/etc/passwd.tmp" "${_rf}/etc/passwd"
  chmod "$_pmode" "${_rf}/etc/passwd" 2>/dev/null || true
}

prepare_guest_ids() {
  local _rf _d _user _old _cur _new _gid _tries _stamp _files_ok _home _owner _gowner
  # Nura's user is uid/gid 10000 (an Android app uid).
  # PrismOS's user is uid/gid 1000 (Android AID_SYSTEM).
  # The PrismOS tarball also stores the whole tree as uid/gid 1000.
  # Move the guest user to a free high uid (61000+) so it does not share an
  # Android identity. Safe to rerun after an interrupted remap.
  _rf="$1"; _d="$2"
  case "$_d" in
    nura) _user="$NURA_USER"; _old="$NURA_UID" ;;
    prismos) _user="$PRISM_USER"; _old="${PRISM_UID:-1000}" ;;
    *) return 0 ;;
  esac
  _cur="$(guest_uid_of "$_rf" "$_user")"
  [ -n "$_cur" ] || return 0
  _stamp="${_rf}/var/lib/oneui-switcher-remap"
  _gid="$(awk -F: -v u="$_user" '$1 == u { print $4; exit }' "${_rf}/etc/passwd")"

  # 0.2.1 rewrote the account GID and left the UID on the Android id.
  # Finish that partial account remap onto the GID it already chose.
  if [ "$_cur" = "$_old" ] && [ -n "$_gid" ] && [ "$_gid" != "$_old" ] && [ "$_gid" -ge 61000 ] 2>/dev/null && [ "$_gid" -le 62999 ] 2>/dev/null; then
    info "${_d} uid is still ${_old} but gid is already ${_gid}; finishing the previous remap..."
    _files_ok=1
    chown_tree_id "$_rf" "$_old" "$_gid" u || _files_ok=0
    chown_tree_id "$_rf" "$_old" "$_gid" g || _files_ok=0
    if [ "$_files_ok" != "1" ]; then
      warn "${_d} file remap is incomplete; account uid was left unchanged so a rerun can finish."
      return 1
    fi
    rewrite_guest_account_ids "$_rf" "$_user" "$_old" "$_gid"
    mkdir -p "${_rf}/var/lib"
    echo "${_old} ${_gid} done" > "$_stamp" 2>/dev/null || true
    ok "${_d} user '${_user}' now uid $(guest_uid_of "$_rf" "$_user")"
    return 0
  fi

  if [ "$_cur" != "$_old" ]; then
    # Account already moved. Finish any files a previous attempt left on the
    # original uid/gid, including an interrupted walk.
    info "${_d} user '${_user}' is already uid ${_cur}; finishing leftover ownership..."
    chown_tree_id "$_rf" "$_old" "$_cur" u || true
    chown_tree_id "$_rf" "$_old" "$_cur" g || true
    _home="$(awk -F: -v u="$_user" '$1 == u { print $6; exit }' "${_rf}/etc/passwd")"
    if [ -n "$_home" ] && [ -d "${_rf}${_home}" ]; then
      _owner="$(stat -c %u "${_rf}${_home}" 2>/dev/null || echo "$_cur")"
      if [ "$_owner" != "$_cur" ] && [ "$_owner" != "0" ]; then
        info "${_d} home is owned by uid ${_owner}, but ${_user} is uid ${_cur}; fixing ownership..."
        chown_tree_id "$_rf" "$_owner" "$_cur" u || true
        _gowner="$(stat -c %g "${_rf}${_home}" 2>/dev/null || echo "$_cur")"
        if [ "$_gowner" != "$_cur" ] && [ "$_gowner" != "0" ]; then
          chown_tree_id "$_rf" "$_gowner" "$_cur" g || true
        fi
      fi
    fi
    mkdir -p "${_rf}/var/lib"
    echo "${_old} ${_cur} done" > "$_stamp" 2>/dev/null || true
    return 0
  fi
  if [ "$_d" = "nura" ] && [ -r /data/system/packages.list ] && ! android_uid_taken "$_old"; then
    info "Nura uid ${_old} is not used by an Android app; keeping it."
    return 0
  fi
  _new="$NURA_SAFE_UID"
  _tries=0
  while android_uid_taken "$_new" || grep -q ":x:${_new}:" "${_rf}/etc/passwd" 2>/dev/null || grep -q ":x:${_new}:" "${_rf}/etc/group" 2>/dev/null; do
    _new=$(( _new + 1 ))
    _tries=$(( _tries + 1 ))
    if [ "$_tries" -ge 2000 ]; then
      warn "Could not find a free uid for ${_d} user '${_user}'."
      return 1
    fi
  done
  info "${_d} uid ${_old} collides with an Android uid; remapping user '${_user}' to uid ${_new}..."
  mkdir -p "${_rf}/var/lib"
  echo "${_old} ${_new} running" > "$_stamp" 2>/dev/null || true
  _files_ok=1
  chown_tree_id "$_rf" "$_old" "$_new" u || _files_ok=0
  if [ "$_gid" = "$_old" ]; then
    chown_tree_id "$_rf" "$_old" "$_new" g || _files_ok=0
  fi
  if [ "$_files_ok" != "1" ]; then
    warn "${_d} file remap is incomplete; account ids were left unchanged so a rerun can finish."
    return 1
  fi
  rewrite_guest_account_ids "$_rf" "$_user" "$_old" "$_new"
  echo "${_old} ${_new} done" > "$_stamp" 2>/dev/null || true
  ok "${_d} user '${_user}' now uid $(guest_uid_of "$_rf" "$_user")"
}

add_group_member() {
  local _gf _gn _gg _gu
  # $1 group file, $2 group name, $3 gid, $4 user
  _gf="$1"; _gn="$2"; _gg="$3"; _gu="$4"
  [ -f "$_gf" ] || return 0
  if awk -F: -v g="$_gg" '$3 == g { f = 1 } END { exit !f }' "$_gf"; then
    awk -F: -v OFS=: -v g="$_gg" -v u="$_gu" '
      $3 == g {
        n = split($4, m, ",")
        have = 0
        for (i = 1; i <= n; i++) if (m[i] == u) have = 1
        if (!have) $4 = ($4 == "" ? u : $4 "," u)
      }
      { print }
    ' "$_gf" > "${_gf}.tmp" && cat "${_gf}.tmp" > "$_gf" && rm -f "${_gf}.tmp"
  else
    printf '%s:x:%s:%s\n' "$_gn" "$_gg" "$_gu" >> "$_gf"
  fi
}

add_existing_group_member() {
  local _gf _gn _gu
  # $1 group file, $2 group name, $3 user. Only touches groups that exist.
  _gf="$1"; _gn="$2"; _gu="$3"
  [ -f "$_gf" ] || return 0
  awk -F: -v g="$_gn" '$1 == g { f = 1 } END { exit !f }' "$_gf" || return 0
  awk -F: -v OFS=: -v g="$_gn" -v u="$_gu" '
    $1 == g {
      n = split($4, m, ",")
      have = 0
      for (i = 1; i <= n; i++) if (m[i] == u) have = 1
      if (!have) $4 = ($4 == "" ? u : $4 "," u)
    }
    { print }
  ' "$_gf" > "${_gf}.tmp" && cat "${_gf}.tmp" > "$_gf" && rm -f "${_gf}.tmp"
}

configure_guest_permissions() {
  local _rf _guser _gd _pgid _f _deny _found _grp _in
  # The guest has no logind, so polkit never sees the desktop user as an
  # "active" local session and falls back to allow_any/allow_inactive, which
  # deny or ask for an admin password for NetworkManager, UPower, sensors, etc.
  # Allow the guest user those actions with a rules.d rule.
  _rf="$1"; _guser="$2"
  [ -n "$_guser" ] || return 0

  for _grp in bluetooth netdev plugdev; do
    add_existing_group_member "${_rf}/etc/group" "$_grp" "$_guser"
  done
  _in="$(awk -F: -v u="$_guser" '$4 == u || index("," $4 ",", "," u ",") { printf "%s ", $1 }' "${_rf}/etc/group" 2>/dev/null)"
  echo "[PERM] ${_guser} supplementary groups: ${_in}"

  _gd="${_rf}/etc/polkit-1/rules.d"
  mkdir -p "$_gd"
  _pgid="$(awk -F: '$1 == "polkitd" { print $3; exit }' "${_rf}/etc/group" 2>/dev/null || true)"
  if [ -n "$_pgid" ]; then
    chown "0:${_pgid}" "${_rf}/etc/polkit-1" "$_gd" 2>/dev/null || true
  fi
  chmod 750 "${_rf}/etc/polkit-1" "$_gd" 2>/dev/null || true
  cat > "${_gd}/49-oneui-switcher.rules" <<EOF
// Installed by One UI Linux Switcher. The guest runs without systemd-logind,
// so the desktop user is never an active session. Let it control networking,
// power, Bluetooth, location and sensors without an admin password.
polkit.addRule(function(action, subject) {
    if (subject.user != "${_guser}") {
        return;
    }
    var id = action.id;
    if (id.indexOf("org.freedesktop.NetworkManager.") == 0 ||
        id.indexOf("org.freedesktop.ModemManager1.") == 0 ||
        id.indexOf("org.freedesktop.UPower.") == 0 ||
        id.indexOf("org.freedesktop.upower.") == 0 ||
        id.indexOf("org.bluez.") == 0 ||
        id.indexOf("org.freedesktop.GeoClue2.") == 0 ||
        id.indexOf("net.hadess.SensorProxy.") == 0) {
        return polkit.Result.YES;
    }
    return;
});
EOF
  chmod 644 "${_gd}/49-oneui-switcher.rules" 2>/dev/null || true
  echo "[PERM] polkit rule for '${_guser}' written to /etc/polkit-1/rules.d/49-oneui-switcher.rules"

  # D-Bus policy for org.bluez: report what the guest ships, and always add an
  # explicit allow so the guest user can talk to bluetoothd.
  _deny=0
  _found=0
  for _f in "${_rf}/etc/dbus-1/system.d/bluetooth.conf" "${_rf}/usr/share/dbus-1/system.d/bluetooth.conf"; do
    [ -f "$_f" ] || continue
    _found=1
    if grep -q '<deny[^>]*org\.bluez' "$_f" 2>/dev/null; then
      _deny=1
      echo "[PERM] ${_f#${_rf}} denies some org.bluez access"
    else
      echo "[PERM] ${_f#${_rf}} has no org.bluez deny"
    fi
  done
  [ "$_found" -eq 1 ] || echo "[PERM] no bluetooth.conf in the guest (bluez not installed yet?)"
  mkdir -p "${_rf}/etc/dbus-1/system.d"
  cat > "${_rf}/etc/dbus-1/system.d/49-oneui-switcher-bluez.conf" <<EOF
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-BUS Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <policy user="${_guser}">
    <allow send_destination="org.bluez"/>
    <allow receive_sender="org.bluez"/>
  </policy>
</busconfig>
EOF
  chmod 644 "${_rf}/etc/dbus-1/system.d/49-oneui-switcher-bluez.conf" 2>/dev/null || true
  if [ "$_deny" -eq 1 ]; then
    echo "[PERM] added /etc/dbus-1/system.d/49-oneui-switcher-bluez.conf so '${_guser}' can reach org.bluez"
  else
    echo "[PERM] added explicit org.bluez D-Bus allow for '${_guser}'"
  fi
}

install_guest_helpers() {
  local _rootfs _guser
  _rootfs="$1"
  _guser="${2:-}"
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

# Android only allows network sockets to aid_inet (3003) / aid_net_raw (3004).
if [ -n "$_guser" ]; then
  add_group_member "${_rootfs}/etc/group" aid_inet "$ANDROID_INET_GID" "$_guser"
  add_group_member "${_rootfs}/etc/group" aid_net_raw "$ANDROID_NET_RAW_GID" "$_guser"
fi

# Ensure DNS works inside guest
if [ -L "${_rootfs}/etc/resolv.conf" ] && [ ! -e "${_rootfs}/etc/resolv.conf" ]; then
  rm -f "${_rootfs}/etc/resolv.conf"
fi
if [ ! -e "${_rootfs}/etc/resolv.conf" ] || [ ! -s "${_rootfs}/etc/resolv.conf" ]; then
  printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "${_rootfs}/etc/resolv.conf"
fi
}

recover_stray_rootfs() {
  # 0.1.1 could extract a rootfs into rootfs/storage/... because ensure_dirs
  # overwrote the distro name. Recover a valid PrismOS or Nura tree, otherwise
  # remove the stray directory without crossing mounts.
  local _stray _cand _phoc _kind _dest
  _stray="${ROOTFS_DIR}/storage"
  [ -d "$_stray" ] || return 0
  if [ -n "$(mounts_under "$_stray")" ]; then
    warn "Leaving ${_stray}: something is still mounted under it."
    return 0
  fi
  _cand=""
  _phoc="${_stray}/emulated/0/Download/oneui-switcher-logs/usr/bin/phoc"
  if [ -x "$_phoc" ]; then
    _cand="${_stray}/emulated/0/Download/oneui-switcher-logs"
  else
    _phoc="$(find "$_stray" -xdev -type f -name phoc 2>/dev/null | head -n 1)"
    if [ -n "$_phoc" ]; then
      _cand="$(dirname "$(dirname "$(dirname "$_phoc")")")"
    fi
  fi
  _kind=""
  if [ -n "$_cand" ] && [ -x "${_cand}/usr/bin/phoc" ]; then
    if grep -q '^prism:' "${_cand}/etc/passwd" 2>/dev/null; then
      _kind="prismos"
    elif grep -q '^user:' "${_cand}/etc/passwd" 2>/dev/null; then
      _kind="nura"
    fi
  fi
  if [ -n "$_kind" ] && ! is_distro_installed "$_kind"; then
    _dest="${ROOTFS_DIR}/${_kind}"
    info "Recovering ${_kind} rootfs from stray path ${_cand}..."
    if [ -e "$_dest" ]; then
      safe_rm_rootfs "$_dest" || return 1
    fi
    if mv "$_cand" "$_dest"; then
      prepare_guest_ids "$_dest" "$_kind"
      if [ "$_kind" = "nura" ]; then
        install_guest_helpers "$_dest" "$NURA_USER"
      else
        install_guest_helpers "$_dest" "$PRISM_USER"
      fi
      ok "Recovered ${_kind} at ${_dest}"
    else
      warn "Could not move stray ${_kind} rootfs."
    fi
  fi
  if [ -d "$_stray" ]; then
    info "Removing stray directory ${_stray} left by 0.1.1..."
    safe_rm_rootfs "$_stray" || warn "Could not remove ${_stray}"
  fi
}

install_distro() {
  local _d _label _url _file _sha _dest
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
      return 0
      ;;
    all)
      install_zygone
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

  info "Installing $_label..."
  download_verified "$_url" "$_file" "$_sha" || return 1
  if [ "$DRY_RUN" -eq 1 ]; then
    info "[DRY-RUN] Would extract $_file into ${ROOTFS_DIR}/${_d}"
    return 0
  fi

  _dest="${ROOTFS_DIR}/${_d}"
  if [ -d "$_dest" ]; then
    info "Replacing previous ${_d} rootfs at $_dest..."
    if ! safe_rm_rootfs "$_dest"; then
      return 1
    fi
  fi
  mkdir -p "$_dest"
  info "Extracting rootfs to $_dest (this may take 1-2 minutes on flash storage)..."
  if ! extract_rootfs "$_file" "$_dest"; then
    err "Extraction failed for $_file (check free space on /data)."
    return 1
  fi
  if ! verify_extraction "$_d" "$_dest"; then
    return 1
  fi
  if ! prepare_guest_ids "$_dest" "$_d"; then
    err "Could not remap the ${_d} guest user. The rootfs was left in place so install can be retried."
    return 1
  fi
  case "$_d" in
    nura) install_guest_helpers "$_dest" "$NURA_USER" ;;
    prismos) install_guest_helpers "$_dest" "$PRISM_USER" ;;
  esac
  rm -f "$_file"
  ok "$_label installed at $_dest"
}


extract_rootfs() {
  local _arc _to
  # Preserve numeric ownership, permissions and setuid bits.
  # toybox tar (Android /system/bin/tar) keeps owner and mode when run as root,
  # but prefer GNU tar from Termux or busybox when present.
  _arc="$1"; _to="$2"
  if [ -x "${TERMUX_BIN}/tar" ] && "${TERMUX_BIN}/tar" --version 2>/dev/null | grep -q 'GNU tar'; then
    info "Extracting with Termux GNU tar..."
    "${TERMUX_BIN}/tar" --numeric-owner -xzpf "$_arc" -C "$_to"
    return $?
  fi
  if command -v busybox >/dev/null 2>&1 && busybox tar --help 2>&1 | grep -q 'tar'; then
    info "Extracting with busybox tar..."
    busybox tar -xzpf "$_arc" -C "$_to"
    return $?
  fi
  info "Extracting with $(command -v tar || echo tar)..."
  tar -xzpf "$_arc" -C "$_to" 2>/dev/null || tar -xzf "$_arc" -C "$_to"
}

verify_extraction() {
  local _d _to _own
  _d="$1"; _to="$2"
  if [ ! -x "${_to}/usr/bin/phoc" ]; then
    err "${_d} rootfs is incomplete after extraction (phoc missing)."
    return 1
  fi
  if [ "$_d" = "nura" ]; then
    if [ ! -u "${_to}/usr/bin/su" ]; then
      err "Nura /usr/bin/su lost its setuid bit during extraction; the desktop user cannot be started."
      return 1
    fi
    _own="$(stat -c %u "${_to}/usr/bin/su" 2>/dev/null || echo ?)"
    if [ "$_own" != "0" ]; then
      err "Nura /usr/bin/su is owned by uid ${_own}, expected root. Extraction did not preserve ownership."
      return 1
    fi
  else
    _own="$(stat -c %u "${_to}/etc/passwd" 2>/dev/null || echo ?)"
    if [ "$_own" != "1000" ] && [ "$_own" != "0" ]; then
      warn "PrismOS /etc/passwd owner is uid ${_own} (archive owner is 1000)."
    fi
  fi
  ok "Extraction preserved ownership and permissions for ${_d}."
  return 0
}

mounts_under() {
  local _root
  # Print mount points equal to or below $1 (mount points escape spaces as \\040)
  _root="${1%/}"
  awk -v p="$_root" '
    {
      m = $2
      gsub(/\\040/, " ", m)
      if (m == p || index(m, p "/") == 1) print m
    }
  ' /proc/mounts 2>/dev/null
}

unmount_guest() {
  local _rootfs _tries _left
  # Unmount every mount at or below the rootfs, deepest first, and verify.
  # Returns 1 if anything is still mounted, so callers must not rm -rf.
  _rootfs="$1"
  [ -d "$_rootfs" ] || return 0
  _tries=0
  while [ "$_tries" -lt 6 ]; do
    _left="$(mounts_under "$_rootfs")"
    [ -z "$_left" ] && return 0
    printf '%s\n' "$_left" | awk '{ print length($0), $0 }' | sort -nr | cut -d' ' -f2- | while IFS= read -r _mp; do
      [ -n "$_mp" ] || continue
      umount "$_mp" 2>/dev/null || umount -l "$_mp" 2>/dev/null || true
    done
    _tries=$(( _tries + 1 ))
    [ -n "$(mounts_under "$_rootfs")" ] && sleep 1
  done
  _left="$(mounts_under "$_rootfs")"
  if [ -n "$_left" ]; then
    echo "[ERR] Still mounted under ${_rootfs}:"
    printf '%s\n' "$_left"
    return 1
  fi
  return 0
}

safe_rm_rootfs() {
  local _rootfs
  _rootfs="$1"
  [ -e "$_rootfs" ] || return 0
  case "$_rootfs" in
    "${ROOTFS_DIR}"/*) ;;
    *) err "Refusing to delete unexpected path: $_rootfs"; return 1 ;;
  esac
  if ! unmount_guest "$_rootfs"; then
    err "Refusing to delete ${_rootfs}: mounts remain, and deleting could erase host /dev, /proc or /sys."
    return 1
  fi
  # Final guard: never delete through a mount point.
  if [ -n "$(mounts_under "$_rootfs")" ]; then
    err "Refusing to delete ${_rootfs}: mount check failed."
    return 1
  fi
  rm -rf "$_rootfs"
}

sync_log_to_sdcard() {
  local _log_path _seen _d _parent _real _z
  _log_path="$1"
  [ -f "$_log_path" ] || return 0
  _seen=""
  for _d in $PUBLIC_LOG_DIRS; do
    _parent="$(dirname "$_d")"
    [ -d "$_parent" ] || continue
    mkdir -p "$_d" 2>/dev/null || continue
    # /sdcard and /storage/emulated/0 are usually the same as /data/media/0
    _real="$(readlink -f "$_d" 2>/dev/null || echo "$_d")"
    case " $_seen " in *" $_real "*) continue ;; esac
    _seen="$_seen $_real"
    cp -f "$_log_path" "${_d}/$(basename "$_log_path")" 2>/dev/null || true
    for _z in "${ZYGONE_DIR}/log" "${ZYGONE_DIR}/log.old"; do
      if [ -f "$_z" ]; then
        cp -f "$_z" "${_d}/zygone-$(basename "$_z").txt" 2>/dev/null || true
      fi
    done
    chmod 664 "${_d}"/* 2>/dev/null || true
  done
}

append_guest_daemon_log() {
  local _rf
  for _rf in "${ROOTFS_DIR}/nura" "${ROOTFS_DIR}/prismos"; do
    [ -d "$_rf" ] || continue
    echo ""
    echo "--- GUEST DAEMONS LOG (${_rf}/tmp/oneui-daemons.log) ---"
    if [ -s "${_rf}/tmp/oneui-daemons.log" ]; then
      cat "${_rf}/tmp/oneui-daemons.log" 2>/dev/null || true
    else
      echo "(no guest daemon log)"
    fi
  done
}

append_zygone_log() {
  echo ""
  echo "--- ZYGONE LOG (${ZYGONE_DIR}/log) ---"
  if [ -f "${ZYGONE_DIR}/log" ]; then
    cat "${ZYGONE_DIR}/log" 2>/dev/null || true
  else
    echo "(no ${ZYGONE_DIR}/log)"
  fi
  if [ -f "${ZYGONE_DIR}/log.old" ]; then
    echo "--- ZYGONE LOG (${ZYGONE_DIR}/log.old) ---"
    cat "${ZYGONE_DIR}/log.old" 2>/dev/null || true
  fi
}

write_switch_diagnostics() {
  local _distro _runtime _display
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

escape_app_cgroup() {
  local _pid _cg
  # Move this process out of the Termux app cgroup so Android killing or
  # freezing Termux does not kill the switch.
  _pid="$$"
  for _cg in /sys/fs/cgroup/cgroup.procs \
             /dev/cpuctl/cgroup.procs \
             /dev/cpuset/cgroup.procs \
             /dev/stune/cgroup.procs \
             /acct/cgroup.procs \
             /sys/fs/cgroup/cpu/cgroup.procs \
             /sys/fs/cgroup/freezer/cgroup.procs; do
    if [ -w "$_cg" ]; then
      echo "$_pid" > "$_cg" 2>/dev/null || true
    fi
  done
  echo "[DAEMON] pid ${_pid} cgroup: $(tr '\n' ' ' 2>/dev/null < /proc/self/cgroup)"
}

android_ui_running() {
  pidof zygote >/dev/null 2>&1 \
    || pidof zygote64 >/dev/null 2>&1 \
    || pidof system_server >/dev/null 2>&1 \
    || [ "$(getprop init.svc.zygote 2>/dev/null || true)" = "running" ]
}

proc_cmdline() {
  # Print /proc/<pid>/cmdline with NULs turned into spaces.
  # Empty output means the pid exited, is a kernel thread, or has no cmdline.
  # mksh reports a failed input open on the stderr that is active when the
  # open happens, so stderr must be redirected before the file is opened.
  # Android mksh can read NULs itself; dash cannot, so dash falls back to tr.
  local _file _arg _out
  _file="$1"
  _out=""
  if [ -n "${KSH_VERSION:-}" ]; then
    _arg=""
    while IFS= read -r -d '' _arg || [ -n "$_arg" ]; do
      if [ -z "$_out" ]; then
        _out="$_arg"
      else
        _out="${_out} ${_arg}"
      fi
      _arg=""
    done 2>/dev/null < "$_file"
    printf '%s' "$_out"
  else
    tr '\0' ' ' 2>/dev/null < "$_file" || true
  fi
}

proc_comm() {
  local _comm
  _comm=""
  IFS= read -r _comm 2>/dev/null < "$1" || true
  printf '%s' "$_comm"
}

is_switcher_pid() {
  local _pid="$1" _cmd
  [ -n "$_pid" ] || return 1
  kill -0 "$_pid" 2>/dev/null || return 1
  _cmd="$(proc_cmdline "/proc/${_pid}/cmdline")"
  case "$_cmd" in
    *oneui-switcher*) return 0 ;;
  esac
  return 1
}

guest_proc_is_udev() {
  # True when this process is a guest udevd or udev-worker.
  # $1 is /proc/<pid>, $2 is an optional cmdline already read by the caller.
  local _p _cmd _comm
  _p="$1"
  _cmd="${2:-}"
  if [ -z "$_cmd" ]; then
    _cmd="$(proc_cmdline "${_p}/cmdline")"
  fi
  case "$_cmd" in
    *systemd-udevd*|*udev-worker*|*udevadm*|*udevd*) return 0 ;;
  esac
  _comm="$(proc_comm "${_p}/comm")"
  case "$_comm" in
    systemd-udevd|udevd|udev-worker|udevadm|*udev-worker*) return 0 ;;
  esac
  return 1
}

stop_guest_daemons() {
  # Stop daemons spawned inside guest rootfs so they do not hold mounts open
  # or fight Android's netd/wpa_supplicant when One UI comes back.
  # udev workers can outlive a dead udevd, so both TERM and KILL passes also
  # match udev-worker when /proc/<pid>/root cannot be read.
  local _rf _pid _p _root _pf _cmd _sig
  for _rf in "${ROOTFS_DIR}/nura" "${ROOTFS_DIR}/prismos"; do
    # systemd-udevd pid files, in case an older run left a daemonized udevd.
    for _pf in "${_rf}/run/udev/udevd.pid" "${_rf}/run/udevd.pid" "${_rf}/run/systemd/udevd.pid"; do
      if [ -f "$_pf" ]; then
        _pid="$(cat "$_pf" 2>/dev/null || true)"
        case "$_pid" in
          ''|*[!0-9]*) ;;
          *)
            if [ "$(readlink "/proc/${_pid}/root" 2>/dev/null || true)" = "$_rf" ]; then
              kill -TERM "$_pid" 2>/dev/null || true
            fi
            ;;
        esac
        rm -f "$_pf"
      fi
    done
    if [ -f "${_rf}/run/oneui-daemons.pids" ]; then

      while IFS= read -r _pid; do
        [ -n "$_pid" ] || continue
        kill -TERM "$_pid" 2>/dev/null || true
      done < "${_rf}/run/oneui-daemons.pids"
      rm -f "${_rf}/run/oneui-daemons.pids"
    fi
  done
  for _sig in TERM KILL; do
    for _p in /proc/[0-9]*; do
      _pid="${_p#/proc/}"
      [ "$_pid" = "$$" ] && continue
      [ "$_pid" = "$PPID" ] && continue
      # Kernel threads and processes that exit during the scan have an empty
      # or unreadable cmdline. Skip them before spawning readlink.
      _cmd="$(proc_cmdline "${_p}/cmdline")"
      [ -n "$_cmd" ] || continue
      _root="$(readlink "${_p}/root" 2>/dev/null || true)"
      case "$_root" in
        "${ROOTFS_DIR}/"*)
          kill "-${_sig}" "$_pid" 2>/dev/null || true
          ;;
        '')
          if guest_proc_is_udev "$_p" "$_cmd"; then
            kill "-${_sig}" "$_pid" 2>/dev/null || true
          fi
          ;;
      esac
    done
    [ "$_sig" = "TERM" ] && sleep 1
  done
}

wifi_iface_name() {
  local _wifi
  _wifi=""
  if command -v getprop >/dev/null 2>&1; then
    _wifi="$(getprop wifi.interface 2>/dev/null || true)"
  fi
  case "$_wifi" in
    ''|*[!A-Za-z0-9._-]*) _wifi="wlan0" ;;
  esac
  printf '%s\n' "$_wifi"
}

unblock_wifi_rfkill() {
  local _s _t
  for _s in /sys/class/rfkill/rfkill*; do
    [ -f "${_s}/type" ] || continue
    _t="$(cat "${_s}/type" 2>/dev/null || true)"
    case "$_t" in
      wlan|wifi)
        echo 0 > "${_s}/soft" 2>/dev/null || true
        echo 1 > "${_s}/state" 2>/dev/null || true
        ;;
    esac
  done
}

prepare_wifi_for_guest() {
  # Zygone takeover sets the Wi-Fi interface down and flushes its address.
  # Android may also leave the chip soft-blocked. Bring the interface back
  # before the guest starts NetworkManager.
  local _wifi _i _n
  stop wpa_supplicant 2>/dev/null || true
  stop vendor.wpa_supplicant 2>/dev/null || true
  unblock_wifi_rfkill
  if command -v rfkill >/dev/null 2>&1; then
    rfkill unblock wifi 2>/dev/null || rfkill unblock wlan 2>/dev/null || true
  fi
  _wifi="$(wifi_iface_name)"
  _i=0
  while [ "$_i" -lt 8 ]; do
    [ -d "/sys/class/net/${_wifi}" ] && break
    _i=$(( _i + 1 ))
    sleep 1
  done
  if [ -d "/sys/class/net/${_wifi}" ]; then
    ip link set "$_wifi" down 2>/dev/null || true
    ip addr flush dev "$_wifi" 2>/dev/null || true
    ip link set "$_wifi" up 2>/dev/null || true
    echo "[WIFI] ${_wifi} after takeover: $(cat /sys/class/net/${_wifi}/operstate 2>/dev/null || echo unknown)"
  else
    echo "[WIFI] ${_wifi} is missing after takeover; guest will try to recreate it."
  fi
  for _n in /sys/class/net/*; do
    [ -d "$_n" ] || continue
    if [ -d "${_n}/wireless" ] || [ -d "${_n}/phy80211" ]; then
      ip link set "$(basename "$_n")" up 2>/dev/null || true
    fi
  done
}

restore_android_wifi() {
  # Guest NetworkManager and wpa_supplicant must already be stopped.
  # Hand the interface back to Android and turn Wi-Fi on again.
  local _wifi
  _wifi="$(wifi_iface_name)"
  if [ -d "/sys/class/net/${_wifi}" ]; then
    ip link set "$_wifi" down 2>/dev/null || true
    ip addr flush dev "$_wifi" 2>/dev/null || true
  fi
  unblock_wifi_rfkill
  start wpa_supplicant 2>/dev/null || true
  start vendor.wpa_supplicant 2>/dev/null || true
  if command -v svc >/dev/null 2>&1; then
    svc wifi enable 2>/dev/null || true
  fi
  if command -v cmd >/dev/null 2>&1; then
    cmd wifi set-wifi-enabled enabled 2>/dev/null || true
  fi
  echo "[RESTORE] Android Wi-Fi restore requested for ${_wifi}"
}

watch_android_return() {
  local _rootfs _seen_down _k
  _rootfs="$1"
  _seen_down=0
  while :; do
    if [ -f "${_rootfs}/run/oneui-switcher-return" ] || [ -f "${STATE_DIR}/return-requested" ]; then
      echo "[WATCH] Return to One UI requested."
      _k=0
      while [ "$_k" -lt 4 ]; do
        kill_guest_desktops TERM
        sleep 2
        kill_guest_desktops KILL
        _k=$(( _k + 1 ))
      done
      return 0
    fi
    if android_ui_running; then
      if [ "$_seen_down" -eq 1 ]; then
        sleep 2
        if android_ui_running; then
          echo "[WATCH] Android UI is running again; stopping the guest."
          _k=0
          while [ "$_k" -lt 4 ]; do
            kill_guest_desktops TERM
            sleep 2
            kill_guest_desktops KILL
            _k=$(( _k + 1 ))
          done
          return 0
        fi
      fi
    else
      _seen_down=1
    fi
    sleep 2
  done
}

RESTORED_ONCE=0
kill_guest_desktops() {
  # Stop guest phoc/phosh by executable path. Do not use pkill -f: a pattern
  # can match this switcher, and SIGTERM then aborts restore.
  local _sig="${1:-TERM}" _p _pid _exe _cmd
  for _p in /proc/[0-9]*; do
    _pid="${_p#/proc/}"
    [ "$_pid" = "$$" ] && continue
    [ "$_pid" = "$PPID" ] && continue
    _cmd="$(proc_cmdline "${_p}/cmdline")"
    [ -n "$_cmd" ] || continue
    case "$_cmd" in
      *oneui-switcher*) continue ;;
    esac
    case "$_cmd" in
      /usr/bin/phoc|/usr/bin/phoc\ *|*/usr/bin/phoc|*/usr/bin/phoc\ *|/usr/libexec/phosh|/usr/libexec/phosh\ *|*/usr/libexec/phosh|*/usr/libexec/phosh\ *|phoc|phoc\ *|phosh|phosh\ *)
        kill "-${_sig}" "$_pid" 2>/dev/null || true
        continue
        ;;
    esac
    _exe="$(readlink "${_p}/exe" 2>/dev/null || true)"
    case "$_exe" in
      */phoc|*/phosh)
        kill "-${_sig}" "$_pid" 2>/dev/null || true
        ;;
    esac
  done
}

restore_ip_forward() {
  local _rf _prev
  for _rf in "${ROOTFS_DIR}/nura" "${ROOTFS_DIR}/prismos"; do
    if [ -f "${_rf}/run/oneui-ip_forward.prev" ]; then
      _prev="$(cat "${_rf}/run/oneui-ip_forward.prev" 2>/dev/null || true)"
      case "$_prev" in
        0|1)
          if [ -w /proc/sys/net/ipv4/ip_forward ]; then
            if echo "$_prev" > /proc/sys/net/ipv4/ip_forward 2>/dev/null; then
              echo "[RESTORE] net.ipv4.ip_forward restored to ${_prev}"
            else
              echo "[RESTORE] WARNING: could not restore net.ipv4.ip_forward"
            fi
          fi
          ;;
      esac
      rm -f "${_rf}/run/oneui-ip_forward.prev"
    fi
  done
}

restore_oneui() {
  if [ "$RESTORED_ONCE" -eq 1 ]; then
    return 0
  fi
  trap '' TERM INT
  echo "[RESTORE] Restoring One UI at $(date -Iseconds 2>/dev/null || date)..."
  kill_guest_desktops TERM
  stop_guest_daemons
  restore_ip_forward
  sleep 1
  kill_guest_desktops KILL

  unmount_guest "${ROOTFS_DIR}/nura" || echo "[RESTORE] WARNING: nura mounts remain"
  unmount_guest "${ROOTFS_DIR}/prismos" || echo "[RESTORE] WARNING: prismos mounts remain"

  # Bound zygone stop so a lingering daemon never hangs restore for 200 s.
  if [ -x "$ZYGONE_BIN" ]; then
    if command -v timeout >/dev/null 2>&1; then
      if android_ui_running; then
        timeout 10 "$ZYGONE_BIN" stop 2>&1 || true
      else
        timeout 25 "$ZYGONE_BIN" stop 2>&1 || true
      fi
    else
      "$ZYGONE_BIN" stop 2>&1 || true
    fi
  fi

  sleep 2
  if ! android_ui_running; then
    echo "[RESTORE] Android UI not running after zygone stop; asking Android to start it..."
    start 2>/dev/null || true
  fi
  restore_android_wifi

  rm -f "${STATE_DIR}/active" "${STATE_DIR}/return-requested" "${STATE_DIR}/hwkey.pid" "${STATE_DIR}/daemon.pid"
  RESTORED_ONCE=1
  echo "[RESTORE] One UI restore sequence complete."
}

bind_mount() {
  # Bind $1 onto $2. Android toybox accepts -o bind; try that first, then --bind.
  local _src="$1" _dst="$2" _err
  _err="$(mount -o bind "$_src" "$_dst" 2>&1)" && return 0
  if mount --bind "$_src" "$_dst" 2>/dev/null; then
    return 0
  fi
  echo "[MOUNT] bind ${_src} -> ${_dst} failed: ${_err}"
  return 1
}

mounts_are_private() {
  # Private mounts have no shared:/master: tag on the root mount.
  awk '$5 == "/" { for (i = 7; i <= NF; i++) if ($i ~ /^(shared|master):/) f = 1 } END { exit f }' /proc/self/mountinfo 2>/dev/null
}

make_mounts_private() {
  local _m _bb _err _line
  _try_private() {
    _err="$("$@" 2>&1)" || true
    if mounts_are_private; then
      echo "[RUNTIME] Mount namespace is private ($*)."
      return 0
    fi
    [ -n "$_err" ] && echo "[RUNTIME] $* failed: ${_err}"
    return 1
  }
  for _m in /system/bin/mount /bin/mount; do
    [ -x "$_m" ] || continue
    _try_private "$_m" --make-rprivate / && return 0
    _try_private "$_m" -o rprivate none / && return 0
    _try_private "$_m" -o rprivate / / && return 0
    _try_private "$_m" -o rprivate / && return 0
    _try_private "$_m" --make-rprivate none / && return 0
  done
  for _bb in "$(command -v busybox 2>/dev/null)" /data/adb/ksu/bin/busybox /data/adb/magisk/busybox /system/xbin/busybox; do
    [ -n "$_bb" ] && [ -x "$_bb" ] || continue
    _try_private "$_bb" mount -o rprivate / && return 0
    _try_private "$_bb" mount --make-rprivate / && return 0
  done
  _line="$(awk '$5 == "/" { print; exit }' /proc/self/mountinfo 2>/dev/null || true)"
  echo "[RUNTIME] Could not mark mounts private; guest /dev is a separate tmpfs so nothing is mounted onto Android's /dev."
  [ -n "$_line" ] && echo "[RUNTIME] root mountinfo: ${_line}"
  return 1
}

dev_hex_to_dec() {
  # stat %t/%T are hex. Strip a leading 0x if a tool prints one.
  local _h="$1"
  _h="${_h#0x}"
  _h="${_h#0X}"
  printf '%d' "0x${_h}" 2>/dev/null || echo ""
}

make_guest_node() {
  # $1 rootfs, $2 node name.
  # Recreate the host character device with mknod. Do not leave a regular file:
  # a failed bind used to leave an empty file, and the guest user then got
  # "Permission denied" on /dev/null.
  local _rf="$1" _n="$2" _src="/dev/$2" _maj _min _mode _uid _gid _dst _err
  [ -c "$_src" ] || return 0
  _dst="${_rf}/dev/${_n}"
  rm -f "$_dst"
  set -- $(stat -c '%t %T %a %u %g' "$_src" 2>/dev/null)
  _maj="$(dev_hex_to_dec "${1:-}")"
  _min="$(dev_hex_to_dec "${2:-}")"
  _mode="${3:-666}"
  _uid="${4:-0}"
  _gid="${5:-0}"
  if [ -n "$_maj" ] && [ -n "$_min" ]; then
    _err="$(mknod -m "$_mode" "$_dst" c "$_maj" "$_min" 2>&1)" || true
    if [ -c "$_dst" ]; then
      chown "${_uid}:${_gid}" "$_dst" 2>/dev/null || true
      chmod "$_mode" "$_dst" 2>/dev/null || true
      return 0
    fi
    [ -n "$_err" ] && echo "[DEV] mknod /dev/${_n} failed: ${_err}"
  else
    echo "[DEV] Could not read major/minor of /dev/${_n}"
  fi
  rm -f "$_dst"
  # Bind fallback. Create the mount point only as an empty file if bind needs it,
  # and delete it if the bind does not turn it into a device.
  : > "$_dst"
  if bind_mount "$_src" "$_dst" && [ -c "$_dst" ]; then
    return 0
  fi
  rm -f "$_dst"
  echo "[DEV] Could not create /dev/${_n}"
  return 1
}

guest_dev_ok() {
  # Essential nodes must be character devices, and the guest user must be able
  # to open /dev/null. Root can write a 0644 regular file; the guest user cannot.
  local _rf="$1" _user="$2" _n _bad=0
  for _n in null zero random urandom; do
    if [ ! -c "${_rf}/dev/${_n}" ]; then
      echo "[DEV] /dev/${_n} is not a character device in the guest."
      ls -l "${_rf}/dev/${_n}" 2>&1 | sed 's/^/[DEV] /' || true
      _bad=1
    fi
  done
  if [ ! -d "${_rf}/dev/shm" ]; then
    echo "[DEV] guest /dev/shm is missing."
    _bad=1
  fi
  if [ "$_bad" -eq 0 ] && [ -n "$_user" ] && [ -x "${_rf}/usr/bin/su" -o -x "${_rf}/bin/su" ]; then
    if ! chroot "$_rf" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin \
        /bin/sh -c 'su -s /bin/sh "$1" -c "echo ok >/dev/null && dd if=/dev/zero bs=1 count=1 >/dev/null 2>&1 && test -w /dev/shm"' sh "$_user" >/dev/null 2>&1; then
      # su may be missing or named differently; fall back to permission bits.
      if [ ! -w "${_rf}/dev/null" ]; then
        echo "[DEV] guest /dev/null is not writable."
        _bad=1
      fi
      _mode="$(stat -c '%a' "${_rf}/dev/null" 2>/dev/null || echo 0)"
      case "$_mode" in
        *6|*7) ;;
        *)
          echo "[DEV] guest user cannot write /dev/null (mode ${_mode})."
          _bad=1
          ;;
      esac
    fi
  fi
  [ "$_bad" -eq 0 ]
}

fallback_bind_host_dev() {
  local _rf="$1"
  echo "[DEV] Falling back to binding Android /dev, then adding /dev/shm."
  # Drop the guest tmpfs if it is mounted, so the bind replaces it.
  umount "${_rf}/dev/shm" 2>/dev/null || true
  umount "${_rf}/dev/pts" 2>/dev/null || true
  umount "${_rf}/dev" 2>/dev/null || true
  mkdir -p "${_rf}/dev"
  if ! bind_mount /dev "${_rf}/dev"; then
    echo "[DEV] Could not bind Android /dev."
    return 1
  fi
  mkdir -p "${_rf}/dev/shm" "${_rf}/dev/pts"
  mount -t tmpfs -o mode=1777 tmpfs "${_rf}/dev/shm" 2>/dev/null || chmod 1777 "${_rf}/dev/shm" 2>/dev/null || true
  chmod 1777 "${_rf}/dev/shm" 2>/dev/null || true
  return 0
}

setup_guest_dev() {
  # Give the guest its own tmpfs /dev. Binding Android's /dev hid /dev/shm
  # (Android has none), and wlroots needs shm for keymaps.
  local _rf="$1" _user="${2:-}" _n
  mkdir -p "${_rf}/dev"
  if ! mount -t tmpfs -o mode=755,nosuid tmpfs "${_rf}/dev"; then
    echo "[DEV] tmpfs on guest /dev failed."
    fallback_bind_host_dev "$_rf" || return 1
    guest_dev_ok "$_rf" "$_user" || return 1
    ls -l "${_rf}/dev" "${_rf}/dev/shm" 2>&1 | sed 's/^/[DEV] /' || true
    return 0
  fi
  mkdir -p "${_rf}/dev/pts" "${_rf}/dev/shm"
  for _n in null zero full random urandom tty ptmx fuse binder hwbinder vndbinder ashmem uinput rfkill uhid; do
    make_guest_node "$_rf" "$_n" || true
  done
  ln -sf /proc/self/fd "${_rf}/dev/fd"
  ln -sf /proc/self/fd/0 "${_rf}/dev/stdin"
  ln -sf /proc/self/fd/1 "${_rf}/dev/stdout"
  ln -sf /proc/self/fd/2 "${_rf}/dev/stderr"
  mount -t devpts -o mode=0620,ptmxmode=0666,newinstance devpts "${_rf}/dev/pts" 2>/dev/null \
    || mount -t devpts -o mode=0620 devpts "${_rf}/dev/pts" 2>/dev/null \
    || bind_mount /dev/pts "${_rf}/dev/pts" 2>/dev/null \
    || echo "[DEV] Could not mount devpts"
  if [ -c "${_rf}/dev/pts/ptmx" ] && [ ! -c "${_rf}/dev/ptmx" ]; then
    rm -f "${_rf}/dev/ptmx"
    ln -sf pts/ptmx "${_rf}/dev/ptmx"
  elif [ ! -c "${_rf}/dev/ptmx" ] && [ -c /dev/ptmx ]; then
    make_guest_node "$_rf" ptmx || true
  fi
  mount -t tmpfs -o mode=1777 tmpfs "${_rf}/dev/shm" || echo "[DEV] Could not mount guest /dev/shm"
  chmod 1777 "${_rf}/dev/shm" 2>/dev/null || true
  # Never leave empty regular files where a device node should be.
  for _n in null zero full random urandom tty ptmx fuse binder hwbinder vndbinder ashmem uinput; do
    if [ -f "${_rf}/dev/${_n}" ] && [ ! -c "${_rf}/dev/${_n}" ] && [ ! -L "${_rf}/dev/${_n}" ]; then
      echo "[DEV] Removing leftover regular file /dev/${_n}"
      rm -f "${_rf}/dev/${_n}"
    fi
  done
  # Optional sensor/camera/GPU nodes if exposed on host kernel (non-fatal)
  for _n in iio:device0 iio:device1 iio:device2 iio:device3 video0 video1 video2 video3 media0; do
    [ -c "/dev/${_n}" ] && make_guest_node "$_rf" "$_n" || true
  done
  if [ -d /dev/dri ]; then
    mkdir -p "${_rf}/dev/dri"
    for _n in card0 renderD128; do
      [ -c "/dev/dri/${_n}" ] && make_guest_node "$_rf" "dri/${_n}" || true
    done
  fi
  if ! guest_dev_ok "$_rf" "$_user"; then
    fallback_bind_host_dev "$_rf" || return 1
  fi
  if ! guest_dev_ok "$_rf" "$_user"; then
    echo "[DEV] Guest /dev is still unusable."
    ls -l "${_rf}/dev" 2>&1 | sed 's/^/[DEV] /' || true
    return 1
  fi
  echo "[DEV] Guest /dev verified."
  ls -l "${_rf}/dev" "${_rf}/dev/shm" 2>&1 | sed 's/^/[DEV] /' || true
  return 0
}

prepare_guest_dbus() {
  local _rf="$1" _mgid _h
  mkdir -p "${_rf}/run/dbus" "${_rf}/var/lib/dbus"
  rm -f "${_rf}/run/dbus/pid" "${_rf}/run/dbus/dbus.pid" "${_rf}/run/dbus/system_bus_socket"
  chown 0:0 "${_rf}/run/dbus" 2>/dev/null || true
  chmod 755 "${_rf}/run/dbus" 2>/dev/null || true
  if [ ! -s "${_rf}/etc/machine-id" ]; then
    if [ -s "${_rf}/var/lib/dbus/machine-id" ]; then
      cp "${_rf}/var/lib/dbus/machine-id" "${_rf}/etc/machine-id"
    else
      tr -dc 'a-f0-9' 2>/dev/null < /dev/urandom | head -c 32 > "${_rf}/etc/machine-id" || true
      echo >> "${_rf}/etc/machine-id"
      cp "${_rf}/etc/machine-id" "${_rf}/var/lib/dbus/machine-id" 2>/dev/null || true
    fi
  fi
  _mgid="$(awk -F: '$1 == "messagebus" { print $3; exit }' "${_rf}/etc/group" 2>/dev/null || true)"
  if [ -n "$_mgid" ]; then
    for _h in "${_rf}/usr/libexec/dbus-daemon-launch-helper" "${_rf}/usr/lib/dbus-1.0/dbus-daemon-launch-helper"; do
      if [ -f "$_h" ]; then
        chown "0:${_mgid}" "$_h" 2>/dev/null || true
        chmod 4750 "$_h" 2>/dev/null || true
      fi
    done
  else
    echo "[DBUS] guest has no messagebus group; system bus activation may fail"
  fi
}

ensure_guest_packages() {
  # Install missing core hardware/network daemons while Android networking is
  # still up (before Zygone takeover). Non-fatal if offline.
  local _rf="$1" _distro="$2" _stamp _need=0 _b _to
  _stamp="${_rf}/var/lib/oneui-switcher-pkgs-0.2.0"
  [ -f "$_stamp" ] && return 0
  if [ "$_distro" = "prismos" ] && [ -x "${_rf}/usr/bin/apt-get" ]; then
    for _b in NetworkManager wpa_supplicant bluetoothd ModemManager geoclue iio-sensor-proxy; do
      if [ ! -x "${_rf}/usr/sbin/${_b}" ] && [ ! -x "${_rf}/usr/bin/${_b}" ] \
         && [ ! -x "${_rf}/usr/libexec/${_b}" ] && [ ! -x "${_rf}/usr/lib/bluetooth/${_b}" ] \
         && [ ! -x "${_rf}/usr/libexec/bluetooth/${_b}" ]; then
        _need=1
        break
      fi
    done
    if [ "$_need" -eq 1 ]; then
      echo "[PKGS] Installing missing PrismOS daemons while Android network is up..."
      if [ ! -s "${_rf}/etc/resolv.conf" ]; then
        printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "${_rf}/etc/resolv.conf"
      fi
      # Bound apt so a slow mirror cannot hold the switch forever (10 minutes).
      _to=""
      if command -v timeout >/dev/null 2>&1; then _to="timeout 600"; fi
      if $_to chroot "$_rf" /usr/bin/env -i PATH="$GUEST_PATH" HOME=/root DEBIAN_FRONTEND=noninteractive \
          /bin/sh -c 'apt-get -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 -o Acquire::Retries=1 update -qq && apt-get -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 -o Acquire::Retries=1 install -y --no-install-recommends network-manager wpasupplicant dnsmasq-base modemmanager bluez upower geoclue-2.0 iio-sensor-proxy dconf-service dconf-cli libnotify-bin rfkill' 2>&1; then
        mkdir -p "${_rf}/var/lib"
        touch "$_stamp"
        echo "[PKGS] PrismOS daemon packages installed."
      else
        echo "[PKGS] WARNING: Could not install PrismOS packages (offline, apt error, or timed out after 600 s); continuing."
      fi
    else
      mkdir -p "${_rf}/var/lib"
      touch "$_stamp"
    fi
  else
    mkdir -p "${_rf}/var/lib"
    touch "$_stamp"
  fi
}

configure_guest_services() {
  local _rf="$1"
  mkdir -p "${_rf}/etc/NetworkManager/conf.d" "${_rf}/etc/NetworkManager/system-connections" \
           "${_rf}/run/NetworkManager" "${_rf}/run/wpa_supplicant" "${_rf}/var/lib/NetworkManager" \
           "${_rf}/var/lib/upower" "${_rf}/var/lib/bluetooth"
  cat > "${_rf}/etc/NetworkManager/conf.d/99-oneui-switcher.conf" <<'EOF'
[main]
dhcp=internal
dns=default

[device]
wifi.scan-rand-mac-address=no

[keyfile]
unmanaged-devices=none
EOF

  if [ -f "${_rf}/etc/geoclue/geoclue.conf" ]; then
    if ! grep -q '^\[phosh\]' "${_rf}/etc/geoclue/geoclue.conf" 2>/dev/null; then
      cat >> "${_rf}/etc/geoclue/geoclue.conf" <<'EOF'

[phosh]
allowed=true
system=true
users=

[org.gnome.Maps]
allowed=true
system=false
users=
EOF
    fi
  fi

  cat > "${_rf}/tmp/oneui-start-daemons.sh" <<'EOF'
#!/bin/sh
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
# systemd udevadm trigger/settle/control refuse to run in a chroot unless this is set.
export SYSTEMD_IGNORE_CHROOT=1
LOG=/tmp/oneui-daemons.log
PIDS=/run/oneui-daemons.pids
: > "$LOG"
: > "$PIDS"

start_bg() {
  _name="$1"; shift
  if [ -x "$1" ]; then
    echo "[DAEMON] starting ${_name}: $*" >> "$LOG"
    "$@" >> "$LOG" 2>&1 &
    echo "$!" >> "$PIDS"
  else
    echo "[DAEMON] ${_name} not installed ($1)" >> "$LOG"
  fi
}

echo "[DBUS] starting system bus"
/usr/bin/dbus-daemon --system --fork >> "$LOG" 2>&1 || echo "[DBUS] system bus failed"
sleep 1

# Bound workers so a leftover udevd cannot fill the process table.
# --resolve-names=never avoids hangs on missing systemd userdb in the chroot.
for _u in /usr/lib/systemd/systemd-udevd /lib/systemd/systemd-udevd /sbin/udevd /usr/bin/udevd; do
  if [ -x "$_u" ]; then
    # No --daemon: that forks and the recorded pid would be the parent that exits.
    start_bg udevd "$_u" --children-max=8 --event-timeout=30 --resolve-names=never
    break
  fi
done

_w=0
while [ "$_w" -lt 10 ]; do
  if [ -S /run/udev/control ] || [ -S /run/udev/io.systemd.Udev ]; then
    break
  fi
  _w=$(( _w + 1 ))
  sleep 1
done

# Coldplug existing devices. udevadm trigger is a no-op in a chroot unless
# SYSTEMD_IGNORE_CHROOT=1. Fall back to writing sysfs uevent files.
if command -v udevadm >/dev/null 2>&1; then
  udevadm trigger --action=add --subsystem-match=net --subsystem-match=power_supply --subsystem-match=rfkill --subsystem-match=bluetooth --subsystem-match=iio >> "$LOG" 2>&1 || true
  udevadm settle --timeout=15 >> "$LOG" 2>&1 || true
fi
# Always replay add events for the devices NetworkManager and the desktop need.
# A previous guest run can leave /run/udev/data behind, and trigger is ignored
# in a chroot when SYSTEMD_IGNORE_CHROOT is unset.
echo "[UDEV] coldplug net/rfkill/power/bluetooth/iio via sysfs uevents" >> "$LOG"
for _cls in net rfkill power_supply bluetooth; do
  for _d in /sys/class/${_cls}/*; do
    [ -f "${_d}/uevent" ] && echo add > "${_d}/uevent" 2>/dev/null || true
  done
done
for _d in /sys/bus/iio/devices/*; do
  [ -f "${_d}/uevent" ] && echo add > "${_d}/uevent" 2>/dev/null || true
done
if command -v udevadm >/dev/null 2>&1; then
  udevadm settle --timeout=15 >> "$LOG" 2>&1 || true
else
  sleep 2
fi

if command -v rfkill >/dev/null 2>&1; then
  rfkill unblock all >> "$LOG" 2>&1 || true
fi
for _s in /sys/class/rfkill/rfkill*; do
  [ -f "${_s}/type" ] || continue
  _t="$(cat "${_s}/type" 2>/dev/null || true)"
  case "$_t" in
    wlan|wifi)
      echo 0 > "${_s}/soft" 2>/dev/null || true
      echo 1 > "${_s}/state" 2>/dev/null || true
      ;;
  esac
done

# Recreate a missing Wi-Fi interface from its phy when the driver dropped it.
_wifi=""
for _n in /sys/class/net/*; do
  [ -d "$_n" ] || continue
  if [ -d "${_n}/wireless" ] || [ -d "${_n}/phy80211" ]; then
    _wifi="$(basename "$_n")"
    break
  fi
done
if [ -z "$_wifi" ] && [ -d /sys/class/ieee80211 ]; then
  for _phy in /sys/class/ieee80211/*; do
    [ -d "$_phy" ] || continue
    if command -v iw >/dev/null 2>&1; then
      iw phy "$(basename "$_phy")" interface add wlan0 type managed >> "$LOG" 2>&1 || true
    fi
    break
  done
fi
for _n in /sys/class/net/*; do
  [ -d "$_n" ] || continue
  if [ -d "${_n}/wireless" ] || [ -d "${_n}/phy80211" ]; then
    ip link set "$(basename "$_n")" up >> "$LOG" 2>&1 || true
  fi
done


if [ -r /proc/sys/net/ipv4/ip_forward ] && [ ! -f /run/oneui-ip_forward.prev ]; then
  cat /proc/sys/net/ipv4/ip_forward > /run/oneui-ip_forward.prev 2>/dev/null || true
fi
if [ -w /proc/sys/net/ipv4/ip_forward ]; then
  echo 1 > /proc/sys/net/ipv4/ip_forward 2>/dev/null || true
fi

for _pk in /usr/lib/polkit-1/polkitd /usr/libexec/polkitd /usr/lib/polkit-1/polkitd; do
  if [ -x "$_pk" ]; then
    start_bg polkitd "$_pk" --no-debug
    sleep 1
    break
  fi
done

for _up in /usr/libexec/upowerd /usr/lib/upower/upowerd; do
  if [ -x "$_up" ]; then
    start_bg upowerd "$_up"
    break
  fi
done

for _wp in /usr/sbin/wpa_supplicant /sbin/wpa_supplicant /usr/bin/wpa_supplicant; do
  if [ -x "$_wp" ]; then
    rm -rf /run/wpa_supplicant
    mkdir -p /run/wpa_supplicant
    start_bg wpa_supplicant "$_wp" -u -s -O /run/wpa_supplicant
    break
  fi
done
sleep 1

for _nm in /usr/sbin/NetworkManager /usr/bin/NetworkManager; do
  if [ -x "$_nm" ]; then
    start_bg NetworkManager "$_nm" --no-daemon
    break
  fi
done
sleep 2
if command -v nmcli >/dev/null 2>&1; then
  nmcli radio wifi on >> "$LOG" 2>&1 || true
  nmcli device status >> "$LOG" 2>&1 || true
fi

for _mm in /usr/sbin/ModemManager /usr/bin/ModemManager; do
  if [ -x "$_mm" ]; then
    start_bg ModemManager "$_mm"
    break
  fi
done

for _bt in /usr/lib/bluetooth/bluetoothd /usr/libexec/bluetooth/bluetoothd /usr/sbin/bluetoothd; do
  if [ -x "$_bt" ]; then
    start_bg bluetoothd "$_bt" -n
    break
  fi
done

for _gc in /usr/libexec/geoclue /usr/lib/geoclue-2.0/geoclue; do
  if [ -x "$_gc" ]; then
    start_bg geoclue "$_gc"
    break
  fi
done

for _iio in /usr/libexec/iio-sensor-proxy /usr/sbin/iio-sensor-proxy; do
  if [ -x "$_iio" ]; then
    start_bg iio-sensor-proxy "$_iio"
    break
  fi
done

echo "[DAEMON] guest services started" >> "$LOG"
sleep 3
{
  echo ""
  echo "--- HARDWARE SUMMARY ---"
  echo "$ ls /sys/class/net"
  ls /sys/class/net 2>&1 || true
  echo "$ ip link"
  if command -v ip >/dev/null 2>&1; then ip link 2>&1 || true; else echo "(ip not installed)"; fi
  echo "$ ls /sys/class/ieee80211"
  ls -l /sys/class/ieee80211 2>&1 || true
  echo "$ nmcli device"
  if command -v nmcli >/dev/null 2>&1; then timeout 10 nmcli device 2>&1 || true; else echo "(nmcli not installed)"; fi
  echo "$ rfkill list"
  if command -v rfkill >/dev/null 2>&1; then timeout 10 rfkill list 2>&1 || true; else echo "(rfkill not installed)"; fi
  echo "$ upower -d"
  if command -v upower >/dev/null 2>&1; then
    timeout 10 upower -d 2>&1 || { echo "$ upower -e"; timeout 10 upower -e 2>&1 || true; }
  else
    echo "(upower not installed)"
  fi
  echo "$ ls /sys/class/bluetooth"
  ls -l /sys/class/bluetooth 2>&1 || true
  echo "$ ls /sys/bus/iio/devices"
  ls -l /sys/bus/iio/devices 2>&1 || true
  echo "$ ls /sys/class/video4linux"
  ls -l /sys/class/video4linux 2>&1 || true
  echo "$ ls /sys/class/power_supply"
  ls /sys/class/power_supply 2>&1 || true
  echo "--- END HARDWARE SUMMARY ---"
} >> "$LOG" 2>&1
EOF
  chmod 755 "${_rf}/tmp/oneui-start-daemons.sh"
}

daemon_cleanup() {
  echo "[RESTORE] Switch process exiting; cleaning up."
  if [ -n "${DAEMON_WATCH_PID:-}" ]; then kill "$DAEMON_WATCH_PID" 2>/dev/null || true; fi
  if [ -n "${DAEMON_SYNC_PID:-}" ]; then kill "$DAEMON_SYNC_PID" 2>/dev/null || true; fi
  if [ "${DAEMON_ACTIVE:-0}" = "1" ]; then
    if [ "${DAEMON_TOOK_OVER:-0}" = "1" ]; then
      restore_oneui
    else
      echo "[RESTORE] One UI was not stopped; unmounting guest only."
      unmount_guest "${ROOTFS_DIR}/nura" || true
      unmount_guest "${ROOTFS_DIR}/prismos" || true
      rm -f "${STATE_DIR}/active" "${STATE_DIR}/return-requested"
    fi
  fi
  append_guest_daemon_log
  append_zygone_log
  if [ -n "${DAEMON_LOG_FILE:-}" ]; then
    sync_log_to_sdcard "$DAEMON_LOG_FILE"
  fi
}

daemon_switch() {
  local _distro _log_file _rootfs _guser _runtime _display _guid _watch_pid _ghome _rc
  _distro="$1"
  _log_file="$2"
  _rootfs="${ROOTFS_DIR}/${_distro}"

  trap '' HUP
  escape_app_cgroup
  echo "$$" > "${STATE_DIR}/daemon.pid" 2>/dev/null || true

  case "$_distro" in
    nura)    _guser="$NURA_USER" ;;
    prismos) _guser="$PRISM_USER" ;;
    *)       echo "[ERR] Unknown distro: $_distro"; exit 1 ;;
  esac

  # Enter a private mount namespace before mounting anything, and before
  # writing diagnostics so the log is not written twice.
  if [ "${ONEUI_PRIVATE_NS:-0}" != "1" ] && command -v unshare >/dev/null 2>&1 && unshare -m true >/dev/null 2>&1; then
    echo "[RUNTIME] Re-executing inside a private mount namespace."
    export ONEUI_PRIVATE_NS=1
    exec unshare -m "$SELF_BIN" _daemon-switch "$_distro" "$_log_file"
  fi
  if [ "${ONEUI_PRIVATE_NS:-0}" = "1" ]; then
    make_mounts_private
  fi

  _runtime="$(detect_runtime)"
  _display="$(detect_display_backend)"

  write_switch_diagnostics "$_distro" "$_runtime" "$_display"
  sync_log_to_sdcard "$_log_file"

  if [ "$_display" != "zygone" ]; then
    echo "[ERR] Zygone is not ready (display: ${_display}). Refusing to switch; One UI was not touched."
    echo "[ERR] Run '${SELF_BIN} install runtime' and check '${ZYGONE_BIN} check'."
    append_zygone_log
    sync_log_to_sdcard "$_log_file"
    exit 1
  fi

  # Remap before mounting proc/sys/dev and before Zygone takeover, so a
  # large PrismOS tree cannot hang the phone after One UI is already stopped.
  if ! prepare_guest_ids "$_rootfs" "$_distro"; then
    echo "[ERR] Guest user remap did not finish. One UI was not stopped. Rerun the switch to continue."
    exit 1
  fi
  _guid="$(guest_uid_of "$_rootfs" "$_guser")"
  if [ -z "$_guid" ]; then
    echo "[ERR] Could not find user '${_guser}' in ${_rootfs}/etc/passwd."
    exit 1
  fi

  echo "$_distro" > "${STATE_DIR}/active"
  rm -f "${STATE_DIR}/return-requested" "${_rootfs}/run/oneui-switcher-return"

  DAEMON_WATCH_PID=""
  DAEMON_SYNC_PID=""
  DAEMON_LOG_FILE="$_log_file"
  DAEMON_ACTIVE=1
  DAEMON_TOOK_OVER=0
  trap 'daemon_cleanup' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  mkdir -p "${_rootfs}/proc" "${_rootfs}/sys" "${_rootfs}/dev" \
           "${_rootfs}/run/dbus" "${_rootfs}/run/zygone" \
           "${_rootfs}/run/user/${_guid}" "${_rootfs}/tmp"
  bind_mount /proc "${_rootfs}/proc" 2>/dev/null || mount -t proc proc "${_rootfs}/proc"
  bind_mount /sys "${_rootfs}/sys" 2>/dev/null || mount -t sysfs sysfs "${_rootfs}/sys"
  if ! setup_guest_dev "$_rootfs" "$_guser"; then
    echo "[ERR] Guest /dev is not usable. Not stopping One UI."
    DAEMON_TOOK_OVER=0
    exit 1
  fi
  ensure_guest_packages "$_rootfs" "$_distro"

  echo "[DISPLAY] Starting Zygone daemon..."
  if ! "$ZYGONE_BIN" daemon 2>&1; then
    echo "[ERR] zygone daemon failed."
    exit 1
  fi
  sleep 1

  # Run takeover synchronously. Without -n, Zygone starts no container: the
  # next desktop that connects gets the phone. A refusal returns 1 and must
  # abort, because the wayland socket already exists from 'zygone daemon'.
  echo "[DISPLAY] Running zygone takeover (stops One UI)..."
  if ! "$ZYGONE_BIN" takeover 2>&1; then
    echo "[ERR] zygone takeover was refused or failed. Not starting the guest."
    exit 1
  fi
  if [ ! -S "${ZYGONE_GUEST}/wayland-0" ]; then
    echo "[ERR] Zygone Wayland socket missing at ${ZYGONE_GUEST}/wayland-0 after takeover."
    exit 1
  fi
  chmod 777 "$ZYGONE_GUEST" 2>/dev/null || true
  chmod 666 "${ZYGONE_GUEST}/wayland-0" 2>/dev/null || true
  DAEMON_TOOK_OVER=1
  echo "[DISPLAY] Zygone takeover accepted; socket at ${ZYGONE_GUEST}/wayland-0"

  # Zygone takeover stops netd and sets Wi-Fi down. Release Android
  # wpa_supplicant and bring the interface back up for the guest.
  prepare_wifi_for_guest

  prepare_guest_dbus "$_rootfs"
  configure_guest_services "$_rootfs"
  chmod 1777 "${_rootfs}/tmp"
  mkdir -p "${_rootfs}/etc/phosh"
  cat > "${_rootfs}/etc/phosh/oneui-phoc.ini" <<'EOF'
[core]
xwayland=false

[output:WL-1]
scale = 3
EOF
  chown "${_guid}:${_guid}" "${_rootfs}/run/user/${_guid}"
  chmod 700 "${_rootfs}/run/user/${_guid}"
  if [ -d "$ZYGONE_GUEST" ]; then
    bind_mount "$ZYGONE_GUEST" "${_rootfs}/run/zygone"
  fi

  _guid="$(guest_uid_of "$_rootfs" "$_guser")"
  configure_guest_permissions "$_rootfs" "$_guser"
  chown "${_guid}:${_guid}" "${_rootfs}/run/user/${_guid}" 2>/dev/null || true
  install_guest_helpers "$_rootfs" "$_guser"

  _ghome="$(awk -F: -v u="$_guser" '$1 == u { print $6; exit }' "${_rootfs}/etc/passwd")"
  [ -n "$_ghome" ] || _ghome="/home/${_guser}"

  # Run by phoc (-E) AFTER phoc creates its nested Wayland socket.
  # Updating DBus activation environment prevents DBus-activated apps from
  # inheriting WAYLAND_DISPLAY=/run/zygone/wayland-0 and covering Phosh.
  cat > "${_rootfs}/tmp/oneui-phosh-session.sh" <<'EOF'
#!/bin/sh
unset WLR_BACKENDS WLR_RENDERER WLR_NO_HARDWARE_CURSORS
if command -v dbus-update-activation-environment >/dev/null 2>&1; then
  dbus-update-activation-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE XDG_SESSION_DESKTOP XDG_RUNTIME_DIR GIO_USE_VFS GVFS_DISABLE_FUSE GSK_RENDERER LIBGL_ALWAYS_SOFTWARE GDK_BACKEND QT_QPA_PLATFORM MOZ_ENABLE_WAYLAND 2>/dev/null || true
fi
if command -v gsettings >/dev/null 2>&1; then
  gsettings set sm.puri.phoc auto-maximize true 2>/dev/null || true
  gsettings set mobi.phosh.phoc auto-maximize true 2>/dev/null || true
fi
exec /usr/libexec/phosh --unlocked
EOF
  chmod 755 "${_rootfs}/tmp/oneui-phosh-session.sh"

  cat > "${_rootfs}/tmp/oneui-guest-launch.sh" <<EOF
#!/bin/sh
export PATH=${GUEST_PATH}
export HOME=${_ghome}
export USER=${_guser}
export LOGNAME=${_guser}
export XDG_RUNTIME_DIR=/run/user/${_guid}
export XDG_SESSION_TYPE=wayland
export XDG_CURRENT_DESKTOP=Phosh:GNOME
export XDG_SESSION_DESKTOP=phosh
export WLR_BACKENDS=wayland
export WAYLAND_DISPLAY=/run/zygone/wayland-0
export WLR_RENDERER=pixman
export WLR_NO_HARDWARE_CURSORS=1
export LIBGL_ALWAYS_SOFTWARE=1
export GSK_RENDERER=cairo
export GDK_BACKEND=wayland,x11
export QT_QPA_PLATFORM=wayland
export MOZ_ENABLE_WAYLAND=1
export GIO_USE_VFS=local
export GVFS_DISABLE_FUSE=1
unset LD_LIBRARY_PATH LD_PRELOAD
if [ -f /etc/phosh/oneui-phoc.ini ]; then
  exec /usr/bin/dbus-run-session -- /usr/bin/phoc -S -C /etc/phosh/oneui-phoc.ini -E /tmp/oneui-phosh-session.sh
fi
exec /usr/bin/dbus-run-session -- /usr/bin/phoc -S -E /tmp/oneui-phosh-session.sh
EOF
  chmod 755 "${_rootfs}/tmp/oneui-guest-launch.sh"

  echo "[GUEST] Launching real Phosh desktop for ${_distro} as user '${_guser}' (UID ${_guid}) via ${_runtime}..."
  sync_log_to_sdcard "$_log_file"

  ( trap - EXIT; watch_android_return "$_rootfs" ) &
  DAEMON_WATCH_PID=$!
  (
    trap - EXIT
    while sleep 5; do
      sync_log_to_sdcard "$DAEMON_LOG_FILE"
    done
  ) &
  DAEMON_SYNC_PID=$!

  # Guest gets a Linux PATH and HOME. Start system daemons, then launch Phosh.
  # shellcheck disable=SC2016
  chroot "$_rootfs" /usr/bin/env -i \
    PATH="$GUEST_PATH" HOME=/root USER=root LOGNAME=root TERM=linux \
    /bin/sh -c '/tmp/oneui-start-daemons.sh; exec /usr/bin/su - "$1" -c /tmp/oneui-guest-launch.sh' sh "$_guser" 2>&1
  _rc=$?

  echo "[GUEST] Phosh session exited with code ${_rc} at $(date -Iseconds 2>/dev/null || date)"
  sync_log_to_sdcard "$_log_file"
  # Restore here as well as in the EXIT trap. mksh runs the EXIT trap after
  # this function returns, and restore_oneui only acts once.
  daemon_cleanup
}
cmd_switch() {
  local _distro _display _oldpid _ts _log_file _log_out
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
  if [ "$_display" = "zygone-not-installed" ]; then
    warn "Zygone is not installed yet. Installing Zygone now..."
    install_zygone || return 1
    _display="$(detect_display_backend)"
  fi
  if [ "$_display" != "zygone" ]; then
    err "Zygone check did not pass (display: ${_display}). Refusing to switch so One UI is not left stopped."
    err "Run: ${ZYGONE_BIN} check"
    return 1
  fi
  if [ -f "${STATE_DIR}/daemon.pid" ]; then
    _oldpid="$(cat "${STATE_DIR}/daemon.pid" 2>/dev/null || true)"
    if [ -n "$_oldpid" ] && is_switcher_pid "$_oldpid"; then
      if android_ui_running; then
        warn "Cleaning up stale switch process (pid ${_oldpid}) left over from a previous session..."
        kill_guest_desktops TERM
        stop_guest_daemons
        restore_ip_forward
        kill -TERM "$_oldpid" 2>/dev/null || true
        sleep 1
        kill_guest_desktops KILL
        kill -KILL "$_oldpid" 2>/dev/null || true
        unmount_guest "${ROOTFS_DIR}/nura" 2>/dev/null || true
        unmount_guest "${ROOTFS_DIR}/prismos" 2>/dev/null || true
        rm -f "${STATE_DIR}/daemon.pid" "${STATE_DIR}/active" "${STATE_DIR}/return-requested"
      else
        err "A switch is already running (pid ${_oldpid}). Return to One UI first."
        return 1
      fi
    else
      rm -f "${STATE_DIR}/daemon.pid"
    fi
  fi

  ensure_dirs
  _ts="$(date +%Y%m%d-%H%M%S)"
  _log_file="${DATA_LOG_DIR}/switch-${_distro}-${_ts}.log"
  touch "$_log_file"

  info "Switching to ${_distro}..."
  info "One UI will shut down in ~2 seconds. Your terminal will close — this is expected."
  info "Return to One UI anytime:"
  info "  - Hold Volume Down for 5 seconds (Zygone)"
  info "  - OR run 'back-to-oneui' inside the guest terminal"
  info "  - OR reboot the phone (always boots back to One UI)"
  info "Diagnostic log will be saved to: ${MEDIA_LOG_DIR}/switch-${_distro}-${_ts}.log"
  sleep 2

  # Launch detached in a new session. The daemon then ignores SIGHUP and moves
  # itself out of the Termux app cgroup so Android killing Termux does not kill it.
  trap '' HUP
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
  local _dpid _w
  if [ "$DRY_RUN" -eq 1 ]; then
    info "[DRY-RUN] Would stop guest Phosh, unmount guest rootfs, stop Zygone takeover, and restore One UI."
    return 0
  fi
  touch "${STATE_DIR}/return-requested" 2>/dev/null || true
  _dpid="$(cat "${STATE_DIR}/daemon.pid" 2>/dev/null || true)"
  if [ -n "$_dpid" ] && kill -0 "$_dpid" 2>/dev/null; then
    # Let the switch process clean up inside its own mount namespace.
    kill -TERM "$_dpid" 2>/dev/null || true
    _w=0
    while kill -0 "$_dpid" 2>/dev/null && [ "$_w" -lt 20 ]; do
      sleep 1
      _w=$(( _w + 1 ))
    done
  fi
  restore_oneui
  ok "One UI restore triggered."
}

cmd_status() {
  local _arch _kern _rt _disp _nura_st _prism_st _active _devs _dev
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

  printf '%s=== One UI Linux Switcher v%s experimental Status ===%s\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '  Architecture : %s\n' "$_arch"
  printf '  Kernel       : %s\n' "$_kern"
  printf '  Active OS    : %s\n' "$_active"
  printf '  Runtime      : %s\n' "$_rt"
  printf '  Display Path : %s\n' "$_disp"
  printf '  Nura 26.12   : %s\n' "$_nura_st"
  printf '  PrismOS 0.4.2: %s\n' "$_prism_st"
  printf '  Logs (data)  : %s\n' "$DATA_LOG_DIR"
  printf '  Logs (One UI): %s\n' "$MEDIA_LOG_DIR"
  printf '  Display Devs : '
  _devs=""
  for _dev in /dev/fb* /dev/graphics/fb* /dev/dri/*; do [ -e "$_dev" ] && _devs="$_devs $_dev"; done
  printf '%s' "${_devs:- (none)}"
  printf '\n'
}

get_logs_bytes() {
  local _total _dir _f _sz
  _total=0
  for _dir in "$DATA_LOG_DIR" $PUBLIC_LOG_DIRS; do
    if [ -d "$_dir" ]; then
      for _f in "$_dir"/switch-*.log; do
        if [ -f "$_f" ]; then
          _sz="$(wc -c 2>/dev/null < "$_f" || echo 0)"
          _total=$(( _total + _sz ))
        fi
      done
    fi
  done
  echo "$_total"
}

get_logs_count() {
  local _cnt _dir _f
  _cnt=0
  for _dir in "$DATA_LOG_DIR" $PUBLIC_LOG_DIRS; do
    if [ -d "$_dir" ]; then
      for _f in "$_dir"/switch-*.log; do
        [ -f "$_f" ] && _cnt=$(( _cnt + 1 ))
      done
    fi
  done
  echo "$_cnt"
}

format_bytes() {
  local _b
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
  local _cnt _bytes _human _dir _f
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
  printf '  - %s/switch-*.log\n' "$MEDIA_LOG_DIR"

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

  for _dir in "$DATA_LOG_DIR" $PUBLIC_LOG_DIRS; do
    if [ -d "$_dir" ]; then
      for _f in "$_dir"/switch-*.log; do
        [ -f "$_f" ] && rm -f "$_f"
      done
    fi
  done
  ok "Deleted $_cnt switcher log file(s). Freed $_human."
}

cmd_logs() {
  local _sub _latest _dir _f _found _sz
  _sub="${1:-list}"
  case "$_sub" in
    clear)
      cmd_clear_logs
      return $?
      ;;
    latest)
      _latest=""
      for _dir in "$DATA_LOG_DIR" $PUBLIC_LOG_DIRS; do
        [ -d "$_dir" ] || continue
        for _f in "$_dir"/switch-*.log; do
          [ -f "$_f" ] || continue
          _latest="${_latest}${_f}
"
        done
      done
      _latest="$(printf '%s' "$_latest" | sort | tail -n 1)"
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
      printf 'One UI accessible folder: %s\n\n' "$MEDIA_LOG_DIR"
      _found=0
      for _f in "$DATA_LOG_DIR"/switch-*.log; do
        if [ -f "$_f" ]; then
          _found=1
          _sz="$(format_bytes "$(wc -c 2>/dev/null < "$_f" || echo 0)")"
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
  local _target
  _target="${1:-}"
  case "$_target" in
    nura|prismos)
      if [ "$DRY_RUN" -eq 1 ]; then
        info "[DRY-RUN] Would remove ${ROOTFS_DIR}/${_target}"
        return 0
      fi
      if ! safe_rm_rootfs "${ROOTFS_DIR}/${_target}"; then
        return 1
      fi
      ok "Removed ${_target} rootfs."
      ;;
    all)
      if [ "$DRY_RUN" -eq 1 ]; then
        info "[DRY-RUN] Would remove all distros, Zygone, and switcher files."
        return 0
      fi
      if ! safe_rm_rootfs "${ROOTFS_DIR}/nura" || ! safe_rm_rootfs "${ROOTFS_DIR}/prismos"; then
        err "Uninstall stopped because a guest filesystem is still mounted."
        return 1
      fi
      if [ -x "$ZYGONE_BIN" ]; then "$ZYGONE_BIN" stop 2>/dev/null || true; fi
      rm -rf "$BASE_DIR" "$ZYGONE_DIR" /data/local/bin/oneui-switcher "${TERMUX_BIN}/oneui-switcher"
      ok "Uninstalled One UI Linux Switcher and all guest rootfses. One UI was never modified."
      ;;
    *)
      err "Usage: oneui-switcher remove <nura|prismos|all>"
      return 1
      ;;
  esac
}

draw_cui() {
  local _arch _kern _rt _disp _model _nura_badge _prism_badge _log_cnt _log_sz _choice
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
    printf '%s|%s  %sONE UI -> LINUX SWITCHER  v%s  experimental%s          %s|%s\n' "$C_CYAN" "$C_RESET" "$C_BOLD" "$VERSION" "$C_RESET" "$C_CYAN" "$C_RESET"
    printf '%s+------------------------------------------------------------+%s\n' "$C_CYAN" "$C_RESET"
    printf '  Device  : %s (%s, kernel %s)\n' "$_model" "$_arch" "$_kern"
    printf '  Runtime : %s   |   Display: %s\n' "$_rt" "$_disp"
    printf '  Nura    : %s   |   PrismOS: %s\n' "$_nura_badge" "$_prism_badge"
    printf '  Logs    : %s file(s), %s (in /data/media/0/Download/oneui-switcher-logs)\n' "$_log_cnt" "$_log_sz"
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
    printf '  %sReturn keys:%s Vol-Down 5s | back-to-oneui\n\n' "$C_DIM" "$C_RESET"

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
One UI Linux Switcher v${VERSION} experimental — Switch rooted ARM64 Android between One UI, Nura 26.12, and PrismOS 0.4.2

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
