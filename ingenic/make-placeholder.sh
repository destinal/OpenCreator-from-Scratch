#!/bin/sh
# SPDX-License-Identifier: MIT
# Phase 1: an OCFS .ingenic with placeholder payloads, to prove the container
# (Ingenic's cloner, nocry, scribbler) before anything is built.
#
#   ingenic/make-placeholder.sh OUT_DIR [OPENCREATOR_FS_CHECKOUT]
#
# Writes OUT_DIR/ocfs-placeholder.ingenic (kernel: a uImage header over a text;
# rootfs: a squashfs with a README) and, for testing in scribbler,
# OUT_DIR/ocfs-placeholder-emmc.img: the package applied to an eMMC image as the
# cloner would write it, plus small usershare/userdata file systems (an
# app_startup.sh with MACHINE=, and OpenCreator's Klipper configuration from an
# opencreator-fs checkout) so scribbler's `create` finds what it looks for.
# The placeholder kernel does not boot; this tests packaging only.
#
# Needs python3, mksquashfs and mke2fs (e2fsprogs). The .ingenic itself is
# written by pack.py, which runs anywhere Python does.
set -eu
OUT=${1:?usage: make-placeholder.sh OUT_DIR [OPENCREATOR_FS_CHECKOUT]}
OCFS_FS=${2:-}
HERE=$(cd "$(dirname "$0")" && pwd)
MACHINE=${MACHINE:-Creator5Pro}
mkdir -p "$OUT"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# rootfs: a squashfs that only says what it is
mkdir -p "$T/root/etc"
printf 'OCFS placeholder root file system (phase 1): no system yet.\n' > "$T/root/README"
printf 'NAME="OpenCreator from Scratch"\nVERSION_ID=0.0-placeholder\n' > "$T/root/etc/os-release"
mksquashfs "$T/root" "$OUT/rootfs.squashfs" -noappend -all-root -quiet -comp xz >/dev/null

python3 "$HERE/pack.py" pack --placeholder --out "$OUT/ocfs-placeholder.ingenic" \
    --image "rootfs.squashfs=$OUT/rootfs.squashfs"

# test-only file systems for the two data partitions (first boot makes them on a printer)
mkdir -p "$T/p6" "$T/p7"
printf '#!/bin/sh\n# OCFS placeholder start-up (phase 1)\nMACHINE=%s\n' "$MACHINE" > "$T/p6/app_startup.sh"
chmod 755 "$T/p6/app_startup.sh"
if [ -n "$OCFS_FS" ]; then
    mkdir -p "$T/p7/opencreator/klipper"
    cp -R "$OCFS_FS/fs/usr/data/config" "$T/p7/opencreator/klipper/config"
fi
mke2fs -q -F -t ext4 -b 4096 -d "$T/p6" "$T/usershare.ext4" 8M
mke2fs -q -F -t ext4 -b 4096 -d "$T/p7" "$T/userdata.ext4" 16M
python3 "$HERE/pack.py" pack --placeholder --out "$T/with-data.ingenic" \
    --image "rootfs.squashfs=$OUT/rootfs.squashfs" \
    --image "usershare.ext4=$T/usershare.ext4" --image "userdata.ext4=$T/userdata.ext4" >/dev/null
python3 "$HERE/pack.py" apply "$T/with-data.ingenic" --out "$OUT/ocfs-placeholder-emmc.img" \
    --layout "$HERE/creator5-layout.json"
