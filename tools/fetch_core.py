#!/usr/bin/env python3
"""Fetch genesis_plus_gx_libretro from the libretro buildbot into cores/."""
import argparse, hashlib, io, os, struct, sys, urllib.request, zipfile

BASE = "https://buildbot.libretro.com/nightly/{os}/x86_64/latest/genesis_plus_gx_libretro.{ext}.zip"
TARGETS = {"linux": ("linux", "so"), "windows": ("windows", "dll")}


def detect():
    return "windows" if sys.platform.startswith(("win", "cygwin", "msys")) else "linux"


def check_binary(data, plat):
    if plat == "linux":
        if data[:4] != b"\x7fELF" or data[4] != 2:
            return "not a 64-bit ELF"
        if struct.unpack_from("<H", data, 18)[0] != 62:
            return "ELF machine is not x86-64"
    else:
        if data[:2] != b"MZ":
            return "missing MZ header"
        off = struct.unpack_from("<I", data, 0x3C)[0]
        if data[off:off + 4] != b"PE\0\0" or struct.unpack_from("<H", data, off + 4)[0] != 0x8664:
            return "PE machine is not x86-64"
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--platform", choices=TARGETS, default=detect())
    ap.add_argument("--dest", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "cores"))
    ap.add_argument("--verify", action="store_true", help="verify existing file only")
    ap.add_argument("--force", action="store_true")
    a = ap.parse_args()
    osn, ext = TARGETS[a.platform]
    name = f"genesis_plus_gx_libretro.{ext}"
    dest = os.path.abspath(a.dest)
    path = os.path.join(dest, name)
    sumf = os.path.join(dest, f".sha256.{a.platform}")

    if a.verify or (os.path.exists(path) and not a.force):
        if not os.path.exists(path):
            sys.exit(f"missing {path}")
        data = open(path, "rb").read()
        err = check_binary(data, a.platform)
        if err:
            sys.exit(f"{name}: {err}")
        if os.path.exists(sumf) and open(sumf).read().split()[0] != hashlib.sha256(data).hexdigest():
            sys.exit(f"{name}: sha256 differs from recorded value")
        print(f"ok: {path}")
        return

    url = BASE.format(os=osn, ext=ext)
    print(f"downloading {url}")
    with urllib.request.urlopen(url, timeout=60) as r:
        blob = r.read()
    with zipfile.ZipFile(io.BytesIO(blob)) as z:
        data = z.read(name)
    err = check_binary(data, a.platform)
    if err:
        sys.exit(f"{name}: {err}")
    os.makedirs(dest, exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "wb") as f:
        f.write(data)
    os.replace(tmp, path)
    with open(sumf, "w") as f:
        f.write(hashlib.sha256(data).hexdigest() + "  " + name + "\n")
    print(f"wrote {path} ({len(data)} bytes)")


if __name__ == "__main__":
    main()
