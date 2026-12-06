#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Take the compiler's identification (the ELF section .comment) out of shipped programs,
and check that no build stamp is left.

  strip-comment.py OBJCOPY PATH [PATH ...]   strip, in place
  strip-comment.py --check PATH [PATH ...]   exit 1 if a build stamp is found

A PATH is an ELF file, a folder (every ELF file in it; archives are left alone), a .tar.gz
(every ELF member and ar archive; order, modes and dates kept, no gzip time stamp) or a wheel (.whl:
every ELF member, and the wheel's RECORD written again with the new checksums).

Why: a compiler names itself in .comment of every object it makes ("GCC: (...) 14.3.0").
A compiler built inside a git working tree puts that tree's commit and "-dirty" into the
name; nothing reads the section at run time. --check looks through folders, zip files and
.tar.gz files (also inside one another) for such a stamp: "-g<commit>-dirty" or
"Buildroot -g<commit>".
"""
import base64
import gzip
import hashlib
import io
import os
import re
import subprocess
import sys
import tarfile
import tempfile
import zipfile

STAMP = re.compile(rb"Buildroot -g[0-9a-f]{7,}|-g[0-9a-f]{7,}-dirty")


def is_elf(data):
    """an ELF file or an ar archive of them (objcopy treats every member)"""
    return data[:4] == b"\x7fELF" or data[:8] == b"!<arch>\n"


def strip_bytes(objcopy, data):
    with tempfile.TemporaryDirectory() as t:
        p = os.path.join(t, "f")
        with open(p, "wb") as f:
            f.write(data)
        subprocess.run([objcopy, "--remove-section=.comment", p], check=True)
        with open(p, "rb") as f:
            return f.read()


def strip_file(objcopy, path):
    with open(path, "rb") as f:
        head = f.read(8)
    if not is_elf(head):
        return 0
    mode = os.stat(path).st_mode
    subprocess.run([objcopy, "--remove-section=.comment", path], check=True)
    os.chmod(path, mode)
    return 1


def strip_targz(objcopy, path):
    n = 0
    out = io.BytesIO()
    with tarfile.open(path, "r:gz") as src, tarfile.open(fileobj=out, mode="w", format=src.format) as dst:
        for m in src.getmembers():
            if m.isfile():
                data = src.extractfile(m).read()
                if is_elf(data):
                    data = strip_bytes(objcopy, data)
                    n += 1
                m.size = len(data)
                dst.addfile(m, io.BytesIO(data))
            else:
                dst.addfile(m)
    with open(path, "wb") as f, gzip.GzipFile(fileobj=f, mode="wb", mtime=0, filename="") as g:
        g.write(out.getvalue())
    return n


def record_hash(data):
    return "sha256=" + base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode()


def strip_wheel(objcopy, path):
    n = 0
    with zipfile.ZipFile(path) as z:
        infos = z.infolist()
        files = {i.filename: z.read(i) for i in infos}
    for name, data in files.items():
        if is_elf(data):
            files[name] = strip_bytes(objcopy, data)
            n += 1
    if n:
        rec = [k for k in files if k.endswith(".dist-info/RECORD")]
        if len(rec) != 1:
            sys.exit("strip-comment: %s has no single RECORD" % path)
        lines = []
        for line in files[rec[0]].decode().splitlines():
            name = line.rsplit(",", 2)[0]
            if name in files and name != rec[0]:
                lines.append("%s,%s,%d" % (name, record_hash(files[name]), len(files[name])))
            else:
                lines.append(line)
        files[rec[0]] = ("\n".join(lines) + "\n").encode()
        with zipfile.ZipFile(path + ".tmp", "w") as z:
            for i in infos:
                z.writestr(i, files[i.filename])
        os.replace(path + ".tmp", path)
    return n


def strip_path(objcopy, path):
    if os.path.isdir(path):
        n = 0
        for d, _, fs in os.walk(path):
            for f in fs:
                p = os.path.join(d, f)
                if os.path.isfile(p) and not os.path.islink(p):
                    n += strip_file(objcopy, p)
        return n
    if path.endswith(".tar.gz"):
        return strip_targz(objcopy, path)
    if path.endswith(".whl"):
        return strip_wheel(objcopy, path)
    return strip_file(objcopy, path)


def check_bytes(name, data, found):
    if data[:2] == b"\x1f\x8b" and (name.endswith(".tar.gz") or name.endswith(".tgz")):
        try:
            with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as t:
                for m in t.getmembers():
                    if m.isfile():
                        check_bytes(name + "!" + m.name, t.extractfile(m).read(), found)
            return
        except tarfile.TarError:
            pass
    if data[:4] == b"PK\x03\x04":
        try:
            with zipfile.ZipFile(io.BytesIO(data)) as z:
                for i in z.infolist():
                    check_bytes(name + "!" + i.filename, z.read(i), found)
            return
        except zipfile.BadZipFile:
            pass
    m = STAMP.search(data)
    if m:
        found.append("%s: %s" % (name, m.group(0).decode(errors="replace")))


def main():
    a = sys.argv[1:]
    if len(a) < 2:
        sys.exit(__doc__)
    if a[0] == "--check":
        found = []
        for path in a[1:]:
            walk = [path] if not os.path.isdir(path) else [
                os.path.join(d, f) for d, _, fs in os.walk(path) for f in fs]
            for p in walk:
                if os.path.isfile(p) and not os.path.islink(p):
                    with open(p, "rb") as f:
                        check_bytes(p, f.read(), found)
        for f in found:
            print("build stamp: " + f)
        sys.exit(1 if found else 0)
    objcopy = a[0]
    n = sum(strip_path(objcopy, p) for p in a[1:])
    print("strip-comment: %d ELF files" % n)


if __name__ == "__main__":
    main()
