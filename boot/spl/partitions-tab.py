#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Write Ingenic U-Boot's partitions.tab from ingenic/creator5-layout.json.

The SPL (GPT_TAB_BUILT_IN) finds `ota`, `kernel` and `kernel2` in the table built into it,
not in the eMMC's GPT, so both come from the one layout file. Places must be whole MiB.

    partitions-tab.py LAYOUT.json > partitions.tab
"""
import json
import sys

MIB = 2048  # sectors


def mib(sectors, what):
    if sectors % MIB:
        sys.exit("partitions-tab: %s is not a whole number of MiB" % what)
    return sectors // MIB


def main():
    lay = json.load(open(sys.argv[1]))
    out = ["property:",
           "    disk_size = %dm" % mib(lay["disk_sectors"], "the disk"),
           "    gpt_header_lba = 512",
           "    custom_signature = 0",
           "",
           "partition:",
           "\t#name     =  start,   size, fstype",
           "\txboot     =     0m,     %dm," % mib(lay["boot_area"]["bytes"] // 512, "the boot area")]
    for p in lay["partitions"]:
        fs = "EMPTY" if p["name"] in ("kernel", "kernel2", "ota") else "LINUX_FS"
        out.append("\t%-9s = %5dm, %5dm, %s" % (p["name"], mib(p["start"], p["name"]),
                                               mib(p["sectors"], p["name"]), fs))
    print("\n".join(out))


if __name__ == "__main__":
    main()
