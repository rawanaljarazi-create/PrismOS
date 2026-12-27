#!/usr/bin/env python3
"""
Fetch real upstream Android aarch64 qemu-system-aarch64 (from Termux) and
all of its non-system bionic DT_NEEDED shared libraries, then patchelf
versioned SONAMEs (*.so.N -> *_N.so) so Android's jniLibs/arm64-v8a/
packager bundles every library into nativeLibraryDir (executable without
root even on Android 10-15 targetSdk 35 W^X).
"""
import gzip
import os
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request

REPO_BASE = "https://packages.termux.dev/apt/termux-main"
PACKAGES_URL = f"{REPO_BASE}/dists/stable/main/binary-aarch64/Packages.gz"

OUT_JNILIBS = sys.argv[1] if len(sys.argv) > 1 else "android-app/app/src/main/jniLibs/arm64-v8a"
OUT_ASSETS  = sys.argv[2] if len(sys.argv) > 2 else "android-app/app/src/main/assets/qemu-data"

# Standard Android /system/lib64 bionic system libraries (present on all arm64 Android 8+ devices)
ANDROID_SYS_LIBS = {
    "libc.so", "libm.so", "libdl.so", "liblog.so", "libz.so",
    "libandroid.so", "libOpenSLES.so", "libEGL.so", "libGLESv2.so",
    "libGLESv3.so", "libvulkan.so", "libstdc++.so", "libjnigraphics.so",
    "libaaudio.so", "libmediandk.so", "libneuralnetworks.so",
    "libnativewindow.so", "libsync.so",
}

def parse_packages(raw: str):
    pkgs = {}
    cur = {}
    for line in raw.splitlines():
        if not line.strip():
            if "Package" in cur:
                pkgs[cur["Package"]] = cur
            cur = {}
            continue
        if ":" in line and not line.startswith(" "):
            k, v = line.split(":", 1)
            cur[k.strip()] = v.strip()
    if "Package" in cur:
        pkgs[cur["Package"]] = cur
    return pkgs

def parse_depends(dep_str: str):
    deps = []
    for part in dep_str.split(","):
        part = part.strip()
        if not part:
            continue
        # take first alternative, strip version constraints
        first = part.split("|")[0].strip()
        name = re.split(r"\s*[\(:]", first)[0].strip()
        if name:
            deps.append(name)
    return deps

def get_needed(elf_path: str):
    out = subprocess.check_output(["readelf", "-d", elf_path], text=True, errors="replace")
    needed = []
    for line in out.splitlines():
        m = re.search(r"\(NEEDED\).*?\[([^\]]+)\]", line)
        if m:
            needed.append(m.group(1))
    return needed

def sanitize_lib_name(name: str) -> str:
    """Convert e.g. libglib-2.0.so.0 or libfoo.so.1.2 -> libglib-2.0_0.so"""
    if name.endswith(".so"):
        return name
    m = re.match(r"^(.*)\.so\.(.+)$", name)
    if m:
        base, ver = m.group(1), m.group(2).replace(".", "_")
        if not base.startswith("lib"):
            base = "lib" + base
        return f"{base}_{ver}.so"
    if not name.startswith("lib"):
        name = "lib" + name
    return name + ".so"

def main():
    print(f"[qemu-fetch] Downloading Termux aarch64 Packages.gz...", flush=True)
    with urllib.request.urlopen(PACKAGES_URL) as r:
        raw = gzip.decompress(r.read()).decode("utf-8", errors="replace")
    pkgs = parse_packages(raw)
    print(f"[qemu-fetch] Indexed {len(pkgs)} Termux aarch64 packages.", flush=True)

    # Collect transitive package dependencies of qemu-system-aarch64-headless
    root_pkg = "qemu-system-aarch64-headless"
    if root_pkg not in pkgs:
        raise RuntimeError(f"{root_pkg} not found in Termux Packages")
    print(f"[qemu-fetch] Target: {root_pkg} {pkgs[root_pkg]['Version']}", flush=True)

    needed_pkgs = set()
    queue = [root_pkg, "libc++"]
    # Skip non-runtime / desktop / unused audio-server packages if not actually DT_NEEDED,
    # we'll download transitive deps first then prune strictly to reachable DT_NEEDED!
    while queue:
        p = queue.pop(0)
        if p in needed_pkgs or p not in pkgs:
            continue
        needed_pkgs.add(p)
        for d in parse_depends(pkgs[p].get("Depends", "")):
            if d not in needed_pkgs and d in pkgs:
                queue.append(d)

    print(f"[qemu-fetch] Transitive apt packages: {len(needed_pkgs)}", flush=True)

    with tempfile.TemporaryDirectory(prefix="termux-qemu-") as tmp:
        root_dir = os.path.join(tmp, "root")
        os.makedirs(root_dir, exist_ok=True)

        for i, p in enumerate(sorted(needed_pkgs), 1):
            fn = pkgs[p]["Filename"]
            deb_path = os.path.join(tmp, os.path.basename(fn))
            url = f"{REPO_BASE}/{fn}"
            urllib.request.urlretrieve(url, deb_path)
            subprocess.check_call(["dpkg-deb", "-x", deb_path, root_dir])
            os.unlink(deb_path)

        termux_usr = os.path.join(root_dir, "data/data/com.termux/files/usr")
        qemu_bin = os.path.join(termux_usr, "bin/qemu-system-aarch64")
        lib_dir = os.path.join(termux_usr, "lib")
        if not os.path.isfile(qemu_bin):
            raise RuntimeError("qemu-system-aarch64 binary not found after extraction!")

        # Build map of available .so files in termux_usr/lib (and pulseaudio/etc subdirs)
        avail_libs = {}
        for dirpath, _, filenames in os.walk(lib_dir):
            for fn in filenames:
                if ".so" in fn:
                    full = os.path.join(dirpath, fn)
                    if fn not in avail_libs:
                        avail_libs[fn] = full

        # Strictly trace DT_NEEDED starting from qemu-system-aarch64
        resolved = {}  # orig_soname -> real_file_path
        missing = set()
        elf_queue = [qemu_bin]
        visited_elfs = set()

        while elf_queue:
            cur_elf = elf_queue.pop(0)
            real_elf = os.path.realpath(cur_elf)
            if real_elf in visited_elfs:
                continue
            visited_elfs.add(real_elf)
            for dep in get_needed(real_elf):
                if dep in ANDROID_SYS_LIBS:
                    continue
                if dep in resolved:
                    continue
                if dep in avail_libs:
                    target = os.path.realpath(avail_libs[dep])
                    resolved[dep] = target
                    elf_queue.append(target)
                else:
                    missing.add(dep)

        if missing:
            raise RuntimeError(f"Unresolved DT_NEEDED libraries: {sorted(missing)}")

        print(f"[qemu-fetch] Strictly required shared libraries: {len(resolved)}", flush=True)

        os.makedirs(OUT_JNILIBS, exist_ok=True)
        # Clean previous qemu libs (preserve libprism_*.so)
        for fn in os.listdir(OUT_JNILIBS):
            if not fn.startswith("libprism_"):
                os.unlink(os.path.join(OUT_JNILIBS, fn))

        # Map original soname -> sanitized Android jniLibs filename
        rename_map = {orig: sanitize_lib_name(orig) for orig in resolved}

        # Copy qemu binary as libqemu_system_aarch64.so
        dst_qemu = os.path.join(OUT_JNILIBS, "libqemu_system_aarch64.so")
        shutil.copy2(qemu_bin, dst_qemu)
        os.chmod(dst_qemu, 0o755)

        # Copy each required library under its sanitized name
        copied_files = [dst_qemu]
        for orig, src_path in sorted(resolved.items()):
            dst_name = rename_map[orig]
            dst_path = os.path.join(OUT_JNILIBS, dst_name)
            shutil.copy2(src_path, dst_path)
            os.chmod(dst_path, 0o755)
            copied_files.append(dst_path)

        # Patch ELF SONAME, DT_NEEDED, and remove Termux DT_RUNPATH
        for fpath in copied_files:
            bn = os.path.basename(fpath)
            args = ["patchelf", "--remove-rpath"]
            if bn != "libqemu_system_aarch64.so":
                args += ["--set-soname", bn]
            for dep in get_needed(fpath):
                if dep in rename_map and rename_map[dep] != dep:
                    args += ["--replace-needed", dep, rename_map[dep]]
            args.append(fpath)
            subprocess.check_call(args)

        # Copy minimal QEMU data files (keymaps) to assets/qemu-data
        qemu_share = os.path.join(termux_usr, "share/qemu")
        if os.path.isdir(OUT_ASSETS):
            shutil.rmtree(OUT_ASSETS)
        os.makedirs(OUT_ASSETS, exist_ok=True)
        for sub in ("keymaps",):
            src_sub = os.path.join(qemu_share, sub)
            if os.path.isdir(src_sub):
                shutil.copytree(src_sub, os.path.join(OUT_ASSETS, sub))
        # Also copy efi-virtio.rom if present (tiny, avoids warnings)
        for rom in ("efi-virtio.rom",):
            src_rom = os.path.join(qemu_share, rom)
            if os.path.isfile(src_rom):
                shutil.copy2(src_rom, os.path.join(OUT_ASSETS, rom))

        # Final ELF verification across EVERY bundled binary/library
        bundled_set = set(os.listdir(OUT_JNILIBS))
        total_bytes = 0
        for fpath in copied_files:
            total_bytes += os.path.getsize(fpath)
            for dep in get_needed(fpath):
                if dep not in ANDROID_SYS_LIBS and dep not in bundled_set:
                    raise RuntimeError(f"POST-PATCH VERIFY FAILED: {fpath} needs {dep}")

        interp = subprocess.check_output(["readelf", "-l", dst_qemu], text=True)
        m_interp = re.search(r"interpreter:\s*([^\]]+)", interp)
        print(f"[qemu-fetch] VERIFIED OK!")
        print(f"  binary     : {dst_qemu} ({os.path.getsize(dst_qemu)/1024/1024:.2f} MB)")
        print(f"  interpreter: {m_interp.group(1) if m_interp else 'unknown'}")
        print(f"  libs count : {len(resolved)}")
        print(f"  total size : {total_bytes/1024/1024:.2f} MB (uncompressed)")

if __name__ == "__main__":
    main()
