#!/usr/bin/env python3
"""Wraps a bare HFS+ volume image in an Apple Partition Map so OpenBIOS can
boot it as a CD. Some DVD dumps contain only the volume, with no map.

usage: add-apm.py <bare-hfs-image> <output-image> [volume-name]
"""
import shutil
import struct
import sys

BLOCK = 512
MAP_BLOCKS = 63          # blocks 1..63 hold the map; the volume starts at 64
HFS_START = 1 + MAP_BLOCKS


def entry(map_count, start, count, name, ptype, status):
    return struct.pack(
        ">2sHIII32s32sIII",
        b"PM", 0, map_count, start, count,
        name.encode()[:31], ptype.encode()[:31],
        0, count, status,
    ).ljust(BLOCK, b"\0")


def main():
    src, dst = sys.argv[1], sys.argv[2]
    name = sys.argv[3] if len(sys.argv) > 3 else "Mac OS X Install DVD"

    with open(src, "rb") as f:
        f.seek(1024)
        if f.read(2) not in (b"H+", b"HX"):
            sys.exit(f"{src}: no HFS+ volume header at offset 1024")
        f.seek(0, 2)
        size = f.tell()
    if size % BLOCK:
        sys.exit(f"{src}: size is not a multiple of {BLOCK}")
    hfs_blocks = size // BLOCK
    total = HFS_START + hfs_blocks

    ddm = struct.pack(">2sHIHHIH", b"ER", BLOCK, total, 1, 1, 0, 0).ljust(BLOCK, b"\0")
    header = (
        ddm
        + entry(2, 1, MAP_BLOCKS, "Apple", "Apple_partition_map", 0x3)
        + entry(2, HFS_START, hfs_blocks, name, "Apple_HFS", 0x40000033)
    ).ljust(HFS_START * BLOCK, b"\0")

    with open(src, "rb") as fin, open(dst, "wb") as fout:
        fout.write(header)
        shutil.copyfileobj(fin, fout, 16 << 20)
    print(f"{dst}: APM + {hfs_blocks} HFS+ blocks at block {HFS_START}")


if __name__ == "__main__":
    main()
