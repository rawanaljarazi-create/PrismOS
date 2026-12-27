#!/usr/bin/env python3
import plistlib
from pathlib import Path

root = Path(__file__).resolve().parent.parent
proj = (root / "project.yml").read_text()
assert "INFOPLIST_FILE: Resources/Info.plist" in proj, "Missing INFOPLIST_FILE"
assert "GENERATE_INFOPLIST_FILE: false" in proj, "GENERATE_INFOPLIST_FILE must be false"
assert "\n    info:\n" not in proj, "XcodeGen info: block would overwrite Resources/Info.plist"
assert "\n    entitlements:\n" not in proj, "XcodeGen entitlements: block would overwrite entitlements"

info = plistlib.loads((root / "Resources/Info.plist").read_bytes())
assert "UILaunchScreen" in info, "Missing UILaunchScreen"
for s in ("stikjit", "stikdebug", "sidestore", "altstore", "livecontainer"):
    assert s in info.get("LSApplicationQueriesSchemes", []), f"Missing scheme {s}"

ent = plistlib.loads((root / "Resources/PrismOS.entitlements").read_bytes())
assert ent.get("get-task-allow") is True, "Missing get-task-allow in free-7day entitlements"
assert len(ent) == 1, f"Free-7day entitlements should only contain get-task-allow, got {list(ent)}"

priv = plistlib.loads((root / "Resources/PrivacyInfo.xcprivacy").read_bytes())
assert priv.get("NSPrivacyTracking") is False

print("[PASS] PrismOS ios-app config, Info.plist, StikJIT entitlements, and PrivacyInfo verified (0 errors).")
