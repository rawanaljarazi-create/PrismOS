# PrismOS iOS (`ios-app/`)

This directory is jointly coordinated with **iOS & App Studio**, which owns the StikJIT-compatible JIT iOS app implementation under `ios-app/Sources/`.

## Included in PrismOS v0.2.0 (OS & Systems Lab)

### 1. System-Wide iOS AdBlock Profile (`PrismOS-AdBlock.mobileconfig`)
- Real Apple Configuration Profile (`com.apple.dnsSettings.managed`) using encrypted DNS-over-HTTPS (`https://dns.adguard-dns.com/dns-query`).
- Works on any unjailbroken iPhone or iPad (no root, no paid Apple Developer account required).
- **Install:** Download `PrismOS-AdBlock.mobileconfig` on iPhone → open **Settings → General → VPN & Device Management** → tap **PrismOS AdBlock DNS (v0.2.0)** → **Install**.

### 2. PrismOS Node LAN API (for the iOS App)
When running PrismOS Linux on a PC/VM on the same LAN, `prism-adblockd` exposes a live JSON stats endpoint (configurable via `-stats 0.0.0.0:8053`):

- `GET http://<prism-node-ip>:8053/healthz` → `200 OK` (`ok`)
- `GET http://<prism-node-ip>:8053/stats` → JSON:
  ```json
  {
    "status": "ok",
    "version": "0.2.0",
    "rules": 91974,
    "total_queries": 142,
    "blocked_queries": 38,
    "allowed_queries": 104,
    "upstream_errors": 0,
    "upstreams": ["1.1.1.1:53", "9.9.9.9:53"],
    "uptime_sec": 3600
  }
  ```
