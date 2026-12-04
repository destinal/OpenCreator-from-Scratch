#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""A stand-in for U-Boot's `mkimage` for the one use the kernel build has for it: a legacy
uImage of a kernel. build.sh puts it on PATH as `mkimage` only when the host has no
u-boot-tools, so the build needs nothing beyond Python 3.

    mkimage.py -A mips -O linux -T kernel -C none|gzip -a LOAD -e ENTRY -n NAME -d DATA OUT

The header is U-Boot's legacy image header (include/image.h): 64 bytes, big-endian, magic
0x27051956, header and data CRC-32, the time from SOURCE_DATE_EPOCH (else now).
"""
import os, struct, sys, time, zlib

ARCH = {"mips": 5, "arm": 2, "arm64": 22}
OS = {"linux": 5}
TYPE = {"kernel": 2, "ramdisk": 3, "script": 6}
COMP = {"none": 0, "gzip": 1}


def main(argv):
    opts, i = {}, 0
    while i < len(argv):
        a = argv[i]
        if a in ("-A", "-O", "-T", "-C", "-a", "-e", "-n", "-d") and i + 1 < len(argv):
            opts[a] = argv[i + 1]
            i += 2
        elif not a.startswith("-") and "out" not in opts:
            opts["out"] = a
            i += 1
        else:
            sys.exit("mkimage.py: unsupported argument %r" % a)
    for k in ("-A", "-O", "-T", "-C", "-a", "-e", "-d", "out"):
        if k not in opts:
            sys.exit("mkimage.py: missing %s" % k)
    data = open(opts["-d"], "rb").read()
    name = opts.get("-n", "").encode()[:32].ljust(32, b"\0")
    stamp = int(os.environ.get("SOURCE_DATE_EPOCH", time.time()))
    fields = [0x27051956, 0, stamp, len(data), int(opts["-a"], 16), int(opts["-e"], 16),
              zlib.crc32(data), OS[opts["-O"]], ARCH[opts["-A"]], TYPE[opts["-T"]], COMP[opts["-C"]]]
    hdr = struct.pack(">7I4B32s", *fields, name)
    fields[1] = zlib.crc32(hdr)
    hdr = struct.pack(">7I4B32s", *fields, name)
    with open(opts["out"], "wb") as f:
        f.write(hdr + data)
    print("Image Name:   %s\nData Size:    %d Bytes\nLoad Address: %08x\nEntry Point:  %08x"
          % (name.rstrip(b"\0").decode(), len(data), fields[4], fields[5]))


if __name__ == "__main__":
    main(sys.argv[1:])
