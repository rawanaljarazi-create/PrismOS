#!/bin/sh
# One UI Linux Switcher — 0.4.0 experimental
# Runs real upstream Linux guests on rooted Android phones, shutting down the
# Android UI on switch and restoring it reliably on return. Never flashes.
# Guests: Nura 26.12 Phosh (current postmarketOS), PrismOS 0.4.2 Phosh,
# Ubuntu Touch 24.04 Lomiri, and Debian 13 Phosh.
#
# Install & launch (Termux's curl downloads; the root shell runs it):
#   curl -fsSL https://raw.githubusercontent.com/rawanaljarazi-create/PrismOS/main/tools/oneui-switcher/oneui-switcher.sh | su -c sh
# Backup install URLs if raw.githubusercontent.com does not resolve:
#   curl -fsSL https://cdn.jsdelivr.net/gh/rawanaljarazi-create/PrismOS@main/tools/oneui-switcher/oneui-switcher.sh | su -c sh
#   curl -fsSL https://github.com/rawanaljarazi-create/PrismOS/raw/main/tools/oneui-switcher/oneui-switcher.sh | su -c sh
#
# License: MIT (see tools/oneui-switcher/CREDITS.md for upstream Nura, PrismOS,
# Zygone GPLv3, and Droidspaces GPLv3 credits).

set -u
# local is supported by Android mksh and by dash.
# shellcheck disable=SC3043

# Root shells on Android (su -c) do not have Termux's PATH, so curl/unzip from
# Termux are invisible. Put Android's own directories FIRST so start/stop/mount/
# umount/chroot stay Android's toybox tools, then append Termux for curl/unzip/tar.
PATH="/system/bin:/system/xbin:/system_ext/bin:/vendor/bin:/odm/bin:/product/bin:${PATH:-}:/data/adb/ap/bin:/data/adb/ksu/bin:/data/adb/magisk:/data/data/com.termux/files/usr/bin"
export PATH

VERSION="0.4.0"
REPO_SLUG="rawanaljarazi-create/PrismOS"
REPO_BRANCH="main"
SCRIPT_REL="tools/oneui-switcher/oneui-switcher.sh"
RELEASE_TAG="oneui-switcher-0.1.0"
RELEASE_BASE="https://github.com/${REPO_SLUG}/releases/download/${RELEASE_TAG}"
# Self-update and the curl installer read the script from the default branch.
SELF_URL="https://raw.githubusercontent.com/${REPO_SLUG}/${REPO_BRANCH}/${SCRIPT_REL}"
SELF_URL_JSDELIVR="https://cdn.jsdelivr.net/gh/${REPO_SLUG}@${REPO_BRANCH}/${SCRIPT_REL}"
SELF_URL_RELEASE="https://github.com/${REPO_SLUG}/releases/download/oneui-switcher-${VERSION}/${SCRIPT_REL##*/}"
SELF_URL_GITHUB_RAW="https://github.com/${REPO_SLUG}/raw/${REPO_BRANCH}/${SCRIPT_REL}"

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

# Official Ubuntu Touch 24.04.2 LTS android9plus ARM64 rootfs from the
# UBports system-image stable channel (FP4 index version 4, shared across
# android9plus devices). Pool objects are content-addressed.
UT_TARBALL="ubuntu-touch-24.04.2-android9plus-arm64-rootfs.tar.xz"
UT_POOL="rootfs-e55afe7d9175080db4c0422876f2a9478592bc1205541bf8853a4a6ae0797469.tar.xz"
UT_URL="https://system-image.ubports.com/pool/${UT_POOL}"
UT_SHA256="78c2886e373f30d4e71acba7265d14a7e1bea9987628220f32604d2b32e8b4db"
UT_USER="phablet"
UT_UID="32011"

# Official Debian 13 (trixie) ARM64 minbase from debuerreotype /
# docker-debian-artifacts. Phosh is installed from Debian apt after extract.
DEBIAN_TARBALL="debian-13-trixie-arm64-rootfs.tar.gz"
DEBIAN_URL="https://raw.githubusercontent.com/debuerreotype/docker-debian-artifacts/dist-arm64v8/trixie/oci/blobs/rootfs.tar.gz"
DEBIAN_SHA256="9eeb2fc611872e0b9548f57d45db97ff33c103cc7aa489d2a5e9ff497a7a23c0"
DEBIAN_USER="debian"
DEBIAN_UID="1000"

# Distros that can be installed and switched. `install all` stays on the
# original Nura + PrismOS set so existing users do not download the larger
# Ubuntu Touch and Debian images unless they ask for them.
KNOWN_DISTROS="nura prismos ubuntu-touch debian"
INSTALL_ALL_DISTROS="nura prismos"


# Directories (strictly on /data and shared storage — never touches Android system partitions)
BASE_DIR="/data/local/oneui-switcher"
BIN_DIR="${BASE_DIR}/bin"
SELF_BIN="${BIN_DIR}/oneui-switcher"
ROOTFS_DIR="${BASE_DIR}/rootfs"
CACHE_DIR="${BASE_DIR}/cache"
STATE_DIR="${BASE_DIR}/state"
DATA_LOG_DIR="${BASE_DIR}/logs"
# /sdcard is often missing inside a root shell; media paths are detected at runtime.
MEDIA_ROOT="/data/media/0"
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
GUEST_SAFE_UID=61000
NETD_BYPASS_PREF=31999

DRY_RUN=0
ASSUME_YES=0
TTY_IN="/dev/tty"

# Runtime detection results (filled by detect_host).
HOST_UNAME=""
HOST_ARCH_FAMILY=""
HOST_ANDROID_REL=""
HOST_ANDROID_SDK=""
HOST_MANUFACTURER=""
HOST_BRAND=""
HOST_MODEL=""
HOST_DEVICE=""
HOST_SKIN=""
HOST_IS_SAMSUNG=0
HOST_ROOT_MANAGER=""
HOST_BUSYBOX=""
HOST_WIFI_IFACE=""
HOST_CURL=""
HOST_GETEVENT=""
CURL_HAS_DOH=0
DETECT_DONE=0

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

print_install_commands() {
  printf 'Install from Termux (keep curl outside su -c):\n' >&2
  printf '  curl -fsSL %s | su -c sh\n' "$SELF_URL" >&2
  printf 'If raw.githubusercontent.com does not resolve, try:\n' >&2
  printf '  curl -fsSL %s | su -c sh\n' "$SELF_URL_JSDELIVR" >&2
  printf '  curl -fsSL %s | su -c sh\n' "$SELF_URL_GITHUB_RAW" >&2
  printf 'Or download to a file first, then run it:\n' >&2
  printf '  curl -fsSL %s -o /data/local/tmp/oneui-switcher.sh && su -c "sh /data/local/tmp/oneui-switcher.sh"\n' "$SELF_URL_JSDELIVR" >&2
  printf 'Or if already installed:\n' >&2
  printf '  su -c %s\n' "$SELF_BIN" >&2
}

prop() {
  # Read an Android system property. Empty when getprop is missing.
  if command -v getprop >/dev/null 2>&1; then
    getprop "$1" 2>/dev/null || true
  fi
}

find_busybox() {
  local _p
  for _p in \
    "$(command -v busybox 2>/dev/null || true)" \
    /data/adb/ap/bin/busybox \
    /data/adb/ksu/bin/busybox \
    /data/adb/ksunext/bin/busybox \
    /data/adb/magisk/busybox \
    /sbin/.magisk/busybox \
    /debug_ramdisk/.magisk/busybox \
    /debug_ramdisk/busybox \
    /system/xbin/busybox \
    /system/bin/busybox \
    /sbin/busybox
  do
    [ -n "$_p" ] && [ -x "$_p" ] || continue
    printf '%s\n' "$_p"
    return 0
  done
  return 1
}

bb() {
  # Run a busybox applet from the detected busybox, if any.
  if [ -n "${HOST_BUSYBOX:-}" ] && [ -x "$HOST_BUSYBOX" ]; then
    "$HOST_BUSYBOX" "$@"
    return $?
  fi
  return 127
}

find_curl() {
  local _p
  for _p in \
    "$(command -v curl 2>/dev/null || true)" \
    "${TERMUX_BIN}/curl" \
    /data/data/com.termux/files/usr/bin/curl
  do
    [ -n "$_p" ] && [ -x "$_p" ] || continue
    printf '%s\n' "$_p"
    return 0
  done
  return 1
}

detect_root_manager() {
  local _pkg
  if [ -x /data/adb/apd ] || [ -d /data/adb/ap ] || [ -x /data/adb/ap/bin/busybox ]; then
    echo "APatch"
    return 0
  fi
  if [ -d /data/adb/ksu ] || [ -x /data/adb/ksud ] || [ -x /data/adb/ksu/bin/busybox ]; then
    _pkg=""
    if [ -r /data/system/packages.list ]; then
      if grep -q '^com.rifsxd.ksunext ' /data/system/packages.list 2>/dev/null \
         || grep -q '^com.rifsxd.ksunext$' /data/system/packages.list 2>/dev/null; then
        echo "KernelSU Next"
        return 0
      fi
    fi
    if [ -d /data/adb/ksunext ] || [ -n "$(prop persist.sys.ksunext.version)" ]; then
      echo "KernelSU Next"
      return 0
    fi
    echo "KernelSU"
    return 0
  fi
  if [ -d /data/adb/magisk ] || [ -x /data/adb/magisk/magisk ] \
     || [ -d /sbin/.magisk ] || [ -d /debug_ramdisk/.magisk ] \
     || command -v magisk >/dev/null 2>&1; then
    echo "Magisk"
    return 0
  fi
  if [ "$(id -u)" -eq 0 ]; then
    echo "unknown (su is root)"
    return 0
  fi
  echo "none"
}

detect_cpu_family() {
  local _m
  _m="$(uname -m 2>/dev/null || echo unknown)"
  HOST_UNAME="$_m"
  case "$_m" in
    aarch64|arm64) HOST_ARCH_FAMILY="arm64" ;;
    armv7l|armv7*|armhf|armeabi-v7a|armv8l|arm) HOST_ARCH_FAMILY="armhf" ;;
    *) HOST_ARCH_FAMILY="unsupported" ;;
  esac
}

detect_android_ui_skin() {
  local _man _brand _oneui _miui _hyper
  _man="$(prop ro.product.manufacturer)"
  _brand="$(prop ro.product.brand)"
  HOST_MANUFACTURER="${_man:-unknown}"
  HOST_BRAND="${_brand:-unknown}"
  HOST_MODEL="$(prop ro.product.model)"
  HOST_DEVICE="$(prop ro.product.device)"
  HOST_ANDROID_REL="$(prop ro.build.version.release)"
  HOST_ANDROID_SDK="$(prop ro.build.version.sdk)"
  HOST_IS_SAMSUNG=0
  HOST_SKIN="AOSP"
  case "$(printf '%s %s' "$_man" "$_brand" | tr 'A-Z' 'a-z')" in
    *samsung*)
      HOST_IS_SAMSUNG=1
      HOST_SKIN="One UI"
      ;;
  esac
  _oneui="$(prop ro.build.version.oneui)"
  [ -z "$_oneui" ] && _oneui="$(prop ro.build.version.sep)"
  if [ -n "$_oneui" ]; then
    HOST_IS_SAMSUNG=1
    HOST_SKIN="One UI"
  fi
  if [ "$HOST_IS_SAMSUNG" -eq 0 ]; then
    case "$(printf '%s %s' "$_man" "$_brand" | tr 'A-Z' 'a-z')" in
      *google*) HOST_SKIN="Pixel / AOSP" ;;
      *xiaomi*|*redmi*|*poco*)
        _miui="$(prop ro.miui.ui.version.name)"
        _hyper="$(prop ro.mi.os.version.name)"
        if [ -n "$_hyper" ]; then
          HOST_SKIN="HyperOS"
        elif [ -n "$_miui" ]; then
          HOST_SKIN="MIUI"
        else
          HOST_SKIN="Xiaomi"
        fi
        ;;
      *oneplus*|*oppo*|*realme*) HOST_SKIN="OEM Android" ;;
      "") HOST_SKIN="unknown" ;;
    esac
  fi
}

detect_media_root() {
  local _uid _p _cand
  _uid="$(id -u 2>/dev/null || echo 0)"
  # App UIDs are not media owners; shared storage is user 0 unless a secondary
  # user path exists.
  MEDIA_ROOT=""
  for _p in \
    /data/media/0 \
    /storage/emulated/0 \
    /sdcard \
    /mnt/sdcard \
    "${EXTERNAL_STORAGE:-}" \
    /data/media/"$_uid" \
    /storage/emulated/"$_uid"
  do
    [ -n "$_p" ] && [ -d "$_p" ] || continue
    MEDIA_ROOT="$_p"
    break
  done
  if [ -z "$MEDIA_ROOT" ]; then
    MEDIA_ROOT="/data/media/0"
    if [ -d /data ] || [ -d /sdcard ] || [ -d /storage ]; then
      warn "Shared storage was not found at the usual paths. Log copies will try /data/media/0/Download if that directory appears."
    fi
  fi
  MEDIA_LOG_DIR="${MEDIA_ROOT}/Download/oneui-switcher-logs"
  PUBLIC_LOG_DIRS=""
  for _cand in \
    "$MEDIA_LOG_DIR" \
    /data/media/0/Download/oneui-switcher-logs \
    /sdcard/Download/oneui-switcher-logs \
    /storage/emulated/0/Download/oneui-switcher-logs \
    /mnt/sdcard/Download/oneui-switcher-logs
  do
    case " $PUBLIC_LOG_DIRS " in
      *" $_cand "*) continue ;;
    esac
    PUBLIC_LOG_DIRS="${PUBLIC_LOG_DIRS}${PUBLIC_LOG_DIRS:+ }${_cand}"
  done
  SDCARD_LOG_DIR="/sdcard/Download/oneui-switcher-logs"
}

detect_wifi_iface() {
  local _wifi _n
  _wifi="$(prop wifi.interface)"
  case "$_wifi" in
    ''|*[!A-Za-z0-9._-]*) _wifi="" ;;
  esac
  if [ -n "$_wifi" ] && [ -d "/sys/class/net/${_wifi}" ]; then
    HOST_WIFI_IFACE="$_wifi"
    return 0
  fi
  for _n in /sys/class/net/*; do
    [ -d "$_n" ] || continue
    if [ -d "${_n}/wireless" ] || [ -d "${_n}/phy80211" ]; then
      HOST_WIFI_IFACE="$(basename "$_n")"
      return 0
    fi
  done
  if [ -n "$_wifi" ]; then
    HOST_WIFI_IFACE="$_wifi"
    warn "Wi-Fi interface '${_wifi}' is named by Android but is not in /sys/class/net yet."
    return 0
  fi
  HOST_WIFI_IFACE=""
  if [ -d /sys/class/net ]; then
    warn "Could not detect a Wi-Fi interface name. Guest Wi-Fi may be unavailable; restore still continues."
  fi
  return 1
}

list_display_nodes() {
  local _dev _out
  _out=""
  for _dev in /dev/dri/card* /dev/dri/renderD* /dev/graphics/fb* /dev/fb* /dev/graphics/*; do
    [ -e "$_dev" ] || continue
    case " $_out " in *" $_dev "*) continue ;; esac
    _out="${_out}${_out:+ }${_dev}"
  done
  printf '%s\n' "$_out"
}

list_touch_nodes() {
  local _line _name _handlers _out _event
  _out=""
  if [ -r /proc/bus/input/devices ]; then
    _name=""
    _handlers=""
    while IFS= read -r _line || [ -n "$_line" ]; do
      case "$_line" in
        N:*) _name="$_line" ;;
        H:*) _handlers="$_line" ;;
        "")
          case "$_name $_handlers" in
            *[Tt]ouch*|*[Tt]sp*|*[Tt]ouchscreen*|*" ABS="*)
              for _event in $_handlers; do
                case "$_event" in
                  event[0-9]*)
                    _out="${_out}${_out:+ }/dev/input/${_event}"
                    ;;
                esac
              done
              ;;
          esac
          _name=""
          _handlers=""
          ;;
      esac
    done < /proc/bus/input/devices
  fi
  printf '%s\n' "$_out"
}

key_bitmap_has_voldown() {
  # $1 is the KEY= hex bitmap from /proc/bus/input/devices.
  # KEY_VOLUMEDOWN is 114. Bitmaps are space-separated 32- or 64-bit words,
  # most-significant word first.
  local _bits _word _n _idx _bit _val
  _bits="$1"
  _n=0
  for _word in $_bits; do
    _n=$(( _n + 1 ))
  done
  [ "$_n" -gt 0 ] || return 1
  _idx=0
  for _word in $_bits; do
    # Word 0 from the right holds keys 0-31 (or 0-63).
    _bit=$(( (_n - 1 - _idx) * 32 ))
    # If words look 64-bit (more than 8 hex digits), use 64.
    case "$_word" in
      ?????????*) _bit=$(( (_n - 1 - _idx) * 64 )) ;;
    esac
    if [ "$HOST_ARCH_FAMILY" = "arm64" ]; then
      _bit=$(( (_n - 1 - _idx) * 64 ))
    fi
    if [ $(( 114 - _bit )) -ge 0 ] && [ $(( 114 - _bit )) -lt 64 ]; then
      _val=$(( 114 - _bit ))
      # POSIX sh cannot shift hex easily; use awk.
      if awk -v w="$_word" -v b="$_val" 'BEGIN {
        hex = "0x" w
        v = strtonum(hex)
        exit !((int(v / (2 ^ b)) % 2) == 1)
      }' 2>/dev/null; then
        return 0
      fi
      # Fallback without strtonum: busybox awk may lack it. Compare bit via printf.
      if [ -n "${HOST_BUSYBOX:-}" ]; then
        if "$HOST_BUSYBOX" awk -v w="$_word" -v b="$_val" 'BEGIN {
          v = 0
          for (i = 1; i <= length(w); i++) {
            c = substr(w, i, 1)
            d = index("0123456789abcdef", tolower(c)) - 1
            if (d < 0) d = 0
            v = v * 16 + d
          }
          exit !((int(v / (2 ^ b)) % 2) == 1)
        }' 2>/dev/null; then
          return 0
        fi
      fi
    fi
    _idx=$(( _idx + 1 ))
  done
  return 1
}

list_voldown_nodes() {
  local _line _keys _handlers _event _out _ge
  _out=""
  HOST_GETEVENT=""
  if command -v getevent >/dev/null 2>&1; then
    HOST_GETEVENT="$(command -v getevent)"
  elif [ -x /system/bin/getevent ]; then
    HOST_GETEVENT="/system/bin/getevent"
  fi
  if [ -n "$HOST_GETEVENT" ]; then
    _ge="$("$HOST_GETEVENT" -pl 2>/dev/null || true)"
    if [ -n "$_ge" ]; then
      _event=""
      _out="$(printf '%s\n' "$_ge" | while IFS= read -r _line || [ -n "$_line" ]; do
        case "$_line" in
          add\ device*|*/dev/input/event*)
            _event="$(printf '%s\n' "$_line" | sed -n 's|.*/dev/input/\(event[0-9][0-9]*\).*|/dev/input/\1|p')"
            ;;
        esac
        case "$_line" in
          *KEY_VOLUMEDOWN*|*0072*)
            [ -n "$_event" ] && printf '%s\n' "$_event"
            ;;
        esac
      done | awk 'NF && !seen[$0]++')"
      if [ -n "$_out" ]; then
        printf '%s\n' "$_out"
        return 0
      fi
    fi
  fi
  if [ -r /proc/bus/input/devices ]; then
    _keys=""
    _handlers=""
    while IFS= read -r _line || [ -n "$_line" ]; do
      case "$_line" in
        B:\ KEY=*|B:KEY=*) _keys="${_line#*=}" ;;
        H:*) _handlers="$_line" ;;
        "")
          if [ -n "$_keys" ] && key_bitmap_has_voldown "$_keys"; then
            for _event in $_handlers; do
              case "$_event" in
                event[0-9]*) printf '/dev/input/%s\n' "$_event" ;;
              esac
            done
          fi
          _keys=""
          _handlers=""
          ;;
      esac
    done < /proc/bus/input/devices
  fi
}

detect_host() {
  [ "$DETECT_DONE" -eq 1 ] && return 0
  detect_cpu_family
  detect_android_ui_skin
  HOST_ROOT_MANAGER="$(detect_root_manager)"
  HOST_BUSYBOX="$(find_busybox 2>/dev/null || true)"
  HOST_CURL="$(find_curl 2>/dev/null || true)"
  detect_media_root
  detect_wifi_iface || true
  if [ -n "$HOST_CURL" ]; then
    if "$HOST_CURL" --help all 2>/dev/null | grep -q -- '--doh-url' \
       || "$HOST_CURL" --help 2>/dev/null | grep -q -- '--doh-url'; then
      CURL_HAS_DOH=1
    fi
  fi
  DETECT_DONE=1
}

print_detect_summary() {
  info "Detected CPU: ${HOST_UNAME:-unknown} (${HOST_ARCH_FAMILY:-unknown})"
  info "Detected Android: ${HOST_ANDROID_REL:-unknown} (SDK ${HOST_ANDROID_SDK:-unknown}), skin ${HOST_SKIN:-unknown}"
  info "Detected device: ${HOST_MANUFACTURER:-unknown} ${HOST_MODEL:-unknown} (${HOST_DEVICE:-unknown})"
  info "Detected root manager: ${HOST_ROOT_MANAGER:-unknown}"
  if [ -n "${HOST_BUSYBOX:-}" ]; then
    info "Detected busybox: $HOST_BUSYBOX"
  else
    warn "No busybox binary found in Magisk, KernelSU, KernelSU Next, APatch, or PATH."
  fi
  if [ -n "${HOST_WIFI_IFACE:-}" ]; then
    info "Detected Wi-Fi interface: $HOST_WIFI_IFACE"
  fi
  info "Detected shared storage: ${MEDIA_ROOT:-unknown}"
}

check_arch() {
  detect_cpu_family
  case "$HOST_ARCH_FAMILY" in
    arm64) return 0 ;;
    armhf)
      warn "This phone reports 32-bit ARM userspace (${HOST_UNAME}). ARM64 is the primary target."
      warn "A 32-bit (armhf/armv7) guest is used only when a matching rootfs is published."
      return 0
      ;;
    *)
      if [ "$DRY_RUN" -eq 1 ]; then
        warn "Dry-run on unsupported CPU (${HOST_UNAME}). Real execution is blocked on this architecture."
        return 0
      fi
      err "Unsupported CPU architecture: ${HOST_UNAME}."
      err "This experimental switcher supports arm64/aarch64 first, and armhf/armv7 when a matching rootfs exists."
      err "No flash or partition change was made."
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
    err "Root is required. This experimental switcher does not work on unrooted phones."
    print_install_commands
    exit 1
  fi
}

check_android_version() {
  local _sdk
  detect_host
  _sdk="${HOST_ANDROID_SDK:-}"
  case "$_sdk" in
    ''|*[!0-9]*)
      warn "Could not read the Android SDK version. Continuing; restore still works with reboot."
      return 0
      ;;
  esac
  if [ "$_sdk" -lt 28 ]; then
    err "Android ${HOST_ANDROID_REL:-?} (SDK ${_sdk}) is older than the supported range (Android 9 / SDK 28 and up)."
    err "The Android UI was not stopped. Reboot is still a safe way back if a previous session is stuck."
    return 1
  fi
  return 0
}

rootfs_available_for_arch() {
  # Current published guest tarballs are ARM64 only.
  case "$HOST_ARCH_FAMILY" in
    arm64) return 0 ;;
    armhf)
      err "No armhf/armv7 rootfs is published for the current guest images."
      err "This 32-bit userspace (${HOST_UNAME}) cannot run the ARM64 guest images."
      err "The Android UI was not touched."
      return 1
      ;;
    *)
      err "No guest rootfs is available for architecture ${HOST_UNAME}."
      return 1
      ;;
  esac
}

normalize_distro() {
  case "$1" in
    nura|postmarketos|pmos|postmarket) printf '%s\n' nura ;;
    prismos|prism) printf '%s\n' prismos ;;
    ubuntu-touch|ubuntutouch|ubuntu|ut|lomiri) printf '%s\n' ubuntu-touch ;;
    debian) printf '%s\n' debian ;;
    *) printf '%s\n' "$1" ;;
  esac
}

is_known_distro() {
  case " $(normalize_distro "$1") " in
    " nura "|" prismos "|" ubuntu-touch "|" debian ") return 0 ;;
  esac
  return 1
}

distro_user() {
  case "$(normalize_distro "$1")" in
    nura) printf '%s\n' "$NURA_USER" ;;
    prismos) printf '%s\n' "$PRISM_USER" ;;
    ubuntu-touch) printf '%s\n' "$UT_USER" ;;
    debian) printf '%s\n' "$DEBIAN_USER" ;;
    *) printf '%s\n' "" ;;
  esac
}

distro_uid() {
  case "$(normalize_distro "$1")" in
    nura) printf '%s\n' "$NURA_UID" ;;
    prismos) printf '%s\n' "${PRISM_UID:-1000}" ;;
    ubuntu-touch) printf '%s\n' "$UT_UID" ;;
    debian) printf '%s\n' "$DEBIAN_UID" ;;
    *) printf '%s\n' "" ;;
  esac
}

distro_label() {
  case "$(normalize_distro "$1")" in
    nura) printf '%s\n' "Nura v26.12 (postmarketOS, ARM64 Phosh)" ;;
    prismos) printf '%s\n' "PrismOS 0.4.2 (Debian 13 ARM64 Phosh)" ;;
    ubuntu-touch) printf '%s\n' "Ubuntu Touch 24.04.2 (ARM64 Lomiri)" ;;
    debian) printf '%s\n' "Debian 13 (ARM64 Phosh)" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

distro_session() {
  case "$(normalize_distro "$1")" in
    ubuntu-touch) printf '%s\n' lomiri ;;
    *) printf '%s\n' phosh ;;
  esac
}

foreach_rootfs() {
  # Call $1 with each existing guest rootfs path. Remaining args are unused.
  local _d
  for _d in $KNOWN_DISTROS; do
    [ -d "${ROOTFS_DIR}/${_d}" ] || continue
    "$1" "${ROOTFS_DIR}/${_d}"
  done
}

note_postmarketos_alias() {
  case "$1" in
    postmarketos|pmos|postmarket)
      info "postmarketOS was renamed to Nura. Using the Nura 26.12 Phosh guest."
      ;;
  esac
}

ensure_dirs() {
  local _d _parent
  if [ "$DRY_RUN" -eq 1 ]; then return 0; fi
  detect_media_root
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

  cat > "${TERMUX_BIN}/ubuntu-touch" <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
exec su -c '/data/local/oneui-switcher/bin/oneui-switcher switch ubuntu-touch'
EOF

  cat > "${TERMUX_BIN}/debian" <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
exec su -c '/data/local/oneui-switcher/bin/oneui-switcher switch debian'
EOF

  cat > "${TERMUX_BIN}/postmarketos" <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
exec su -c '/data/local/oneui-switcher/bin/oneui-switcher switch nura'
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

  for _f in nura prism ubuntu-touch debian postmarketos switcher oneui-switcher; do
    chmod 755 "${TERMUX_BIN}/${_f}" 2>/dev/null || true
    if [ -n "$_towner" ]; then
      chown "$_towner" "${TERMUX_BIN}/${_f}" 2>/dev/null || true
    fi
  done
}

self_install() {
  local _self _gotver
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
    if download_first_ok "${SELF_BIN}.tmp" 25 \
         "$SELF_URL" \
         "$SELF_URL_JSDELIVR" \
         "$SELF_URL_RELEASE" \
         "$SELF_URL_GITHUB_RAW"; then
      if head -n 1 "${SELF_BIN}.tmp" | grep -q '^#!/bin/sh'; then
        _gotver="$(sed -n 's/^VERSION="\([^"]*\)".*/\1/p' "${SELF_BIN}.tmp" | head -n 1)"
        if [ -n "$_gotver" ] && [ "$_gotver" != "$VERSION" ]; then
          # A GitHub release asset can lag behind main. Never replace this
          # process with an older published script.
          warn "Mirror returned switcher ${_gotver}, running ${VERSION}; ignoring that copy."
          rm -f "${SELF_BIN}.tmp"
        elif ! cmp -s "${SELF_BIN}.tmp" "$SELF_BIN" 2>/dev/null; then
          mv "${SELF_BIN}.tmp" "$SELF_BIN" && chmod 755 "$SELF_BIN"
          ok "Installed/updated $SELF_BIN"
        else
          rm -f "${SELF_BIN}.tmp"
        fi
      else
        rm -f "${SELF_BIN}.tmp"
        warn "Downloaded file was not the switcher script."
      fi
    else
      rm -f "${SELF_BIN}.tmp"
      warn "Could not refresh $SELF_BIN from the download mirrors."
      print_install_commands
      if [ -x "$SELF_BIN" ]; then
        warn "Keeping the already installed copy at $SELF_BIN."
      fi
    fi
  fi
  chmod 755 "$SELF_BIN" 2>/dev/null || true
  # Convenience symlinks (may be shadowed by PATH; the full path always works)
  if [ -x "$SELF_BIN" ]; then
    mkdir -p /data/local/bin 2>/dev/null || true
    ln -sf "$SELF_BIN" /data/local/bin/oneui-switcher 2>/dev/null || true
    install_termux_shortcuts
    migrate_installed_guests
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
  elif [ -n "${HOST_BUSYBOX:-}" ] && [ -x "$HOST_BUSYBOX" ]; then
    _got="$("$HOST_BUSYBOX" sha256sum "$_file" | awk '{print $1}')"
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

curl_resolve_args() {
  # Print curl --resolve args for host $1 using a public DNS hint, if possible.
  local _host _ip _line
  _host="$1"
  _ip=""
  if command -v nslookup >/dev/null 2>&1; then
    _line="$(nslookup "$_host" 1.1.1.1 2>/dev/null | awk '/^Address: / { print $2 }' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | tail -n 1)"
    [ -n "$_line" ] && _ip="$_line"
    if [ -z "$_ip" ]; then
      _line="$(nslookup "$_host" 8.8.8.8 2>/dev/null | awk '/^Address: / { print $2 }' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | tail -n 1)"
      [ -n "$_line" ] && _ip="$_line"
    fi
  fi
  if [ -z "$_ip" ] && [ -n "${HOST_BUSYBOX:-}" ]; then
    _line="$("$HOST_BUSYBOX" nslookup "$_host" 1.1.1.1 2>/dev/null | awk '/^Address: / { print $2 }' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | tail -n 1)"
    [ -n "$_line" ] && _ip="$_line"
  fi
  if [ -n "$_ip" ]; then
    printf -- '--resolve %s:443:%s --resolve %s:80:%s' "$_host" "$_ip" "$_host" "$_ip"
  fi
}

url_host() {
  printf '%s\n' "$1" | sed -n 's|^[a-zA-Z][a-zA-Z0-9+.-]*://\([^/]*\).*|\1|p'
}

curl_fetch() {
  # Fetch $1 to $2. $3 is max seconds (0 = no max). Short connect timeout.
  local _url _dest _max _curl _host _resolve _rc
  _url="$1"
  _dest="$2"
  _max="${3:-0}"
  _curl="${HOST_CURL:-}"
  [ -n "$_curl" ] || _curl="$(find_curl 2>/dev/null || true)"
  if [ -z "$_curl" ]; then
    err "curl is required to download components. Install curl (e.g. pkg install curl in Termux)."
    return 1
  fi
  HOST_CURL="$_curl"
  _rc=1
  if [ "$_max" -gt 0 ] 2>/dev/null; then
    "$_curl" -fL --connect-timeout 8 --max-time "$_max" --retry 1 --retry-delay 1 -o "$_dest" "$_url" && return 0
  else
    "$_curl" -fL --connect-timeout 8 --retry 1 --retry-delay 1 -o "$_dest" "$_url" && return 0
  fi
  _rc=$?
  warn "Download failed from ${_url} (curl exit ${_rc}). Trying DNS fallbacks..."
  _host="$(url_host "$_url")"
  if [ "$CURL_HAS_DOH" -eq 1 ]; then
    if [ "$_max" -gt 0 ] 2>/dev/null; then
      "$_curl" -fL --connect-timeout 8 --max-time "$_max" --doh-url https://1.1.1.1/dns-query -o "$_dest" "$_url" && return 0
      "$_curl" -fL --connect-timeout 8 --max-time "$_max" --doh-url https://dns.google/dns-query -o "$_dest" "$_url" && return 0
    else
      "$_curl" -fL --connect-timeout 8 --doh-url https://1.1.1.1/dns-query -o "$_dest" "$_url" && return 0
      "$_curl" -fL --connect-timeout 8 --doh-url https://dns.google/dns-query -o "$_dest" "$_url" && return 0
    fi
  fi
  if [ -n "$_host" ]; then
    _resolve="$(curl_resolve_args "$_host")"
    if [ -n "$_resolve" ]; then
      info "Retrying ${_host} with a public DNS hint..."
      # $_resolve is a small set of --resolve flags built by this script.
      # shellcheck disable=SC2086
      if [ "$_max" -gt 0 ] 2>/dev/null; then
        "$_curl" -fL --connect-timeout 8 --max-time "$_max" $_resolve -o "$_dest" "$_url" && return 0
      else
        "$_curl" -fL --connect-timeout 8 $_resolve -o "$_dest" "$_url" && return 0
      fi
    fi
  fi
  return 1
}

download_first_ok() {
  # Download the first URL that succeeds. $1 dest, $2 max seconds, rest URLs.
  local _dest _max _url _seen
  _dest="$1"
  _max="$2"
  shift 2
  _seen=""
  for _url in "$@"; do
    [ -n "$_url" ] || continue
    case " $_seen " in *" $_url "*) continue ;; esac
    _seen="$_seen $_url"
    info "Trying ${_url}"
    rm -f "$_dest"
    if curl_fetch "$_url" "$_dest" "$_max"; then
      if [ -s "$_dest" ]; then
        ok "Downloaded from ${_url}"
        return 0
      fi
    fi
    rm -f "$_dest"
  done
  err "All download mirrors failed."
  print_install_commands
  return 1
}

mirror_urls_for() {
  # Print mirror URLs for a known artifact, one per line.
  # Order: raw.githubusercontent.com, jsDelivr, GitHub release asset, github.com raw.
  local _kind _file
  _kind="$1"
  _file="$2"
  case "$_kind" in
    self)
      printf '%s\n' "$SELF_URL"
      printf '%s\n' "$SELF_URL_JSDELIVR"
      printf '%s\n' "$SELF_URL_RELEASE"
      printf '%s\n' "$SELF_URL_GITHUB_RAW"
      ;;
    release)
      printf '%s\n' "https://raw.githubusercontent.com/${REPO_SLUG}/${REPO_BRANCH}/${_file}"
      printf '%s\n' "https://cdn.jsdelivr.net/gh/${REPO_SLUG}@${REPO_BRANCH}/${_file}"
      printf '%s\n' "${RELEASE_BASE}/${_file}"
      printf '%s\n' "https://github.com/${REPO_SLUG}/releases/download/${RELEASE_TAG}/${_file}"
      printf '%s\n' "https://github.com/${REPO_SLUG}/raw/${REPO_BRANCH}/${_file}"
      ;;
    zygone)
      printf '%s\n' "https://raw.githubusercontent.com/ravindu644/zygone/main/${_file}"
      printf '%s\n' "https://cdn.jsdelivr.net/gh/ravindu644/zygone@v1.6.0/${_file}"
      printf '%s\n' "$ZYGONE_URL"
      printf '%s\n' "https://github.com/ravindu644/zygone/releases/download/v1.6.0/${_file}"
      printf '%s\n' "https://github.com/ravindu644/zygone/raw/main/${_file}"
      ;;
    debian)
      printf '%s\n' "$DEBIAN_URL"
      printf '%s\n' "https://github.com/debuerreotype/docker-debian-artifacts/raw/dist-arm64v8/trixie/oci/blobs/rootfs.tar.gz"
      printf '%s\n' "https://cdn.jsdelivr.net/gh/debuerreotype/docker-debian-artifacts@dist-arm64v8/trixie/oci/blobs/rootfs.tar.gz"
      printf '%s\n' "https://doi-janky.infosiftr.net/job/tianon/job/debuerreotype/job/arm64v8/lastSuccessfulBuild/artifact/trixie/oci/blobs/rootfs.tar.gz"
      ;;
    ubuntutouch)
      printf '%s\n' "$UT_URL"
      printf '%s\n' "https://system-image.ubports.com/pool/${UT_POOL}"
      ;;
  esac
}

download_verified() {
  local _url _dest _sha _kind _file _max _ok _try _list
  _url="$1"
  _dest="$2"
  _sha="$3"
  _kind="${4:-}"
  _file="$(basename "$_dest")"
  if [ "$DRY_RUN" -eq 1 ]; then
    info "[DRY-RUN] download with mirrors -o $_dest $_url (sha256: $_sha)"
    return 0
  fi
  detect_host
  if [ -z "${HOST_CURL:-}" ]; then
    err "curl is required to download components. Install curl (e.g. pkg install curl in Termux)."
    return 1
  fi
  mkdir -p "$CACHE_DIR" 2>/dev/null || true
  if [ -f "$_dest" ]; then
    if verify_sha256 "$_dest" "$_sha" >/dev/null 2>&1; then
      ok "Using cached verified file: $_dest"
      return 0
    fi
    rm -f "$_dest"
  fi
  info "Downloading ${_file}..."
  _max=0
  case "$_file" in
    *.zip|oneui-switcher.sh) _max=90 ;;
  esac
  _list="${CACHE_DIR}/mirrors.$$"
  if [ -n "$_kind" ]; then
    mirror_urls_for "$_kind" "$_file" > "$_list" 2>/dev/null || printf '%s\n' "$_url" > "$_list"
    if ! grep -qx "$_url" "$_list" 2>/dev/null; then
      printf '%s\n' "$_url" >> "$_list"
    fi
  else
    printf '%s\n' "$_url" > "$_list"
  fi
  _ok=0
  while IFS= read -r _try || [ -n "$_try" ]; do
    [ -n "$_try" ] || continue
    info "Trying ${_try}"
    rm -f "${_dest}.part"
    if curl_fetch "$_try" "${_dest}.part" "$_max"; then
      mv "${_dest}.part" "$_dest"
      if verify_sha256 "$_dest" "$_sha"; then
        _ok=1
        break
      fi
      warn "Checksum failed for ${_try}; trying the next mirror."
      rm -f "$_dest"
    fi
    rm -f "${_dest}.part"
  done < "$_list"
  rm -f "$_list"
  if [ "$_ok" -eq 1 ]; then
    return 0
  fi
  err "Download failed for ${_file} from every mirror."
  print_install_commands
  return 1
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
  local _d _rf
  _d="$(normalize_distro "$1")"
  _rf="${ROOTFS_DIR}/${_d}"
  [ -d "${_rf}/usr/bin" ] || [ -d "${_rf}/usr/sbin" ] || return 1
  case "$_d" in
    ubuntu-touch)
      [ -x "${_rf}/usr/bin/lomiri" ] && [ -x "${_rf}/usr/sbin/lomiri-system-compositor" ]
      ;;
    debian)
      [ -x "${_rf}/usr/bin/phoc" ] && [ -f "${_rf}/var/lib/oneui-switcher-debian-ready" ]
      ;;
    nura|prismos)
      [ -x "${_rf}/usr/bin/phoc" ]
      ;;
    *)
      return 1
      ;;
  esac
}

install_zygone() {
  local _zip _tmp _found
  detect_host
  info "Installing Zygone v1.6.0 (native Android Wayland display + Android UI takeover)..."
  _zip="${CACHE_DIR}/${ZYGONE_ZIP}"
  download_verified "$ZYGONE_URL" "$_zip" "$ZYGONE_SHA256" zygone || return 1
  if [ "$DRY_RUN" -eq 1 ]; then return 0; fi

  _tmp="${CACHE_DIR}/zygone-extract"
  rm -rf "$_tmp"
  mkdir -p "$_tmp" "${ZYGONE_DIR}/bin"
  if command -v unzip >/dev/null 2>&1; then
    unzip -qo "$_zip" -d "$_tmp"
  elif [ -n "${HOST_BUSYBOX:-}" ] && [ -x "$HOST_BUSYBOX" ]; then
    "$HOST_BUSYBOX" unzip -qo "$_zip" -d "$_tmp"
  elif command -v busybox >/dev/null 2>&1; then
    busybox unzip -qo "$_zip" -d "$_tmp"
  else
    err "unzip is required to extract Zygone. Install unzip (e.g. pkg install unzip in Termux)."
    return 1
  fi

  _found="$(find "$_tmp" -type f -name 'zygone' | head -n 1)"
  if [ -z "$_found" ] || [ ! -f "$_found" ]; then
    err "Could not locate the zygone binary inside $ZYGONE_ZIP."
    return 1
  fi
  if [ "${HOST_ARCH_FAMILY:-}" = "armhf" ]; then
    warn "Zygone's published zip is built for ARM64. A 32-bit userspace may not be able to run it."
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
  _rf="$1"; _d="$(normalize_distro "$2")"
  _user="$(distro_user "$_d")"
  _old="$(distro_uid "$_d")"
  [ -n "$_user" ] && [ -n "$_old" ] || return 0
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
  _new="$GUEST_SAFE_UID"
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

  if ! awk -F: '$1 == "netdev" { f = 1 } END { exit !f }' "${_rf}/etc/group" 2>/dev/null; then
    printf 'netdev:x:3005:%s\n' "$_guser" >> "${_rf}/etc/group"
  fi
  for _grp in bluetooth netdev plugdev radio network; do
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
        id.indexOf("net.hadess.SensorProxy.") == 0 ||
        id.indexOf("org.ofono.") == 0) {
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
  local _rootfs _guser _home
  _rootfs="$1"
  _guser="${2:-}"
  mkdir -p "${_rootfs}/usr/local/bin" "${_rootfs}/etc/phosh" \
           "${_rootfs}/usr/share/applications"
  cat > "${_rootfs}/usr/local/bin/back-to-android" <<'EOF'
#!/bin/sh
echo "Returning to Android..."
touch /run/oneui-switcher-return 2>/dev/null || true
pkill -TERM phosh 2>/dev/null || true
pkill -TERM phoc 2>/dev/null || true
pkill -TERM lomiri 2>/dev/null || true
pkill -TERM lomiri-system-compositor 2>/dev/null || true
exit 0
EOF
  chmod 755 "${_rootfs}/usr/local/bin/back-to-android"
  ln -sf /usr/local/bin/back-to-android "${_rootfs}/usr/local/bin/android-back"
  ln -sf /usr/local/bin/back-to-android "${_rootfs}/usr/local/bin/back-to-oneui"
  ln -sf /usr/local/bin/back-to-android "${_rootfs}/usr/local/bin/oneui-back"
  cat > "${_rootfs}/usr/share/applications/back-to-android.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Back to Android
Comment=Stop the Linux guest and restore the Android UI
Exec=/usr/local/bin/back-to-android
Icon=system-shutdown
Terminal=false
Categories=System;
EOF
  chmod 644 "${_rootfs}/usr/share/applications/back-to-android.desktop"
  if [ -n "$_guser" ]; then
    _home="$(awk -F: -v u="$_guser" '$1 == u { print $6; exit }' "${_rootfs}/etc/passwd" 2>/dev/null)"
    if [ -n "$_home" ]; then
      mkdir -p "${_rootfs}${_home}/.local/share/applications"
      cp "${_rootfs}/usr/share/applications/back-to-android.desktop" \
        "${_rootfs}${_home}/.local/share/applications/back-to-android.desktop" 2>/dev/null || true
    fi
  fi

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
      install_guest_helpers "$_dest" "$(distro_user "$_kind")"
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

flatten_ut_rootfs() {
  local _to _item _stage
  # UBports system-image tarballs unpack as system/. That tree also contains
  # an Android /system mountpoint, so rename first and then move children up.
  _to="$1"
  [ -d "${_to}/system/usr" ] || return 0
  [ -d "${_to}/usr" ] && return 0
  info "Flattening Ubuntu Touch system-image layout..."
  _stage="${_to}/.ut-image"
  rm -rf "$_stage"
  mv "${_to}/system" "$_stage" || return 1
  for _item in "$_stage"/.* "$_stage"/*; do
    [ -e "$_item" ] || [ -L "$_item" ] || continue
    case "$(basename "$_item")" in
      .|..) continue ;;
    esac
    mv "$_item" "$_to/" || return 1
  done
  rmdir "$_stage" 2>/dev/null || rm -rf "$_stage"
}

ensure_guest_account() {
  local _rf _d _user _uid _home
  _rf="$1"; _d="$2"
  _user="$(distro_user "$_d")"
  _uid="$(distro_uid "$_d")"
  [ -n "$_user" ] || return 0
  if grep -q "^${_user}:" "${_rf}/etc/passwd" 2>/dev/null; then
    return 0
  fi
  info "Creating guest user '${_user}' (uid ${_uid})..."
  _home="/home/${_user}"
  mkdir -p "${_rf}${_home}"
  if ! grep -q "^${_user}:" "${_rf}/etc/group" 2>/dev/null; then
    printf '%s:x:%s:\n' "$_user" "$_uid" >> "${_rf}/etc/group"
  fi
  printf '%s:x:%s:%s::%s:/bin/bash\n' "$_user" "$_uid" "$_uid" "$_home" >> "${_rf}/etc/passwd"
  if [ -f "${_rf}/etc/shadow" ] && ! grep -q "^${_user}:" "${_rf}/etc/shadow" 2>/dev/null; then
    printf '%s:*:19000:0:99999:7:::\n' "$_user" >> "${_rf}/etc/shadow"
  fi
  chown "${_uid}:${_uid}" "${_rf}${_home}" 2>/dev/null || true
}

set_guest_password() {
  local _rf _user _pass
  _rf="$1"; _user="$2"; _pass="$3"
  [ -x "${_rf}/usr/sbin/chpasswd" ] || [ -x "${_rf}/usr/bin/chpasswd" ] || return 0
  chroot "$_rf" /usr/bin/env -i PATH="$GUEST_PATH" /bin/sh -c "echo '${_user}:${_pass}' | chpasswd" 2>/dev/null || true
}

provision_debian_guest() {
  local _rf _to
  # Official Debian minbase has apt but no Phosh. Install the real Debian
  # Phosh stack while Android networking is still up.
  _rf="$1"
  if [ "$DRY_RUN" -eq 1 ]; then
    info "[DRY-RUN] Would apt-install Phosh and NetworkManager into the Debian guest."
    return 0
  fi
  if [ -x "${_rf}/usr/bin/phoc" ] && [ -f "${_rf}/var/lib/oneui-switcher-debian-ready" ]; then
    return 0
  fi
  info "Installing Debian Phosh, NetworkManager, and modem packages (this can take several minutes)..."
  mkdir -p "${_rf}/proc" "${_rf}/sys" "${_rf}/dev" "${_rf}/etc/apt"
  if [ ! -s "${_rf}/etc/resolv.conf" ]; then
    printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "${_rf}/etc/resolv.conf"
  fi
  bind_mount /proc "${_rf}/proc" 2>/dev/null || mount -t proc proc "${_rf}/proc" 2>/dev/null || true
  bind_mount /sys "${_rf}/sys" 2>/dev/null || true
  _to=""
  if command -v timeout >/dev/null 2>&1; then _to="timeout 1200"; fi
  if $_to chroot "$_rf" /usr/bin/env -i PATH="$GUEST_PATH" HOME=/root DEBIAN_FRONTEND=noninteractive \
      /bin/sh -c 'apt-get -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 -o Acquire::Retries=2 update -qq && apt-get -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 -o Acquire::Retries=2 install -y --no-install-recommends phosh phoc squeekboard network-manager wpasupplicant modemmanager dbus-user-session polkitd pkexec udev upower bluez geoclue-2.0 iio-sensor-proxy ca-certificates sudo libnss-systemd'; then
    mkdir -p "${_rf}/var/lib"
    touch "${_rf}/var/lib/oneui-switcher-debian-ready"
    ok "Debian Phosh packages installed."
  else
    umount "${_rf}/proc" 2>/dev/null || true
    umount "${_rf}/sys" 2>/dev/null || true
    err "Could not install Debian Phosh packages. Check network access and free space, then rerun: oneui-switcher install debian"
    return 1
  fi
  umount "${_rf}/proc" 2>/dev/null || true
  umount "${_rf}/sys" 2>/dev/null || true
  return 0
}

migrate_installed_guests() {
  local _d _rf _user
  # Refresh switch-back helpers and network groups on already installed
  # guests so existing phones pick up Back to Android without a redownload.
  [ "$DRY_RUN" -eq 1 ] && return 0
  for _d in $KNOWN_DISTROS; do
    _rf="${ROOTFS_DIR}/${_d}"
    [ -d "${_rf}/usr" ] || continue
    _user="$(distro_user "$_d")"
    if [ -n "$_user" ] && grep -q "^${_user}:" "${_rf}/etc/passwd" 2>/dev/null; then
      install_guest_helpers "$_rf" "$_user"
      configure_guest_permissions "$_rf" "$_user"
    elif [ -x "${_rf}/usr/bin/phoc" ] || [ -x "${_rf}/usr/bin/lomiri" ]; then
      install_guest_helpers "$_rf" "$_user"
    fi
  done
}

install_distro() {
  local _raw _d _label _url _file _sha _dest _kind
  _raw="$1"
  case "$_raw" in
    runtime)
      detect_host
      install_zygone
      return 0
      ;;
    all)
      detect_host
      if ! rootfs_available_for_arch; then
        install_zygone || true
        return 1
      fi
      install_zygone
      install_distro nura
      install_distro prismos
      info "install all keeps the original Nura + PrismOS set. Install Ubuntu Touch or Debian separately."
      return 0
      ;;
  esac

  note_postmarketos_alias "$_raw"
  _d="$(normalize_distro "$_raw")"
  case "$_d" in
    nura)
      _url="$NURA_URL"
      _file="${CACHE_DIR}/${NURA_TARBALL}"
      _sha="$NURA_SHA256"
      _kind="release"
      ;;
    prismos)
      _url="$PRISM_URL"
      _file="${CACHE_DIR}/${PRISM_TARBALL}"
      _sha="$PRISM_SHA256"
      _kind="release"
      ;;
    ubuntu-touch)
      _url="$UT_URL"
      _file="${CACHE_DIR}/${UT_TARBALL}"
      _sha="$UT_SHA256"
      _kind="ubuntutouch"
      ;;
    debian)
      _url="$DEBIAN_URL"
      _file="${CACHE_DIR}/${DEBIAN_TARBALL}"
      _sha="$DEBIAN_SHA256"
      _kind="debian"
      ;;
    *)
      err "Unknown install target: $_raw (use: nura, prismos, ubuntu-touch, debian, postmarketos, runtime, all)"
      return 1
      ;;
  esac
  _label="$(distro_label "$_d")"

  ensure_dirs
  detect_host
  if ! rootfs_available_for_arch; then
    return 1
  fi
  if [ ! -x "$ZYGONE_BIN" ]; then
    install_zygone || warn "Zygone install failed; continuing with distro install."
  fi

  info "Installing $_label..."
  download_verified "$_url" "$_file" "$_sha" "$_kind" || return 1
  if [ "$DRY_RUN" -eq 1 ]; then
    info "[DRY-RUN] Would extract $_file into ${ROOTFS_DIR}/${_d}"
    [ "$_d" = "debian" ] && info "[DRY-RUN] Would apt-install Phosh into the Debian guest."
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
  info "Extracting rootfs to $_dest (this may take several minutes on flash storage)..."
  if ! extract_rootfs "$_file" "$_dest"; then
    err "Extraction failed for $_file (check free space on /data)."
    return 1
  fi
  if [ "$_d" = "ubuntu-touch" ]; then
    flatten_ut_rootfs "$_dest" || return 1
  fi
  ensure_guest_account "$_dest" "$_d"
  if [ "$_d" = "ubuntu-touch" ]; then
    set_guest_password "$_dest" "$UT_USER" "phablet"
  elif [ "$_d" = "debian" ]; then
    set_guest_password "$_dest" "$DEBIAN_USER" "debian"
  fi
  if [ "$_d" = "debian" ]; then
    if ! provision_debian_guest "$_dest"; then
      return 1
    fi
  fi
  if ! verify_extraction "$_d" "$_dest"; then
    return 1
  fi
  if ! prepare_guest_ids "$_dest" "$_d"; then
    err "Could not remap the ${_d} guest user. The rootfs was left in place so install can be retried."
    return 1
  fi
  install_guest_helpers "$_dest" "$(distro_user "$_d")"
  configure_guest_permissions "$_dest" "$(distro_user "$_d")"
  rm -f "$_file"
  ok "$_label installed at $_dest"
}


xz_decompress_stdout() {
  local _arc
  _arc="$1"
  if command -v xz >/dev/null 2>&1; then
    xz -dc "$_arc"
    return $?
  fi
  if [ -x "${TERMUX_BIN}/xz" ]; then
    "${TERMUX_BIN}/xz" -dc "$_arc"
    return $?
  fi
  if [ -n "${HOST_BUSYBOX:-}" ] && [ -x "$HOST_BUSYBOX" ]; then
    "$HOST_BUSYBOX" xz -dc "$_arc" 2>/dev/null && return 0
  fi
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import lzma,sys; sys.stdout.buffer.write(lzma.open(sys.argv[1]).read())' "$_arc"
    return $?
  fi
  err "xz is required to extract this rootfs. Install xz (Termux: pkg install xz-utils)."
  return 1
}

extract_rootfs() {
  local _arc _to _tar _flags
  # Preserve numeric ownership, permissions and setuid bits.
  # toybox tar (Android /system/bin/tar) keeps owner and mode when run as root,
  # but prefer GNU tar from Termux or busybox when present.
  _arc="$1"; _to="$2"
  _tar="tar"
  if [ -x "${TERMUX_BIN}/tar" ] && "${TERMUX_BIN}/tar" --version 2>/dev/null | grep -q 'GNU tar'; then
    info "Extracting with Termux GNU tar..."
    _tar="${TERMUX_BIN}/tar"
  elif [ -n "${HOST_BUSYBOX:-}" ] && [ -x "$HOST_BUSYBOX" ] && "$HOST_BUSYBOX" tar --help 2>&1 | grep -q 'tar'; then
    info "Extracting with busybox tar (${HOST_BUSYBOX})..."
    "$HOST_BUSYBOX" tar --help >/dev/null 2>&1
    case "$_arc" in
      *.xz|*.txz)
        xz_decompress_stdout "$_arc" | "$HOST_BUSYBOX" tar -xpf - -C "$_to"
        return $?
        ;;
    esac
    "$HOST_BUSYBOX" tar -xzpf "$_arc" -C "$_to"
    return $?
  elif command -v busybox >/dev/null 2>&1 && busybox tar --help 2>&1 | grep -q 'tar'; then
    info "Extracting with busybox tar..."
    case "$_arc" in
      *.xz|*.txz)
        xz_decompress_stdout "$_arc" | busybox tar -xpf - -C "$_to"
        return $?
        ;;
    esac
    busybox tar -xzpf "$_arc" -C "$_to"
    return $?
  else
    info "Extracting with $(command -v tar || echo tar)..."
  fi
  case "$_arc" in
    *.xz|*.txz)
      if "$_tar" --numeric-owner -xJpf "$_arc" -C "$_to" 2>/dev/null; then
        return 0
      fi
      xz_decompress_stdout "$_arc" | "$_tar" --numeric-owner -xpf - -C "$_to" 2>/dev/null \
        || xz_decompress_stdout "$_arc" | tar -xpf - -C "$_to"
      return $?
      ;;
    *)
      "$_tar" --numeric-owner -xzpf "$_arc" -C "$_to" 2>/dev/null \
        || tar -xzpf "$_arc" -C "$_to" 2>/dev/null \
        || tar -xzf "$_arc" -C "$_to"
      return $?
      ;;
  esac
}

verify_extraction() {
  local _d _to _own
  _d="$(normalize_distro "$1")"; _to="$2"
  case "$_d" in
    ubuntu-touch)
      if [ ! -x "${_to}/usr/bin/lomiri" ] || [ ! -x "${_to}/usr/sbin/lomiri-system-compositor" ]; then
        err "ubuntu-touch rootfs is incomplete after extraction (Lomiri missing)."
        return 1
      fi
      ;;
    *)
      if [ ! -x "${_to}/usr/bin/phoc" ]; then
        err "${_d} rootfs is incomplete after extraction (phoc missing)."
        return 1
      fi
      ;;
  esac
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
  elif [ "$_d" = "prismos" ]; then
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

unmount_all_guests() {
  local _d _rc=0
  for _d in $KNOWN_DISTROS; do
    unmount_guest "${ROOTFS_DIR}/${_d}" || _rc=1
  done
  return $_rc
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
  for _rf in "${ROOTFS_DIR}/nura" "${ROOTFS_DIR}/prismos" "${ROOTFS_DIR}/ubuntu-touch" "${ROOTFS_DIR}/debian"; do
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
    echo "One UI Linux Switcher v${VERSION} experimental — Switch Diagnostic Log"
    echo "Timestamp: $(date -Iseconds 2>/dev/null || date)"
    echo "Target Distro: ${_distro}"
    echo "Selected Runtime: ${_runtime}"
    echo "Selected Display Backend: ${_display}"
    echo "================================================================"
    echo ""
    echo "--- DEVICE & KERNEL ---"
    uname -a 2>&1 || true
    cat /proc/version 2>&1 || true
    echo "Arch family: ${HOST_ARCH_FAMILY:-unknown}"
    echo "Root manager: ${HOST_ROOT_MANAGER:-unknown}"
    echo "BusyBox: ${HOST_BUSYBOX:-none}"
    echo "Wi-Fi iface: ${HOST_WIFI_IFACE:-unknown}"
    echo "Shared storage: ${MEDIA_ROOT:-unknown}"
    echo "Skin: ${HOST_SKIN:-unknown} samsung=${HOST_IS_SAMSUNG:-0}"
    if command -v getprop >/dev/null 2>&1; then
      echo "Model: $(getprop ro.product.model 2>/dev/null)"
      echo "Device: $(getprop ro.product.device 2>/dev/null)"
      echo "Manufacturer: $(getprop ro.product.manufacturer 2>/dev/null)"
      echo "Android: $(getprop ro.build.version.release 2>/dev/null) (SDK $(getprop ro.build.version.sdk 2>/dev/null))"
      echo "Build: $(getprop ro.build.display.id 2>/dev/null)"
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
    echo "Detected display nodes: $(list_display_nodes)"
    echo "Detected touch nodes: $(list_touch_nodes)"
    echo "Detected Volume Down nodes: $(list_voldown_nodes | tr '\n' ' ')"
    echo ""
    echo "--- INPUT DEVICES (/dev/input/*) ---"
    ls -la /dev/input/* 2>&1 || true
    if [ -r /proc/bus/input/devices ]; then
      grep -E '^(I:|N:|H:|B: KEY)' /proc/bus/input/devices 2>&1 || true
    fi
    if [ -n "${HOST_GETEVENT:-}" ]; then
      echo "--- GETEVENT -PL ---"
      "$HOST_GETEVENT" -pl 2>&1 | head -n 80 || true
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
  # SurfaceFlinger often stays up during a Zygone takeover, so it is not used
  # as the "Android UI is back" signal. zygote / system_server are.
  pidof zygote >/dev/null 2>&1 \
    || pidof zygote64 >/dev/null 2>&1 \
    || pidof zygote_secondary >/dev/null 2>&1 \
    || pidof system_server >/dev/null 2>&1 \
    || [ "$(prop init.svc.zygote)" = "running" ] \
    || [ "$(prop init.svc.zygote64)" = "running" ]
}

svc_start() {
  # Start an Android init service if the start/setprop tools exist.
  local _svc
  _svc="$1"
  [ -n "$_svc" ] || return 0
  start "$_svc" 2>/dev/null || true
  if command -v setprop >/dev/null 2>&1; then
    setprop "ctl.start" "$_svc" 2>/dev/null || true
  fi
}

svc_stop() {
  local _svc
  _svc="$1"
  [ -n "$_svc" ] || return 0
  stop "$_svc" 2>/dev/null || true
  if command -v setprop >/dev/null 2>&1; then
    setprop "ctl.stop" "$_svc" 2>/dev/null || true
  fi
}

samsung_wake_touch() {
  # Samsung-only: One UI can leave the touchscreen disabled after the screen
  # turns off. Other vendors use different nodes; do not write those here.
  local _n
  [ "${HOST_IS_SAMSUNG:-0}" -eq 1 ] || return 0
  for _n in /sys/class/sec/tsp/input/enabled \
            /sys/class/sec/tsp1/input/enabled \
            /sys/class/sec_touchscreen/enabled; do
    if [ -w "$_n" ]; then
      echo 1 > "$_n" 2>/dev/null || true
    fi
  done
}

start_android_ui() {
  # Generic restore of the Android UI. Zygone stop is tried first by the
  # caller. These starts cover AOSP, Pixel, Xiaomi, Samsung, and others.
  echo "[RESTORE] Starting Android framework services (zygote / SurfaceFlinger)..."
  svc_start surfaceflinger
  svc_start zygote
  svc_start zygote64
  svc_start zygote_secondary
  svc_start bootanim
  # Bare "start" asks init to start stopped services on many Android builds.
  start 2>/dev/null || true
  if [ "${HOST_IS_SAMSUNG:-0}" -eq 1 ]; then
    echo "[RESTORE] Samsung / One UI detected; applying Samsung touch wake."
    samsung_wake_touch
    svc_start surfaceflinger
    svc_start zygote
  fi
}

stop_android_ui_generic() {
  # Last-resort stop of the framework only. SurfaceFlinger is left running
  # because Zygone draws through it; stopping it can blank the panel.
  echo "[DISPLAY] Android framework still looks running; asking init to stop zygote..."
  svc_stop zygote
  svc_stop zygote64
  svc_stop zygote_secondary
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
  for _rf in "${ROOTFS_DIR}/nura" "${ROOTFS_DIR}/prismos" "${ROOTFS_DIR}/ubuntu-touch" "${ROOTFS_DIR}/debian"; do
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
  local _wifi _n
  if [ -n "${HOST_WIFI_IFACE:-}" ]; then
    printf '%s\n' "$HOST_WIFI_IFACE"
    return 0
  fi
  detect_wifi_iface >/dev/null 2>&1 || true
  if [ -n "${HOST_WIFI_IFACE:-}" ]; then
    printf '%s\n' "$HOST_WIFI_IFACE"
    return 0
  fi
  _wifi="$(prop wifi.interface)"
  case "$_wifi" in
    ''|*[!A-Za-z0-9._-]*) _wifi="" ;;
  esac
  if [ -n "$_wifi" ]; then
    printf '%s\n' "$_wifi"
    return 0
  fi
  for _n in /sys/class/net/*; do
    [ -d "$_n" ] || continue
    if [ -d "${_n}/wireless" ] || [ -d "${_n}/phy80211" ]; then
      basename "$_n"
      return 0
    fi
  done
  echo "[WIFI] No Wi-Fi interface detected; using wlan0 as a last guess." >&2
  printf '%s\n' "wlan0"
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

list_mobile_ifaces() {
  local _n _name
  for _n in /sys/class/net/*; do
    [ -d "$_n" ] || continue
    _name="$(basename "$_n")"
    case "$_name" in
      rmnet*|ccmni*|wwan*|pdp*|seth_lte*|v4-rmnet*|rmnet_data*|usb*)
        printf '%s\n' "$_name"
        ;;
    esac
  done
}

bypass_netd_unreachable_rule() {
  # After Zygone takeover, netd can leave "32000: from all unreachable"
  # in front of the main table. A guest cannot send packets until a
  # higher-priority lookup of main is added. Documented by Zygone.
  if command -v ip >/dev/null 2>&1; then
    ip rule del pref "$NETD_BYPASS_PREF" >/dev/null 2>&1 || true
    if ip rule add pref "$NETD_BYPASS_PREF" lookup main >/dev/null 2>&1; then
      echo "[NET] Added ip rule pref ${NETD_BYPASS_PREF} lookup main to bypass netd unreachable."
      echo 1 > "${STATE_DIR}/netd-bypass" 2>/dev/null || true
    else
      echo "[NET] Could not add the netd bypass rule; guest networking may fail."
    fi
  fi
}

restore_android_net_rules() {
  if [ -f "${STATE_DIR}/netd-bypass" ]; then
    ip rule del pref "$NETD_BYPASS_PREF" >/dev/null 2>&1 || true
    rm -f "${STATE_DIR}/netd-bypass"
    echo "[RESTORE] Removed guest netd bypass rule."
  fi
}

prepare_mobile_for_guest() {
  # Keep cellular interfaces that Android already brought up. Do not flush
  # their addresses: the PDP context may still be alive after the UI stops.
  local _if _dns1 _dns2
  echo "[MODEM] Cellular interfaces: $(list_mobile_ifaces | tr '\n' ' ')"
  for _if in $(list_mobile_ifaces); do
    ip link set "$_if" up 2>/dev/null || true
    echo "[MODEM] ${_if} operstate=$(cat /sys/class/net/${_if}/operstate 2>/dev/null || echo unknown) addr=$(ip -o addr show dev "$_if" 2>/dev/null | awk '{print $4}' | tr '\n' ' ')"
  done
  _dns1="$(prop net.dns1)"
  _dns2="$(prop net.dns2)"
  if [ -n "$_dns1" ]; then
    echo "[MODEM] Android DNS before switch: ${_dns1} ${_dns2}"
    printf '%s\n' "$_dns1" > "${STATE_DIR}/android-dns1" 2>/dev/null || true
    [ -n "$_dns2" ] && printf '%s\n' "$_dns2" > "${STATE_DIR}/android-dns2" 2>/dev/null || true
  fi
}

prepare_wifi_for_guest() {
  # Zygone takeover sets the Wi-Fi interface down and flushes its address.
  # Android may also leave the chip soft-blocked. Bring the interface back
  # before the guest starts NetworkManager.
  local _wifi _i _n
  stop wpa_supplicant 2>/dev/null || true
  stop vendor.wpa_supplicant 2>/dev/null || true
  bypass_netd_unreachable_rule
  prepare_mobile_for_guest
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
    echo "[WIFI] ${_wifi:-unknown} is missing after takeover; guest will try to recreate it."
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
  restore_android_net_rules
}

watch_android_return() {
  local _rootfs _seen_down _k
  _rootfs="$1"
  _seen_down=0
  while :; do
    if [ -f "${_rootfs}/run/oneui-switcher-return" ] || [ -f "${STATE_DIR}/return-requested" ]; then
      echo "[WATCH] Return to Android requested."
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
      /usr/bin/phoc|/usr/bin/phoc\ *|*/usr/bin/phoc|*/usr/bin/phoc\ *|/usr/libexec/phosh|/usr/libexec/phosh\ *|*/usr/libexec/phosh|*/usr/libexec/phosh\ *|phoc|phoc\ *|phosh|phosh\ *|/usr/bin/lomiri|/usr/bin/lomiri\ *|*/usr/bin/lomiri|*/usr/bin/lomiri\ *|/usr/sbin/lomiri-system-compositor|/usr/sbin/lomiri-system-compositor\ *|*/lomiri-system-compositor|*/lomiri-system-compositor\ *|lomiri|lomiri\ *)
        kill "-${_sig}" "$_pid" 2>/dev/null || true
        continue
        ;;
    esac
    _exe="$(readlink "${_p}/exe" 2>/dev/null || true)"
    case "$_exe" in
      */phoc|*/phosh|*/lomiri|*/lomiri-system-compositor)
        kill "-${_sig}" "$_pid" 2>/dev/null || true
        ;;
    esac
  done
}

restore_ip_forward() {
  local _rf _prev
  for _rf in "${ROOTFS_DIR}/nura" "${ROOTFS_DIR}/prismos" "${ROOTFS_DIR}/ubuntu-touch" "${ROOTFS_DIR}/debian"; do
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
  detect_host
  echo "[RESTORE] Restoring the Android UI (${HOST_SKIN:-Android}) at $(date -Iseconds 2>/dev/null || date)..."
  if [ -n "${HWKEY_PID:-}" ]; then
    kill "$HWKEY_PID" 2>/dev/null || true
  fi
  if [ -f "${STATE_DIR}/hwkey.pid" ]; then
    kill "$(cat "${STATE_DIR}/hwkey.pid" 2>/dev/null)" 2>/dev/null || true
  fi
  kill_guest_desktops TERM
  stop_guest_daemons
  restore_ip_forward
  sleep 1
  kill_guest_desktops KILL

  unmount_all_guests || echo "[RESTORE] WARNING: guest mounts remain"
  restore_android_net_rules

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
    echo "[RESTORE] Android UI not running after zygone stop; starting framework services..."
    start_android_ui
    sleep 2
  fi
  if ! android_ui_running; then
    echo "[RESTORE] Android UI still not running; retrying generic start."
    start_android_ui
  fi
  samsung_wake_touch
  restore_android_wifi

  rm -f "${STATE_DIR}/active" "${STATE_DIR}/return-requested" "${STATE_DIR}/hwkey.pid" "${STATE_DIR}/daemon.pid"
  RESTORED_ONCE=1
  echo "[RESTORE] Android UI restore sequence complete. If the screen stays dark, reboot; a reboot always returns to Android."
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
  for _bb in \
    "${HOST_BUSYBOX:-}" \
    "$(command -v busybox 2>/dev/null)" \
    /data/adb/ap/bin/busybox \
    /data/adb/ksu/bin/busybox \
    /data/adb/ksunext/bin/busybox \
    /data/adb/magisk/busybox \
    /sbin/.magisk/busybox \
    /system/xbin/busybox
  do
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

guest_has_bin() {
  local _rf _b
  _rf="$1"; _b="$2"
  [ -x "${_rf}/usr/sbin/${_b}" ] || [ -x "${_rf}/usr/bin/${_b}" ] \
    || [ -x "${_rf}/usr/libexec/${_b}" ] || [ -x "${_rf}/usr/lib/bluetooth/${_b}" ] \
    || [ -x "${_rf}/usr/libexec/bluetooth/${_b}" ]
}

ensure_guest_packages() {
  # Install missing core hardware/network daemons while Android networking is
  # still up (before Zygone takeover). Non-fatal if offline.
  # A previous stamp is ignored when NetworkManager or wpa_supplicant is still
  # missing, which is what left the Phosh Wi-Fi menu unable to prompt or join.
  local _rf="$1" _distro="$2" _stamp _need=0 _b _to
  _distro="$(normalize_distro "$_distro")"
  _stamp="${_rf}/var/lib/oneui-switcher-pkgs-0.4.0"
  if [ -f "$_stamp" ] && guest_has_bin "$_rf" NetworkManager && guest_has_bin "$_rf" wpa_supplicant; then
    return 0
  fi
  if { [ "$_distro" = "prismos" ] || [ "$_distro" = "debian" ]; } && [ -x "${_rf}/usr/bin/apt-get" ]; then
    for _b in NetworkManager wpa_supplicant bluetoothd ModemManager geoclue iio-sensor-proxy; do
      if ! guest_has_bin "$_rf" "$_b"; then
        _need=1
        break
      fi
    done
    if [ "$_need" -eq 1 ]; then
      echo "[PKGS] Installing missing ${_distro} daemons while Android network is up..."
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
        echo "[PKGS] ${_distro} daemon packages installed."
      else
        echo "[PKGS] WARNING: Could not install ${_distro} packages (offline, apt error, or timed out after 600 s); continuing."
      fi
    else
      mkdir -p "${_rf}/var/lib"
      touch "$_stamp"
    fi
  else
    mkdir -p "${_rf}/var/lib"
    if guest_has_bin "$_rf" NetworkManager; then
      touch "$_stamp"
    else
      echo "[PKGS] NetworkManager is missing in ${_distro}; Wi-Fi join and password prompts will fail."
    fi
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
plugins=keyfile

[device]
wifi.scan-rand-mac-address=no
wifi.backend=wpa_supplicant

[keyfile]
unmanaged-devices=none

[connection]
wifi.cloned-mac-address=preserve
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

  printf '%s\n' "$(wifi_iface_name)" > "${_rf}/tmp/oneui-wifi-iface" 2>/dev/null || true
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
if [ -r /tmp/oneui-wifi-iface ]; then
  _wifi="$(cat /tmp/oneui-wifi-iface 2>/dev/null || true)"
fi
for _n in /sys/class/net/*; do
  [ -d "$_n" ] || continue
  if [ -d "${_n}/wireless" ] || [ -d "${_n}/phy80211" ]; then
    _wifi="$(basename "$_n")"
    break
  fi
done
if [ -z "$_wifi" ] && [ -d /sys/class/ieee80211 ]; then
  [ -n "$_wifi" ] || _wifi="wlan0"
  for _phy in /sys/class/ieee80211/*; do
    [ -d "$_phy" ] || continue
    if command -v iw >/dev/null 2>&1; then
      iw phy "$(basename "$_phy")" interface add "$_wifi" type managed >> "$LOG" 2>&1 || true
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

# Ubuntu Touch uses ofono + the binder RIL plugin. Phosh guests use
# ModemManager. Start whichever the image actually ships.
for _of in /usr/sbin/ofonod /usr/bin/ofonod; do
  if [ -x "$_of" ]; then
    start_bg ofonod "$_of" -n
    break
  fi
done
if command -v nmcli >/dev/null 2>&1; then
  nmcli radio wwan on >> "$LOG" 2>&1 || true
  nmcli connection up id "mobile" >> "$LOG" 2>&1 || true
fi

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

watch_voldown_escape() {
  # Backup Volume Down escape. Zygone already watches this key; this watcher
  # scans every matching /dev/input node so a device-specific event number is
  # never hardcoded. Hold Volume Down for 5 seconds to request restore.
  local _nodes _held _now _line _ge _elog _gpid
  _nodes="$(list_voldown_nodes)"
  if [ -z "$_nodes" ]; then
    echo "[WATCH] Volume Down key was not found on /dev/input. Use back-to-android, reboot, or oneui-switcher back."
    return 0
  fi
  echo "[WATCH] Volume Down nodes: $(printf '%s' "$_nodes" | tr '\n' ' ')"
  _ge="${HOST_GETEVENT:-}"
  if [ -z "$_ge" ]; then
    echo "[WATCH] getevent is missing; Volume Down backup watcher cannot read keys. Zygone, back-to-android, and reboot still restore Android."
    return 0
  fi
  _held=0
  _elog="${STATE_DIR}/voldown.events"
  : > "$_elog" 2>/dev/null || true
  # Stream labelled events from every input node. A hold produces DOWN and then
  # silence until UP, so the timer cannot depend on more key events arriving.
  "$_ge" -ql >> "$_elog" 2>/dev/null &
  _gpid=$!
  while :; do
    if [ -f "${STATE_DIR}/return-requested" ]; then
      kill "$_gpid" 2>/dev/null || true
      return 0
    fi
    _line="$(grep KEY_VOLUMEDOWN "$_elog" 2>/dev/null | tail -n 1 || true)"
    _now="$(date +%s 2>/dev/null || echo 0)"
    case "$_line" in
      *DOWN*)
        [ "$_held" -eq 0 ] && _held="$_now"
        ;;
      *UP*)
        _held=0
        ;;
    esac
    if [ "$_held" -gt 0 ] 2>/dev/null && [ "$_now" -gt 0 ] 2>/dev/null; then
      if [ $(( _now - _held )) -ge 5 ]; then
        echo "[WATCH] Volume Down held for 5 seconds; requesting Android restore."
        touch "${STATE_DIR}/return-requested" 2>/dev/null || true
        kill "$_gpid" 2>/dev/null || true
        return 0
      fi
    fi
    sleep 1
  done
}

daemon_cleanup() {
  echo "[RESTORE] Switch process exiting; cleaning up."
  if [ -n "${DAEMON_WATCH_PID:-}" ]; then kill "$DAEMON_WATCH_PID" 2>/dev/null || true; fi
  if [ -n "${DAEMON_SYNC_PID:-}" ]; then kill "$DAEMON_SYNC_PID" 2>/dev/null || true; fi
  if [ -n "${HWKEY_PID:-}" ]; then kill "$HWKEY_PID" 2>/dev/null || true; fi
  if [ "${DAEMON_ACTIVE:-0}" = "1" ]; then
    if [ "${DAEMON_TOOK_OVER:-0}" = "1" ]; then
      restore_oneui
    else
      echo "[RESTORE] The Android UI was not stopped; unmounting guest only."
      unmount_all_guests || true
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

  _distro="$(normalize_distro "$_distro")"
  _guser="$(distro_user "$_distro")"
  if [ -z "$_guser" ]; then
    echo "[ERR] Unknown distro: $_distro"
    exit 1
  fi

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

  detect_host
  _runtime="$(detect_runtime)"
  _display="$(detect_display_backend)"

  write_switch_diagnostics "$_distro" "$_runtime" "$_display"
  sync_log_to_sdcard "$_log_file"

  echo "[DETECT] display nodes: $(list_display_nodes)"
  echo "[DETECT] touch nodes: $(list_touch_nodes)"
  echo "[DETECT] Volume Down nodes: $(list_voldown_nodes | tr '\n' ' ')"
  if [ -z "$(list_display_nodes)" ]; then
    echo "[DETECT] No DRM/framebuffer nodes were listed. Zygone remains the display path; switch continues only if zygone check passed."
  fi
  if [ -z "$(list_touch_nodes)" ]; then
    echo "[DETECT] No touchscreen node was identified. The guest may show without touch; Volume Down / back-to-android / reboot still restore Android."
  fi
  if [ -z "$(list_voldown_nodes)" ]; then
    echo "[DETECT] Volume Down was not found on /dev/input. Keep back-to-android and reboot as restore paths."
  fi

  if [ "$_display" != "zygone" ]; then
    echo "[ERR] Zygone is not ready (display: ${_display}). Refusing to switch; the Android UI was not touched."
    echo "[ERR] Run '${SELF_BIN} install runtime' and check '${ZYGONE_BIN} check'."
    append_zygone_log
    sync_log_to_sdcard "$_log_file"
    exit 1
  fi

  # Remap before mounting proc/sys/dev and before Zygone takeover, so a
  # large PrismOS tree cannot hang the phone after One UI is already stopped.
  if ! prepare_guest_ids "$_rootfs" "$_distro"; then
    echo "[ERR] Guest user remap did not finish. The Android UI was not stopped. Rerun the switch to continue."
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
    echo "[ERR] Guest /dev is not usable. Not stopping the Android UI."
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
  echo "[DISPLAY] Running zygone takeover (stops the Android UI)..."
  samsung_wake_touch
  if ! "$ZYGONE_BIN" takeover 2>&1; then
    echo "[ERR] zygone takeover was refused or failed. Not starting the guest."
    exit 1
  fi
  if [ ! -S "${ZYGONE_GUEST}/wayland-0" ]; then
    echo "[ERR] Zygone Wayland socket missing at ${ZYGONE_GUEST}/wayland-0 after takeover."
    exit 1
  fi
  if android_ui_running; then
    echo "[DISPLAY] Zygone takeover returned, but the Android UI still looks running."
    stop_android_ui_generic
    sleep 1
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

  if [ "$(distro_session "$_distro")" = "lomiri" ]; then
    cat > "${_rootfs}/tmp/oneui-guest-launch.sh" <<EOF
#!/bin/sh
export PATH=${GUEST_PATH}
export HOME=${_ghome}
export USER=${_guser}
export LOGNAME=${_guser}
export XDG_RUNTIME_DIR=/run/user/${_guid}
export XDG_SESSION_TYPE=wayland
export XDG_CURRENT_DESKTOP=Lomiri
export XDG_SESSION_DESKTOP=lomiri
export WAYLAND_DISPLAY=/run/zygone/wayland-0
export QT_QPA_PLATFORM=wayland
export QT_WAYLAND_DISABLE_WINDOWDECORATION=1
export GDK_BACKEND=wayland
export MIR_SERVER_WAYLAND_HOST=/run/zygone/wayland-0
export MIR_SERVER_CONSOLE_PROVIDER=none
unset LD_LIBRARY_PATH LD_PRELOAD
# Real Ubuntu Touch Lomiri on nested Mir, hosted by the Zygone Wayland socket.
if [ -x /usr/sbin/lomiri-system-compositor ]; then
  /usr/sbin/lomiri-system-compositor --wayland-host /run/zygone/wayland-0 --console-provider=none >/tmp/oneui-lomiri-comp.log 2>&1 &
  sleep 2
fi
if [ -x /usr/libexec/lomiri-indicator-network/lomiri-indicator-network-secret-agent ]; then
  /usr/libexec/lomiri-indicator-network/lomiri-indicator-network-secret-agent >/tmp/oneui-lomiri-nm-agent.log 2>&1 &
fi
exec /usr/bin/dbus-run-session -- /usr/bin/lomiri
EOF
  else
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
  fi
  chmod 755 "${_rootfs}/tmp/oneui-guest-launch.sh"

  echo "[GUEST] Launching real $(distro_session "$_distro") desktop for ${_distro} as user '${_guser}' (UID ${_guid}) via ${_runtime}..."
  sync_log_to_sdcard "$_log_file"

  ( trap - EXIT; watch_android_return "$_rootfs" ) &
  DAEMON_WATCH_PID=$!
  ( trap - EXIT; watch_voldown_escape ) &
  HWKEY_PID=$!
  echo "$HWKEY_PID" > "${STATE_DIR}/hwkey.pid" 2>/dev/null || true
  (
    trap - EXIT
    while sleep 5; do
      sync_log_to_sdcard "$DAEMON_LOG_FILE"
    done
  ) &
  DAEMON_SYNC_PID=$!

  # Guest gets a Linux PATH and HOME. Start system daemons, then launch Phosh.
  # shellcheck disable=SC2016
  if [ "$(distro_session "$_distro")" = "lomiri" ]; then
    chroot "$_rootfs" /usr/bin/env -i \
      PATH="$GUEST_PATH" HOME=/root USER=root LOGNAME=root TERM=linux \
      /bin/sh -c '/tmp/oneui-start-daemons.sh; if [ -x /usr/sbin/lomiri-system-compositor ]; then MIR_SERVER_WAYLAND_HOST=/run/zygone/wayland-0 WAYLAND_DISPLAY=/run/zygone/wayland-0 /usr/sbin/lomiri-system-compositor --wayland-host /run/zygone/wayland-0 --console-provider=none >/tmp/oneui-lomiri-comp.log 2>&1 & sleep 2; fi; exec /usr/bin/su - "$1" -c /tmp/oneui-guest-launch.sh' sh "$_guser" 2>&1
  else
    chroot "$_rootfs" /usr/bin/env -i \
      PATH="$GUEST_PATH" HOME=/root USER=root LOGNAME=root TERM=linux \
      /bin/sh -c '/tmp/oneui-start-daemons.sh; exec /usr/bin/su - "$1" -c /tmp/oneui-guest-launch.sh' sh "$_guser" 2>&1
  fi
  _rc=$?

  echo "[GUEST] Phosh session exited with code ${_rc} at $(date -Iseconds 2>/dev/null || date)"
  sync_log_to_sdcard "$_log_file"
  # Restore here as well as in the EXIT trap. mksh runs the EXIT trap after
  # this function returns, and restore_oneui only acts once.
  daemon_cleanup
}
cmd_switch() {
  local _raw _distro _display _oldpid _ts _log_file _log_out
  _raw="${1:-}"
  note_postmarketos_alias "$_raw"
  _distro="$(normalize_distro "$_raw")"
  if ! is_known_distro "$_distro"; then
    err "Usage: oneui-switcher switch <nura|prismos|ubuntu-touch|debian|postmarketos>"
    return 1
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    info "[DRY-RUN] Would detach switcher daemon, log diagnostics, shut down the Android UI via Zygone takeover, and launch real ${_distro} $(distro_session "$_distro") GUI."
    return 0
  fi

  detect_host
  if ! check_android_version; then
    return 1
  fi
  if ! rootfs_available_for_arch; then
    return 1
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
    err "Zygone check did not pass (display: ${_display}). Refusing to switch so the Android UI is not left stopped."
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
        unmount_all_guests 2>/dev/null || true
        rm -f "${STATE_DIR}/daemon.pid" "${STATE_DIR}/active" "${STATE_DIR}/return-requested"
      else
        err "A switch is already running (pid ${_oldpid}). Return to the Android UI first."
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
  info "The Android UI (${HOST_SKIN}) will shut down in ~2 seconds. Your terminal will close — this is expected."
  info "Return to Android anytime:"
  info "  - Hold Volume Down for 5 seconds"
  info "  - OR tap Back to Android in the guest app list"
  info "  - OR run 'back-to-android' inside the guest terminal"
  info "  - OR reboot the phone (always boots back to Android)"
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
    info "[DRY-RUN] Would stop the guest desktop, unmount guest rootfs, stop Zygone takeover, and restore the Android UI."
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
  ok "Android UI restore triggered."
}

distro_status_line() {
  local _d _st
  _d="$1"
  _st="Not installed"
  is_distro_installed "$_d" && _st="Installed ($(du -sh "${ROOTFS_DIR}/${_d}" 2>/dev/null | awk '{print $1}'))"
  printf '%s\n' "$_st"
}

cmd_status() {
  local _arch _kern _rt _disp _nura_st _prism_st _ut_st _deb_st _active _devs _dev
  _arch="$(uname -m 2>/dev/null || echo unknown)"
  _kern="$(uname -r 2>/dev/null || echo unknown)"
  _rt="$(detect_runtime)"
  _disp="$(detect_display_backend)"
  _nura_st="$(distro_status_line nura)"
  _prism_st="$(distro_status_line prismos)"
  _ut_st="$(distro_status_line ubuntu-touch)"
  _deb_st="$(distro_status_line debian)"
  detect_host
  _active="Android UI (host)"
  if [ -f "${STATE_DIR}/active" ]; then
    _active="$(cat "${STATE_DIR}/active")"
  fi

  printf '%s=== One UI Linux Switcher v%s experimental Status ===%s\n' "$C_BOLD" "$VERSION" "$C_RESET"
  printf '  Architecture : %s (%s)\n' "$_arch" "${HOST_ARCH_FAMILY:-unknown}"
  printf '  Kernel       : %s\n' "$_kern"
  printf '  Android      : %s (SDK %s)\n' "${HOST_ANDROID_REL:-unknown}" "${HOST_ANDROID_SDK:-unknown}"
  printf '  Device       : %s %s (%s)\n' "${HOST_MANUFACTURER:-unknown}" "${HOST_MODEL:-unknown}" "${HOST_DEVICE:-unknown}"
  printf '  UI skin      : %s\n' "${HOST_SKIN:-unknown}"
  printf '  Root manager : %s\n' "${HOST_ROOT_MANAGER:-unknown}"
  printf '  BusyBox      : %s\n' "${HOST_BUSYBOX:-not found}"
  printf '  Wi-Fi iface  : %s\n' "${HOST_WIFI_IFACE:-not detected}"
  printf '  Storage      : %s\n' "${MEDIA_ROOT:-unknown}"
  printf '  Active OS    : %s\n' "$_active"
  printf '  Runtime      : %s\n' "$_rt"
  printf '  Display Path : %s\n' "$_disp"
  printf '  Nura 26.12   : %s\n' "$_nura_st"
  printf '  PrismOS 0.4.2: %s\n' "$_prism_st"
  printf '  Ubuntu Touch : %s\n' "$_ut_st"
  printf '  Debian 13    : %s\n' "$_deb_st"
  printf '  Logs (data)  : %s\n' "$DATA_LOG_DIR"
  printf '  Logs (shared): %s\n' "$MEDIA_LOG_DIR"
  printf '  Display Devs : %s\n' "$(list_display_nodes)"
  printf '  Touch Devs   : %s\n' "$(list_touch_nodes)"
  printf '  Vol-Down Devs: %s\n' "$(list_voldown_nodes | tr '\n' ' ')"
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
  printf 'Locations (switcher logs ONLY — Android system logs are never touched):\n'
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
      printf 'Shared storage log folder: %s\n\n' "$MEDIA_LOG_DIR"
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
  local _raw _target _d
  _raw="${1:-}"
  if [ "$_raw" = "all" ]; then
    _target="all"
  else
    note_postmarketos_alias "$_raw"
    _target="$(normalize_distro "$_raw")"
  fi
  case "$_target" in
    nura|prismos|ubuntu-touch|debian)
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
      for _d in $KNOWN_DISTROS; do
        if ! safe_rm_rootfs "${ROOTFS_DIR}/${_d}"; then
          err "Uninstall stopped because a guest filesystem is still mounted."
          return 1
        fi
      done
      if [ -x "$ZYGONE_BIN" ]; then "$ZYGONE_BIN" stop 2>/dev/null || true; fi
      rm -rf "$BASE_DIR" "$ZYGONE_DIR" /data/local/bin/oneui-switcher "${TERMUX_BIN}/oneui-switcher"
      ok "Uninstalled One UI Linux Switcher and all guest rootfses. Android system partitions were never modified."
      ;;
    *)
      err "Usage: oneui-switcher remove <nura|prismos|ubuntu-touch|debian|postmarketos|all>"
      return 1
      ;;
  esac
}

menu_badge() {
  if is_distro_installed "$1"; then
    printf '%sINSTALLED%s' "$C_GREEN" "$C_RESET"
  else
    printf '%sNOT INSTALLED%s' "$C_RED" "$C_RESET"
  fi
}

draw_cui() {
  local _arch _kern _rt _disp _model _log_cnt _log_sz _choice
  while true; do
    detect_host
    migrate_installed_guests
    _arch="$(uname -m 2>/dev/null || echo unknown)"
    _kern="$(uname -r 2>/dev/null || echo unknown)"
    _rt="$(detect_runtime)"
    _disp="$(detect_display_backend)"
    _model="$(prop ro.product.model)"
    [ -n "$_model" ] || _model="$(hostname 2>/dev/null || echo Device)"
    _log_cnt="$(get_logs_count)"
    _log_sz="$(format_bytes "$(get_logs_bytes)")"

    printf '%s' "$C_CLEAR"
    printf '%s+------------------------------------------------------------+%s\n' "$C_CYAN" "$C_RESET"
    printf '%s|%s  %sANDROID -> LINUX SWITCHER  v%s  experimental%s         %s|%s\n' "$C_CYAN" "$C_RESET" "$C_BOLD" "$VERSION" "$C_RESET" "$C_CYAN" "$C_RESET"
    printf '%s+------------------------------------------------------------+%s\n' "$C_CYAN" "$C_RESET"
    printf '  Device  : %s (%s, kernel %s)\n' "$_model" "$_arch" "$_kern"
    printf '  Runtime : %s   |   Display: %s\n' "$_rt" "$_disp"
    printf '  Nura    : %s   |   PrismOS: %s\n' "$(menu_badge nura)" "$(menu_badge prismos)"
    printf '  Ubuntu  : %s   |   Debian : %s\n' "$(menu_badge ubuntu-touch)" "$(menu_badge debian)"
    printf '  Logs    : %s file(s), %s (in %s)\n' "$_log_cnt" "$_log_sz" "$MEDIA_LOG_DIR"
    printf '  Root    : %s   |   Skin: %s\n' "${HOST_ROOT_MANAGER:-unknown}" "${HOST_SKIN:-unknown}"
    printf '%s+------------------------------------------------------------+%s\n' "$C_CYAN" "$C_RESET"
    printf '  %s1)%s Install Nura v26.12         (postmarketOS + Phosh, 816 MB)\n' "$C_BOLD" "$C_RESET"
    printf '  %s2)%s Install PrismOS 0.4.2       (Debian 13 + Phosh, 279 MB)\n' "$C_BOLD" "$C_RESET"
    printf '  %s3)%s Install Ubuntu Touch 24.04  (Lomiri, 605 MB)\n' "$C_BOLD" "$C_RESET"
    printf '  %s4)%s Install Debian 13           (Phosh via apt, 48 MB + packages)\n' "$C_BOLD" "$C_RESET"
    printf '  %s5)%s Switch to Nura v26.12       (Shuts down Android UI -> Phosh)\n' "$C_GREEN" "$C_RESET"
    printf '  %s6)%s Switch to PrismOS 0.4.2     (Shuts down Android UI -> Phosh)\n' "$C_GREEN" "$C_RESET"
    printf '  %s7)%s Switch to Ubuntu Touch      (Shuts down Android UI -> Lomiri)\n' "$C_GREEN" "$C_RESET"
    printf '  %s8)%s Switch to Debian 13         (Shuts down Android UI -> Phosh)\n' "$C_GREEN" "$C_RESET"
    printf '  %s9)%s Back to Android             (back)\n' "$C_YELLOW" "$C_RESET"
    printf '  %ss)%s System Status & Checks      (status)\n' "$C_BOLD" "$C_RESET"
    printf '  %sl)%s View Switcher Logs          (logs)\n' "$C_BOLD" "$C_RESET"
    printf '  %sc)%s Clear Switcher Logs         (clear-logs, frees storage)\n' "$C_BOLD" "$C_RESET"
    printf '  %sr)%s Remove Distro / Uninstall   (remove)\n' "$C_RED" "$C_RESET"
    printf '  %s0)%s Exit\n' "$C_DIM" "$C_RESET"
    printf '%s+------------------------------------------------------------+%s\n' "$C_CYAN" "$C_RESET"
    printf '  %sReturn keys:%s Vol-Down 5s | back-to-android | Back to Android\n\n' "$C_DIM" "$C_RESET"

    read_tty "Select an option: " || break
    _choice="$TTY_REPLY"
    printf '\n'
    case "$_choice" in
      1) install_distro nura; pause_tty ;;
      2) install_distro prismos; pause_tty ;;
      3) install_distro ubuntu-touch; pause_tty ;;
      4) install_distro debian; pause_tty ;;
      5) cmd_switch nura; pause_tty ;;
      6) cmd_switch prismos; pause_tty ;;
      7) cmd_switch ubuntu-touch; pause_tty ;;
      8) cmd_switch debian; pause_tty ;;
      9) cmd_back; pause_tty ;;
      s|S) cmd_status; pause_tty ;;
      l|L)
        cmd_logs list
        printf '\n'
        read_tty "View latest log in full? [y/N]: " || true
        case "$TTY_REPLY" in y|Y) cmd_logs latest ;; esac
        pause_tty
        ;;
      c|C) cmd_clear_logs; pause_tty ;;
      r|R)
        read_tty "Remove what? (nura / prismos / ubuntu-touch / debian / all / cancel): " || true
        case "$TTY_REPLY" in
          nura|prismos|ubuntu-touch|debian|postmarketos|all) cmd_remove "$TTY_REPLY" ;;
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
One UI Linux Switcher v${VERSION} experimental — Switch rooted Android between the stock UI, Nura 26.12, PrismOS 0.4.2, Ubuntu Touch 24.04, and Debian 13
Root is required. This tool never flashes the phone.
postmarketOS is the Nura guest: install/switch nura or postmarketos.

Usage:
  oneui-switcher                       Launch interactive full-screen CUI menu
  oneui-switcher install [nura|prismos|ubuntu-touch|debian|postmarketos|runtime|all]
  oneui-switcher switch <nura|prismos|ubuntu-touch|debian|postmarketos>
  oneui-switcher back                  Stop guest and restore the Android UI
  oneui-switcher status                Show device, runtime, display, and distro status
  oneui-switcher logs [list|latest|clear]
  oneui-switcher clear-logs [-y]       Delete switcher logs (asks confirmation first)
  oneui-switcher remove <nura|prismos|ubuntu-touch|debian|postmarketos|all>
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
detect_host
print_detect_summary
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
