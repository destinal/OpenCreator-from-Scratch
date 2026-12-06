#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Take the build machine's folder names out of a file that is to be shipped.

  scrub-build-paths.py IN.tar.gz OUT.tar.gz PREFIX [PREFIX ...]   every file in the archive
  scrub-build-paths.py IN OUT PREFIX [PREFIX ...]                 one file (a program)

A cross-built tree records where it was built: in configuration records (Python's
_sysconfigdata, numpy's __config__), in a library's "compiler:" line, in the file names of
assertion messages. Those are text, never used at run time, and they would put the
builder's home folder into every printer. Each PREFIX (a folder of the build machine) is
replaced, byte for byte, by "/ocfs-build" padded with "/" to the same length, so that
nothing moves inside a binary. Members keep their order, modes and dates; the output has
no gzip time stamp; every member is root's (not the builder's user). Exit 1 if a prefix
is still there afterwards.
"""
import gzip
import io
import sys
import tarfile


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    src, dst = sys.argv[1], sys.argv[2]
    subs = []
    for p in sorted(set(sys.argv[3:]), key=len, reverse=True):
        p = p.rstrip("/").encode()
        if len(p) < len(b"/ocfs-build"):
            sys.exit("scrub-build-paths: prefix too short to replace: %r" % p)
        subs.append((p, b"/ocfs-build" + b"/" * (len(p) - len(b"/ocfs-build"))))
    if not src.endswith(".tar.gz"):
        with open(src, "rb") as f:
            data = f.read()
        n = 0
        for old, new in subs:
            n += data.count(old)
            data = data.replace(old, new)
        with open(dst, "wb") as f:
            f.write(data)
        print("scrub-build-paths: %d places changed" % n)
        return
    changed = 0
    with tarfile.open(src, "r:gz") as tin, open(dst, "wb") as raw:
        with gzip.GzipFile(fileobj=raw, mode="wb", mtime=0, filename="") as gz:
            with tarfile.open(fileobj=gz, mode="w", format=tarfile.GNU_FORMAT) as tout:
                for m in tin:
                    # nor the builder's user name and ids: every member belongs to root
                    m.uid = m.gid = 0
                    m.uname = m.gname = "root"
                    for old, new in subs:
                        if old in m.name.encode() or old in (m.linkname or "").encode():
                            sys.exit("scrub-build-paths: a member's name holds a build folder: %s" % m.name)
                    if not m.isreg():
                        tout.addfile(m)
                        continue
                    data = tin.extractfile(m).read()
                    new_data = data
                    for old, new in subs:
                        new_data = new_data.replace(old, new)
                    if new_data != data:
                        changed += 1
                    for old, _ in subs:
                        if old in new_data:
                            sys.exit("scrub-build-paths: still there in %s" % m.name)
                    tout.addfile(m, io.BytesIO(new_data))
    print("scrub-build-paths: %d files changed" % changed)


if __name__ == "__main__":
    main()
