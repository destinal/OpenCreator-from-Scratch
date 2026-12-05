#!/bin/sh
# SPDX-License-Identifier: MIT
# mount_mmc_ext4.sh NAME DIR
#
# Mounts the eMMC partition whose GPT name is NAME (usershare, userdata) on DIR as ext4,
# with -o sync, after a file system check. OCFS's init scripts (S09, S21) call it, and so
# does OpenCreator's early hook (driver.sh mounts /usr/data with it before S21).
#
# A partition with no ext2/3/4 file system on it (a new or erased eMMC) is formatted first:
# that is how first boot gets an empty usershare and userdata. One that has a file system
# but cannot be mounted even after the check is left alone and reported: it is never
# formatted over.
# Exit: 0 mounted (or it already was), 1 usage, 2 no such partition, 3 not mountable.

name=$1
dir=${2%/}
[ -n "$name" ] && [ -n "$dir" ] || { echo "usage: $0 NAME DIR" >&2; exit 1; }
say() { echo "mount_mmc_ext4: $*"; }

grep -q " $dir ext4 " /proc/mounts && exit 0

# the partition by its GPT name (the kernel's PARTNAME); the eMMC may still be appearing
dev=
n=0
while :; do
    for u in /sys/class/block/mmcblk0p*/uevent; do
        [ -f "$u" ] || continue
        if grep -qx "PARTNAME=$name" "$u"; then
            dev=/dev/$(sed -n 's/^DEVNAME=//p' "$u")
            break
        fi
    done
    [ -n "$dev" ] && [ -b "$dev" ] && break
    [ $n -ge 50 ] && { say "no partition named $name on mmcblk0"; exit 2; }
    sleep 0.1
    n=$((n + 1))
done

grep -q "^$dev " /proc/mounts && { say "$dev ($name) is mounted elsewhere"; exit 3; }
[ -d "$dir" ] || mkdir -p "$dir" || exit 3

# an ext2/3/4 super block has the magic 0xEF53 at byte 1080
magic=$(dd if="$dev" bs=1 skip=1080 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')
if [ "$magic" != 53ef ]; then
    say "$dev ($name) has no file system: formatting it (first boot)"
    # orphan_file and metadata_csum_seed are left out: kernel 5.10 does not know orphan_file
    mkfs.ext4 -q -F -L "$name" -O ^orphan_file,^metadata_csum_seed "$dev" ||
        { say "formatting $dev failed"; exit 3; }
    sync
    touch "/run/ocfs-formatted-$name" 2>/dev/null
else
    # 0 clean, 1 errors corrected, 2 corrected (reboot advised), >=4 left uncorrected
    fsck.ext4 -y "$dev" >/dev/null 2>&1
    rc=$?
    [ $rc -ge 4 ] && say "$dev ($name): the check left errors (code $rc), mounting anyway"
fi

mount -t ext4 -o sync "$dev" "$dir" && exit 0
say "$dev ($name) does not mount on $dir: left as it is"
exit 3
