#!/usr/bin/env python3
import gzip
import json
import os
import stat
import zipfile

BASE = "/workspace/vesper-mobile-os"

# 1. Build a real OpenHarmony Stage-model .hap ZIP package
hap_path = f"{BASE}/apps/ohos/org.prismos.sysmonitor.hap"
module_json = {
    "app": {
        "bundleName": "org.prismos.sysmonitor",
        "vendor": "vesper-os-lab",
        "versionCode": 1000000,
        "versionName": "1.0.0",
        "minAPIVersion": 12,
        "targetAPIVersion": 12,
    },
    "module": {
        "name": "entry",
        "type": "entry",
        "mainElement": "EntryAbility",
        "deviceTypes": ["phone", "tablet", "2in1"],
        "deliveryWithInstall": True,
    },
}
with zipfile.ZipFile(hap_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
    zf.writestr("module.json", json.dumps(module_json, indent=2))
    zf.writestr("ets/entryability/EntryAbility.ets", "// OpenHarmony ArkTS EntryAbility (FOSS)\nexport default class EntryAbility {}\n")
print(f"Built OpenHarmony HAP: {hap_path}")

# 2. Pack real Linux initramfs.cpio.gz (SVR4 newc format)
def cpio_entry(name, data, mode, ino):
    name_bytes = name.encode("utf-8") + b"\x00"
    filesize = len(data)
    header = (
        f"070701"
        f"{ino:08x}{mode:08x}{0:08x}{0:08x}"
        f"{1:08x}{0:08x}{filesize:08x}"
        f"{0:08x}{0:08x}{0:08x}{0:08x}"
        f"{len(name_bytes):08x}{0:08x}"
    ).encode("ascii")
    out = header + name_bytes
    while len(out) % 4 != 0:
        out += b"\x00"
    out += data
    while len(out) % 4 != 0:
        out += b"\x00"
    return out

entries = []
ino = 1
def add_dir(path, mode=0o040755):
    global ino
    entries.append(cpio_entry(path, b"", mode, ino))
    ino += 1

def add_file(dst, src, mode=0o100644):
    global ino
    with open(src, "rb") as f:
        data = f.read()
    entries.append(cpio_entry(dst, data, mode, ino))
    ino += 1

for d in ["bin", "etc", "etc/adblock", "apps", "apps/ohos", "mnt", "mnt/games", "proc", "sys", "dev", "tmp", "run"]:
    add_dir(d)

add_file("init", f"{BASE}/dist/prism-init-amd64", 0o100755)
add_file("bin/prism-adblockd", f"{BASE}/dist/prism-adblockd-amd64", 0o100755)
add_file("etc/adblock/blocklist.txt", f"{BASE}/etc/adblock/blocklist.txt", 0o100644)
add_file("apps/ohos/org.prismos.sysmonitor.hap", hap_path, 0o100644)

entries.append(cpio_entry("TRAILER!!!", b"", 0, 0))
cpio_blob = b"".join(entries)
initrd_path = f"{BASE}/iso/boot/initramfs.cpio.gz"
with gzip.open(initrd_path, "wb", compresslevel=6) as gz:
    gz.write(cpio_blob)
print(f"Built initramfs: {initrd_path} ({os.path.getsize(initrd_path)} bytes)")
