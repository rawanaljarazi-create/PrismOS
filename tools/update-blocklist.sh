#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="etc/adblock/blocklist.txt"
URL="https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"
TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

echo "[blocklist] Fetching StevenBlack unified hosts..."
curl -fsSL --retry 3 "$URL" -o "$TMP"

{
  echo "# PrismOS v0.2.0 curated ad & tracker blocklist"
  echo "# Source: StevenBlack/hosts (unified adware + malware)"
  echo "# Generated: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  awk '
    /^[[:space:]]*(0.0.0.0|127.0.0.1)[[:space:]]+/ {
      sub(/#.*/, "")
      d = tolower($2)
      if (d != "" && d != "localhost" && d != "localhost.localdomain" && d != "local" && d != "0.0.0.0" && d != "broadcasthost" && d != "ip6-localhost" && d != "ip6-loopback" && d != "ip6-localnet" && d != "ip6-mcastprefix" && d != "ip6-allnodes" && d != "ip6-allrouters" && d != "ip6-allhosts" && index(d, ".") > 0) {
        print d
      }
    }
  ' "$TMP" | LC_ALL=C sort -u
} > "$OUT"

COUNT=$(grep -vc '^#' "$OUT")
echo "[blocklist] Wrote $COUNT unique domains to $OUT ($(du -h "$OUT" | cut -f1))"

mkdir -p android-app/app/src/main/assets
cp "$OUT" android-app/app/src/main/assets/blocklist.txt
