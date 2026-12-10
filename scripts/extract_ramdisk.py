#!/usr/bin/env python3
import gzip
import os
import shutil
import stat

WORK = "/home/sou/git/nw-a30Android4.4/android60/work"
RAMDISK_IMG = os.path.join(WORK, "extracted/armeabi-v7a/ramdisk.img")
OUT_DIR = os.path.join(WORK, "ramdisk")

if os.path.exists(OUT_DIR):
    shutil.rmtree(OUT_DIR)
os.makedirs(OUT_DIR, exist_ok=True)

data = gzip.open(RAMDISK_IMG, "rb").read()
pos = 0
n = len(data)
count = 0

while pos + 110 <= n:
    magic = data[pos:pos + 6]
    if magic not in (b"070701", b"070702"):
        raise ValueError(f"Unsupported cpio magic {magic!r} at {pos}")
    hdr = data[pos:pos + 110]
    mode = int(hdr[14:22], 16)
    filesize = int(hdr[54:62], 16)
    namesize = int(hdr[94:102], 16)
    pos += 110
    name = data[pos:pos + namesize - 1].decode("utf-8", errors="replace")
    pos = (pos + namesize + 3) & ~3
    filedata = data[pos:pos + filesize]
    pos = (pos + filesize + 3) & ~3
    if name == "TRAILER!!!":
        break
    name = name.lstrip("/")
    if not name or name == ".":
        continue
    dst = os.path.join(OUT_DIR, name)
    parent = os.path.dirname(dst)
    if parent:
        os.makedirs(parent, exist_ok=True)
    ftype = stat.S_IFMT(mode)
    perm = stat.S_IMODE(mode)
    if ftype == stat.S_IFDIR:
        os.makedirs(dst, exist_ok=True)
        os.chmod(dst, perm)
    elif ftype == stat.S_IFLNK:
        if os.path.lexists(dst):
            os.unlink(dst)
        os.symlink(filedata.decode("utf-8"), dst)
    elif ftype == stat.S_IFREG:
        with open(dst, "wb") as f:
            f.write(filedata)
        os.chmod(dst, perm)
    count += 1

print(f"Extracted {count} entries into {OUT_DIR}")
for entry in sorted(os.listdir(OUT_DIR)):
    p = os.path.join(OUT_DIR, entry)
    st = os.lstat(p)
    kind = "L" if stat.S_ISLNK(st.st_mode) else ("D" if stat.S_ISDIR(st.st_mode) else "F")
    print(f"  {kind} {oct(stat.S_IMODE(st.st_mode))} {entry}")
