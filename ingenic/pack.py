#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Write, read and apply Ingenic USB-cloner packages (.ingenic) for OCFS.

A .ingenic is a zip of the cloner's own tree (configs/, firmwares/, ddrs/,
security/, securitytool/) and an images/ folder. configs/platforms.cfg names the
burn configuration in its [current] section (board=, platform="N,soc"); that
file, configs/<soc>/<board>, holds the DDR, debug, info, mmc (erase) and policy
sections, one policy per image with its label, byte offset and file. See
docs/ingenic-format.md.

Commands:
  pack   write an OCFS package for the Creator 5 or the Creator 5 Pro (--model) from
         images (or placeholders)
  show   print the burn configuration a package names
  apply  write what a package's enabled policies say into an eMMC image file,
         as the cloner would write the eMMC (for testing in scribbler): a new
         image, or with --onto an existing one whose user data is kept

Standard library only; works on Linux, macOS and Windows. Packages and images
are data: nothing in them is run. A package from elsewhere is read with bounds
on every size it states.
"""
import argparse
import configparser
import io
import json
import os
import struct
import sys
import time
import uuid
import zipfile
import zlib

SECTOR = 512
# every GUID OCFS writes is derived from this namespace and a name, so a build
# is reproducible and carries no device's own identity
OCFS_NS = uuid.UUID("6f636673-0000-4000-8000-637265617435")
PLATFORM_INDEX = {"x2600": 13}           # Ingenic's configs/platforms.cfg Xseries13
MAX_MEMBER = 1 << 31                     # a member bigger than 2 GiB is not believed
MAX_DISK = 1 << 40


def die(msg):
    sys.stderr.write("pack.py: %s\n" % msg)
    sys.exit(1)


# ---------------------------------------------------------------------------
# the layout


def load_layout(path):
    with open(path, encoding="utf-8") as f:
        lay = json.load(f)
    disk = lay["disk_sectors"]
    parts = []
    for p in lay["partitions"]:
        n = p["sectors"]
        if n == "rest":
            n = disk - 34 - p["start"]       # up to the backup GPT's entries
        parts.append({"name": p["name"], "start": p["start"], "sectors": n})
    for a, b in zip(parts, parts[1:]):
        if a["start"] + a["sectors"] > b["start"]:
            die("layout: %s overlaps %s" % (a["name"], b["name"]))
    if parts[-1]["start"] + parts[-1]["sectors"] > disk - 34:
        die("layout: the partitions do not fit the disk")
    lay["parts"] = parts
    return lay


def part(lay, name):
    for p in lay["parts"]:
        if p["name"] == name:
            return p
    die("layout has no partition %s" % name)


def offset_of(lay, where):
    """A policy's place: "boot" (0), a partition's name, NAME-1 (the byte before it), "end"."""
    if where == "boot" or where == 0:
        return 0
    if where == "end":
        return lay["disk_sectors"] * SECTOR - 1
    if isinstance(where, str) and where.endswith("-1"):
        return part(lay, where[:-2])["start"] * SECTOR - 1
    return part(lay, where)["start"] * SECTOR


# ---------------------------------------------------------------------------
# GPT (UEFI 2.x, section 5)


def guid_bytes(u):
    return u.bytes_le


def gpt_entries(lay):
    n = lay["gpt_entries"]
    ptype = uuid.UUID(lay["partition_type"])
    out = bytearray(128 * n)
    for i, p in enumerate(lay["parts"]):
        e = struct.pack("<16s16sQQQ72s",
                        guid_bytes(ptype),
                        guid_bytes(uuid.uuid5(OCFS_NS, "partition:" + p["name"])),
                        p["start"], p["start"] + p["sectors"] - 1, 0,
                        p["name"].encode("utf-16-le"))
        out[128 * i:128 * (i + 1)] = e
    return bytes(out)


def gpt_header(lay, entries, backup):
    disk = lay["disk_sectors"]
    n = lay["gpt_entries"]
    ent_sectors = (128 * n + SECTOR - 1) // SECTOR
    my_lba, alt_lba = (disk - 1, 1) if backup else (1, disk - 1)
    entries_lba = disk - 1 - ent_sectors if backup else 2
    # first usable LBA as the printer's table has it: 34, as for 128 entries
    first, last = 34, disk - 34
    hdr = struct.pack("<8sIIIIQQQQ16sQIII", b"EFI PART", 0x00010000, 92, 0, 0,
                      my_lba, alt_lba, first, last,
                      guid_bytes(uuid.uuid5(OCFS_NS, "disk")),
                      entries_lba, n, 128, zlib.crc32(entries) & 0xffffffff)
    crc = zlib.crc32(hdr) & 0xffffffff
    hdr = hdr[:16] + struct.pack("<I", crc) + hdr[20:]
    return hdr.ljust(SECTOR, b"\0")


def protective_mbr(lay):
    disk = lay["disk_sectors"]
    mbr = bytearray(SECTOR)
    size = min(disk - 1, 0xffffffff)
    # one partition, type 0xEE, from LBA 1 over the disk (CHS fields as UEFI asks)
    mbr[446:462] = struct.pack("<B3sB3sII", 0, b"\x00\x02\x00", 0xEE, b"\xff\xff\xff", 1, size)
    mbr[510:512] = b"\x55\xaa"
    return bytes(mbr)


def boot_area(lay, spl):
    """MBR + primary GPT (34 sectors = 0x4400 bytes, where the SPL starts), then the SPL."""
    entries = gpt_entries(lay)
    head = protective_mbr(lay) + gpt_header(lay, entries, False) + entries
    spl_at = lay["boot_area"]["spl_offset"]
    head = head.ljust(spl_at, b"\0")
    if spl is None:
        return head
    out = head + spl
    if len(out) > lay["boot_area"]["bytes"]:
        die("the SPL does not fit the boot area")
    return out


def backup_gpt(lay):
    entries = gpt_entries(lay)
    return entries + gpt_header(lay, entries, True)


# ---------------------------------------------------------------------------
# placeholders (phase 1: no build yet)


def placeholder_uimage(text):
    """A legacy U-Boot image header (MIPS, Linux kernel, uncompressed) over a text payload."""
    data = text.encode()
    name = b"OCFS placeholder"
    hdr = struct.pack(">IIIIIIIBBBB32s", 0x27051956, 0, 0, len(data), 0x80F00000, 0x80F00000,
                      zlib.crc32(data) & 0xffffffff, 5, 5, 2, 0, name)
    hcrc = zlib.crc32(hdr) & 0xffffffff
    hdr = hdr[:4] + struct.pack(">I", hcrc) + hdr[8:]
    return hdr + data


MODELS = ("Creator5", "Creator5Pro")
MODEL_KEY = b"ocfs-model="


def ota_flag(slot, model=None):
    """The ota partition's start: the first sector "ota:kernel" or "ota:kernel2" (the SPL
    reads it, and nothing after it); with a model, a second sector "ocfs-model=<model>" and
    a newline, which OCFS's first boot reads (firstboot/steps/model.sh): the printer the
    package is for."""
    data = ("ota:%s" % slot).encode().ljust(SECTOR, b"\0")
    if model:
        data += (MODEL_KEY + model.encode() + b"\n").ljust(SECTOR, b"\0")
    return data


def model_of_ota(data):
    """The model a package's ota.bin names, or None."""
    rec = data[SECTOR:2 * SECTOR].split(b"\0", 1)[0].split(b"\n", 1)[0]
    if rec.startswith(MODEL_KEY):
        m = rec[len(MODEL_KEY):].decode("ascii", "replace")
        if m in MODELS:
            return m
    return None


# ---------------------------------------------------------------------------
# the cloner's configuration files (INI, written as the cloner writes them)


def ini(sections):
    out = io.StringIO()
    for name, items in sections:
        out.write("[%s]\n" % name)
        for k, v in items:
            out.write("%s=%s\n" % (k, v))
        out.write("\n")
    return out.getvalue()


def q(s):
    return '"%s"' % s


def burn_config(lay, package_name, members, erase, keep_boot=False):
    info = lay["info"]
    ddr = lay["ddr"]
    secs = [
        ("ddr", [(k, q(v) if k == "current_type" else v) for k, v in sorted(ddr.items()) if not k.startswith("_")]),
        ("debug", [("boot_stage_send_length", 1), ("cpu_info_length", 5), ("log", 1), ("read_back_chk", 1),
                   ("stage2_init_timeout", 50), ("str_to_hex", 0), ("transfer_data_chk", 1),
                   ("transfer_size", 1048576), ("uart_burn_baudrate", 921600), ("uart_transfer_size", 32768)]),
        ("efuse", [("efuse_en_active", 0), ("efuse_gpio", ""), ("security_burnkey", 0), ("security_enable", 0),
                   ("security_version", 1)]),
        ("gpio", [("config", q(lay["gpio"]))]),
        ("info", [("baud_rate", info["baud_rate"]), ("complete", 0), ("count", 0),
                  ("cpu_and_ddr_freq_limit_index", 0), ("cpufreq", info["cpufreq"]), ("ddrfreq", info["ddrfreq"]),
                  ("extal", info["extal"]), ("force_reset", 1), ("power_off", 0), ("sync_time", 0),
                  ("uart_gpio", info["uart_gpio"])]),
    ]
    ranges = []
    for a, b in lay["erase"][erase]:
        lo = offset_of(lay, a)
        if keep_boot:                      # the boot area (MBR, GPT, SPL) is not erased
            lo = max(lo, lay["boot_area"]["bytes"])
        ranges.append("0x%x,0x%x" % (lo, offset_of(lay, b)))
    secs.append(("mmc", [("create_gpp_area", 0), ("erase_list", q(";".join(ranges) + ";")), ("force_erase", 2),
                         ("gpp_form", ""), ("open_card", 0), ("uda_enh_area", 0), ("uda_form", "")]))
    pols = lay["policies"]
    secs.append(("policy", [("policy_count", len(pols))]))
    for i, p in enumerate(pols):
        have = p["file"] in members
        secs.append(("policy%d" % i, [
            ("attribute", q("%s|%s" % (package_name, p["file"])) if have else ""),
            ("enabled", 1 if have else 0),
            ("label", p["label"]),
            ("offset", "0x%x" % offset_of(lay, p["offset"])),
            ("ops", q("6,2,0")),
            ("type", 0),
        ]))
    return ini(secs)


def platforms_cfg(soc, board):
    idx = PLATFORM_INDEX[soc]
    return ini([
        ("current", [("board", board), ("burnway", 0), ("lock", 0), ("platform", q("%d,%s" % (idx, soc)))]),
    ])


# ---------------------------------------------------------------------------
# pack


CLONER_FOLDERS = ("configs", "firmwares", "ddrs", "security", "securitytool")


def cmd_pack(a):
    lay = load_layout(a.layout)
    soc = lay["soc"]
    images = {}
    for spec in a.image or []:
        k, _, v = spec.partition("=")
        with open(v, "rb") as f:
            images[k] = f.read()
    spl = None
    if a.spl:
        with open(a.spl, "rb") as f:
            spl = f.read()
    if a.placeholder:
        images.setdefault("xImage", placeholder_uimage("OCFS placeholder kernel: not a kernel yet\n"))
        if "rootfs.squashfs" not in images:
            die("--placeholder still needs --image rootfs.squashfs=FILE (a squashfs; see ingenic/make-placeholder.sh)")
    if "ota.bin" in images and a.model:
        die("--model and --image ota.bin= exclude each other")
    images.setdefault("ota.bin", ota_flag(a.slot, a.model))
    if a.keep_boot:
        if spl:
            die("--keep-boot and --spl exclude each other")
    else:
        images["u-boot-with-spl-mbr-gpt.bin"] = boot_area(lay, spl)
    for p in lay["policies"]:
        if a.keep_boot and p["offset"] == "boot":
            continue
        if p["required"] and p["file"] not in images:
            die("no image for policy %s (--image %s=FILE)" % (p["label"], p["file"]))
        if p["file"] in images and p["offset"] != "boot":
            size = part(lay, p["offset"])["sectors"] * SECTOR
            if len(images[p["file"]]) > size:
                die("%s (%d bytes) does not fit partition %s (%d)" % (p["file"], len(images[p["file"]]), p["offset"], size))
    board = "ocfs_creator5_%s_linux.cfg" % lay["medium"]
    name = os.path.basename(a.out)
    cfg = burn_config(lay, name, images, a.erase, a.keep_boot)
    tmp = a.out + ".part"
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
        if a.cloner:
            for folder in CLONER_FOLDERS:
                top = os.path.join(a.cloner, folder)
                for root, dirs, files in os.walk(top):
                    dirs.sort()
                    for fn in sorted(files):
                        full = os.path.join(root, fn)
                        arc = os.path.relpath(full, a.cloner).replace(os.sep, "/")
                        if arc in ("configs/platforms.cfg",):
                            continue
                        # only the X2600's own SoC folders, and the shared files
                        parts = arc.split("/")
                        if len(parts) > 2 and parts[0] in ("configs", "firmwares", "security", "securitytool") and parts[1] != soc:
                            continue
                        with open(full, "rb") as f:
                            zadd(z, arc, f.read(), os.stat(full).st_mode & 0o777)
        zadd(z, "configs/platforms.cfg", platforms_cfg(soc, board))
        zadd(z, "configs/%s/%s" % (soc, board), cfg)
        for fn in sorted(images):
            zadd(z, "images/" + fn, images[fn])
    os.replace(tmp, a.out)
    print("wrote %s: %s" % (a.out, ", ".join("%s (%d)" % (k, len(v)) for k, v in sorted(images.items()))))


def zip_time():
    """The date every entry of a package carries: the same inputs give the same bytes.
    SOURCE_DATE_EPOCH (reproducible-builds.org) sets it; else a fixed date."""
    epoch = os.environ.get("SOURCE_DATE_EPOCH")
    if epoch:
        t = time.gmtime(max(int(epoch), 315532800))     # zip dates start in 1980
        return (t.tm_year, t.tm_mon, t.tm_mday, t.tm_hour, t.tm_min, t.tm_sec)
    return (2026, 1, 1, 0, 0, 0)


def zadd(z, arc, data, mode=0o644):
    """One entry with a fixed date and mode (ZipFile.write and writestr take the clock's
    or the file's, which made every package differ)."""
    info = zipfile.ZipInfo(arc, date_time=zip_time())
    info.compress_type = zipfile.ZIP_DEFLATED
    info.external_attr = (0o100000 | mode) << 16
    info.create_system = 3
    z.writestr(info, data.encode() if isinstance(data, str) else data)


# ---------------------------------------------------------------------------
# reading a package (OCFS's or another's, e.g. Creality's X2000E packages)


def read_ini(text):
    c = configparser.ConfigParser(interpolation=None, strict=False)
    c.optionxform = str
    c.read_string(text)
    return c


def unq(s):
    s = s.strip()
    return s[1:-1] if len(s) >= 2 and s[0] == s[-1] == '"' else s


def member_size(z, name):
    return z.getinfo(name).file_size


class Package:
    def __init__(self, path):
        self.z = zipfile.ZipFile(path)
        names = set(self.z.namelist())
        if "configs/platforms.cfg" not in names:
            die("%s: no configs/platforms.cfg: not a cloner package" % path)
        plat = read_ini(self.z.read("configs/platforms.cfg").decode("utf-8", "replace"))
        self.board = unq(plat.get("current", "board"))
        self.soc = unq(plat.get("current", "platform")).split(",")[-1]
        cfgname = "configs/%s/%s" % (self.soc, self.board)
        if cfgname not in names:
            die("%s: platforms.cfg names %s, which is not in the package" % (path, cfgname))
        self.cfg_name = cfgname
        self.cfg = read_ini(self.z.read(cfgname).decode("utf-8", "replace"))
        self.names = names
        self.policies = []
        n = int(self.cfg.get("policy", "policy_count", fallback="0"))
        for i in range(min(n, 64)):
            s = "policy%d" % i
            if not self.cfg.has_section(s):
                continue
            g = lambda k, d="": unq(self.cfg.get(s, k, fallback=d))
            attr = g("attribute")
            # "PACKAGE|file" (Ingenic's generator), or a path on the packer's machine (older packages)
            base = attr.split("|")[-1].replace("\\", "/").split("/")[-1] if attr else ""
            member = "images/" + base if base and ("images/" + base) in names else None
            self.policies.append({"label": g("label"), "enabled": g("enabled", "0") == "1",
                                  "offset": int(g("offset", "0"), 0), "member": member,
                                  "type": g("type", "0"), "ops": g("ops")})
        self.erase = unq(self.cfg.get("mmc", "erase_list", fallback=""))
        self.force_erase = self.cfg.get("mmc", "force_erase", fallback="0")


def cmd_show(a):
    p = Package(a.package)
    print("board %s (%s), burn configuration %s" % (p.board, p.soc, p.cfg_name))
    for sec in ("info", "ddr", "gpio"):
        if p.cfg.has_section(sec):
            print("[%s] %s" % (sec, ", ".join("%s=%s" % kv for kv in p.cfg.items(sec))))
    print("erase: force_erase=%s erase_list=%s" % (p.force_erase, p.erase or "-"))
    ota = next((pol for pol in p.policies if pol["label"] == "ota" and pol["enabled"] and pol["member"]), None)
    model = None
    if ota and member_size(p.z, ota["member"]) <= 1 << 20:
        model = model_of_ota(p.z.read(ota["member"]))
    print("model: %s" % (model or "none named (first boot keeps the model the printer has)"))
    for i, pol in enumerate(p.policies):
        size = member_size(p.z, pol["member"]) if pol["member"] else 0
        print("policy%-2d %-8s %-10s at 0x%09x  %s" % (i, "on" if pol["enabled"] else "off", pol["label"],
                                                   pol["offset"], "%s (%d bytes)" % (pol["member"], size) if pol["member"] else "-"))


def cmd_apply(a):
    p = Package(a.package)
    if a.sectors:
        disk = a.sectors * SECTOR
    else:
        disk = 0
        for pol in p.policies:
            if pol["enabled"] and pol["member"]:
                disk = max(disk, pol["offset"] + member_size(p.z, pol["member"]))
        # the GPT in the boot area says how big the disk is
        boot = next((pol for pol in p.policies if pol["enabled"] and pol["offset"] == 0 and pol["member"]), None)
        if boot:
            head = p.z.read(boot["member"])[:2 * SECTOR]
            if head[SECTOR:SECTOR + 8] == b"EFI PART":
                alt = struct.unpack_from("<Q", head, SECTOR + 32)[0]
                disk = max(disk, (alt + 1) * SECTOR)
    if not 0 < disk <= MAX_DISK:
        die("cannot tell the eMMC's size; give --sectors")
    if a.onto:
        # an eMMC that has data: only the package's erase ranges are cleared, as the cloner
        # does with force_erase=2, and the rest (usershare, userdata) stays
        if not os.path.isfile(a.out):
            die("--onto: %s does not exist" % a.out)
        have = os.path.getsize(a.out)
        if a.sectors and have != disk:
            die("--onto: %s has %d sectors, not %d" % (a.out, have // SECTOR, a.sectors))
        disk = have
        ranges = []
        for r in p.erase.split(";"):
            if not r.strip():
                continue
            try:
                lo, hi = (int(x, 0) for x in r.split(","))
            except ValueError:
                die("erase_list entry not understood: %r" % r)
            if not 0 <= lo <= hi < disk:
                die("erase range 0x%x-0x%x is outside the eMMC" % (lo, hi))
            ranges.append((lo, hi))
        mode = "r+b"
    else:
        ranges = None
        mode = "wb"
    with open(a.out, mode) as out:
        if ranges is None:
            out.truncate(disk)                 # erased: zeros, sparse where the system allows
        else:
            zeros = bytes(1 << 20)
            for lo, hi in ranges:
                out.seek(lo)
                left = hi + 1 - lo
                while left > 0:
                    n = min(left, len(zeros))
                    out.write(zeros[:n])
                    left -= n
                print("erased     0x%09x - 0x%09x" % (lo, hi))
        for pol in p.policies:
            if not (pol["enabled"] and pol["member"]):
                continue
            size = member_size(p.z, pol["member"])
            if size > MAX_MEMBER or pol["offset"] + size > disk:
                die("policy %s: %s does not fit the eMMC" % (pol["label"], pol["member"]))
            out.seek(pol["offset"])
            with p.z.open(pol["member"]) as src:
                while True:
                    b = src.read(1 << 20)
                    if not b:
                        break
                    out.write(b)
            print("%-10s 0x%09x  %s (%d bytes)" % (pol["label"], pol["offset"], pol["member"], size))
        if a.layout:
            # the backup GPT at the disk's end, which the cloner's policies do not write
            lay = load_layout(a.layout)
            if lay["disk_sectors"] * SECTOR != disk:
                die("--layout is for a disk of %d sectors, this one has %d" % (lay["disk_sectors"], disk // SECTOR))
            b = backup_gpt(lay)
            out.seek(disk - len(b))
            out.write(b)
            print("backup GPT at the end (from %s)" % a.layout)
    print("wrote %s (%d sectors)" % (a.out, disk // SECTOR))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    pk = sub.add_parser("pack", help="write an OCFS .ingenic")
    pk.add_argument("--layout", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "creator5-layout.json"))
    pk.add_argument("--out", required=True)
    pk.add_argument("--image", action="append", metavar="FILE_IN_PACKAGE=PATH",
                    help="xImage=, rootfs.squashfs=, usershare.ext4=, userdata.ext4=, ota.bin=")
    pk.add_argument("--spl", help="the SPL (u-boot-with-spl.bin) placed at 0x4400 after the GPT")
    pk.add_argument("--placeholder", action="store_true", help="a placeholder kernel (phase 1)")
    pk.add_argument("--slot", default="kernel", choices=("kernel", "kernel2"), help="the slot ota.bin boots")
    pk.add_argument("--model", choices=MODELS,
                    help="the printer the package is for, written into ota.bin after the boot flag; first boot sets the printer up as this model")
    pk.add_argument("--erase", default="keep-data", choices=("keep-data", "all"))
    pk.add_argument("--keep-boot", action="store_true",
                    help="leave the eMMC's boot area alone: no MBR, GPT or SPL written or erased "
                         "(a printer keeps the SPL it has; its partition layout must be the layout file's)")
    pk.add_argument("--cloner", help="an Ingenic cloner folder: its X2600 configs, firmwares and DDR files go in too")
    sh = sub.add_parser("show", help="print a package's burn configuration")
    sh.add_argument("package")
    apl = sub.add_parser("apply", help="write a package's enabled policies into an eMMC image file")
    apl.add_argument("package")
    apl.add_argument("--out", required=True)
    apl.add_argument("--sectors", type=int, help="the eMMC's size (default: from the package's GPT)")
    apl.add_argument("--layout", help="also write the backup GPT for this layout")
    apl.add_argument("--onto", action="store_true",
                     help="--out is an existing eMMC image: clear only the package's erase ranges and "
                          "write its policies, keeping the rest (a printer that keeps its user data)")
    a = ap.parse_args()
    {"pack": cmd_pack, "show": cmd_show, "apply": cmd_apply}[a.cmd](a)


if __name__ == "__main__":
    main()
