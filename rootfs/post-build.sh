#!/bin/sh
# SPDX-License-Identifier: MIT
# Buildroot post-build script for OCFS's root file system. $1 is the target folder.
# build.sh exports OCFS_OUT (its out/ folder) and OCFS_VERSION.
set -eu
T=${1:?usage: post-build.sh TARGET_DIR}
[ -d "$T/etc" ] || { echo "ocfs post-build: $T is not a target folder" >&2; exit 1; }
die() { echo "ocfs post-build: $*" >&2; exit 1; }

# mount points: usershare, userdata, Entware (bound from /usr/data/bin/opt)
mkdir -p "$T/usr/prog" "$T/usr/data" "$T/opt"

# the root is read-only: dhcpcd's lease folder goes to /tmp with the rest of /var's
# changing state (Buildroot's skeleton links /var/log, /var/tmp, ... the same way)
# (the dhcpcd package makes /var/db a folder: replaced)
rm -rf "$T/var/db"
ln -s ../tmp "$T/var/db"

# the random seed is kept on userdata (etc/default/seedrng), so Buildroot's S01seedrng runs
# after S21userdata
if [ -f "$T/etc/init.d/S01seedrng" ]; then
    mv "$T/etc/init.d/S01seedrng" "$T/etc/init.d/S22seedrng"
fi

# no modules in the root file system (they are on usershare, loaded by path): an empty
# modules.dep, so that mdev's coldplug modprobe finds nothing instead of complaining
mkdir -p "$T/lib/modules/5.10.186+"
: > "$T/lib/modules/5.10.186+/modules.dep"

# programs OCFS no longer ships, left in the target folder by an earlier build (Buildroot
# keeps it between builds): the model question (each package now names its model)
rm -f "$T/usr/bin/ocfs-ask-model"

# what this system is
ver=${OCFS_VERSION:-0.0.0-dev}
cat > "$T/usr/lib/os-release" <<EOF
NAME="OpenCreator from Scratch"
ID=ocfs
VERSION="$ver"
VERSION_ID=$ver
PRETTY_NAME="OpenCreator from Scratch $ver"
HOME_URL="https://github.com/destinal/OpenCreator-from-Scratch"
EOF
ln -snf ../usr/lib/os-release "$T/etc/os-release"
echo "$ver" > "$T/etc/ocfs-version"

# the kernel modules OpenCreator loads from /usr/prog/modules (built by build.sh modules),
# seeded for first boot to put on usershare
if [ -n "${OCFS_OUT:-}" ] && ls "$OCFS_OUT"/modules/*.ko >/dev/null 2>&1; then
    mkdir -p "$T/usr/share/ocfs/seed/usershare/modules"
    cp "$OCFS_OUT"/modules/*.ko "$T/usr/share/ocfs/seed/usershare/modules/"
fi

# first boot (firstboot/): the program S10firstboot runs, its install steps, and what it
# puts on usershare besides the clean-room parts (nginx's configuration)
SRC=${BR2_EXTERNAL_OCFS_PATH:?}/..
FB=$T/usr/share/ocfs/firstboot
rm -rf "$FB"; mkdir -p "$FB"
cp "$SRC/firstboot/firstboot.sh" "$FB/firstboot.sh"
rm -rf "$FB/steps" "$FB/pictures"
[ ! -d "$SRC/firstboot/steps" ] || cp -R "$SRC/firstboot/steps" "$FB/steps"
[ ! -d "$SRC/firstboot/pictures" ] || { mkdir -p "$FB/pictures" && cp "$SRC/firstboot/pictures/"*.jpeg "$FB/pictures/"; }
mkdir -p "$T/usr/share/ocfs/seed/usershare"
cp -R "$SRC/firstboot/usershare/." "$T/usr/share/ocfs/seed/usershare/"
# what first boot puts on userdata where a printer has none (the web interface's nginx
# site), beside what a clean-room part may install there
if [ -d "$SRC/firstboot/userdata" ]; then
    mkdir -p "$T/usr/share/ocfs/seed/userdata"
    cp -R "$SRC/firstboot/userdata/." "$T/usr/share/ocfs/seed/userdata/"
fi

# what build.sh prepared from pinned sources (OpenCreator's installer steps; the stack:
# python-hf, Kalico's and OpenCreator's repositories, GrumpyScreen, ustreamer): into the
# seed as it is, afresh (Buildroot keeps the target folder between builds)
rm -rf "$T/usr/share/ocfs/seed/installer" "$T/usr/share/ocfs/seed/stack" "$T/usr/share/ocfs/seed/mcu"
if [ -n "${OCFS_OUT:-}" ] && [ -d "$OCFS_OUT/seed" ]; then
    cp -R "$OCFS_OUT/seed/." "$T/usr/share/ocfs/seed/"
fi

# an init script this tree no longer has (Buildroot keeps the target folder between builds)
rm -f "$T/etc/init.d/S22firstboot"

# nginx is started by OpenCreator from /usr/prog/nginx, never by init
rm -f "$T/etc/init.d/S50nginx"

# the on-target tests (docs/test-plan.md): the top-level tests/ and each clean-room part's
# tests/, run on the printer with ocfs-run-tests
TESTS=$T/usr/share/ocfs/tests
rm -rf "$TESTS"
if [ -d "$SRC/tests" ]; then
    mkdir -p "$TESTS"; cp -R "$SRC/tests/." "$TESTS/"
fi
for d in "$SRC"/cleanroom/*/tests; do
    [ -d "$d" ] || continue
    p=$(basename "$(dirname "$d")")
    mkdir -p "$TESTS/$p"; cp -R "$d/." "$TESTS/$p/"
done

# nginx records its configure arguments (`nginx -V`), which name the cross compiler by its
# path in the build tree: that text is replaced, byte for byte (rootfs/scrub-build-paths.py)
if [ -f "$T/usr/sbin/nginx" ]; then
    python3 "$SRC/rootfs/scrub-build-paths.py" "$T/usr/sbin/nginx" "$T/usr/sbin/nginx.ocfs-new" \
        "$(cd "$SRC" && pwd)" ${HOME:+"$HOME"} >/dev/null || die "cannot clean nginx of build paths"
    chmod 755 "$T/usr/sbin/nginx.ocfs-new"; mv "$T/usr/sbin/nginx.ocfs-new" "$T/usr/sbin/nginx"
fi

# a toolchain built by Buildroot leaves the C++ library's helper for the debugger in the
# image (it names the build folder, and no debugger is on the printer)
rm -f "$T"/usr/lib/libstdc++.so.*-gdb.py "$T"/lib/libstdc++.so.*-gdb.py

# the compiler's name in every program (.comment) is taken out: a compiler built inside a
# git working tree names that tree's commit there. Then no such build stamp may be left,
# also not inside the seed's archives (rootfs/strip-comment.py)
oc=$(ls "${HOST_DIR:?}"/bin/mips*-linux-gnu-objcopy 2>/dev/null | head -n 1)
[ -n "$oc" ] || die "no objcopy for the target in $HOST_DIR/bin"
python3 "$SRC/rootfs/strip-comment.py" "$oc" "$T" >/dev/null || die "cannot take .comment out of the programs"
python3 "$SRC/rootfs/strip-comment.py" --check "$T" || die "a build stamp is left in the image"

# licence texts (build.sh collects them into out/legal-info before the image is made);
# before the check below, which reads them too
if [ -d "$OCFS_OUT/legal-info" ]; then
    rm -rf "$T/usr/share/licenses"; mkdir -p "$T/usr/share/licenses"
    cp -R "$OCFS_OUT/legal-info/." "$T/usr/share/licenses/"
fi

# check: nothing in the image names the build machine's folders (a path of the build tree
# or of the builder's home folder in a script, a configuration record or a program)
for d in "$(cd "$SRC" && pwd)" "${HOME:-}"; do
    [ -n "$d" ] && [ "$d" != / ] || continue
    bad=$(grep -rl -F -- "$d/" "$T" 2>/dev/null | head -n 5 || true)
    [ -z "$bad" ] || die "files in the image name the build machine's folder $d: $bad"
done

# checks: no FlashForge module folder, no devmem
[ ! -e "$T/module_driver" ] || die "/module_driver must not exist"
for c in "${BUILD_DIR:?}"/busybox-*/.config; do
    ! grep -q '^CONFIG_DEVMEM=y' "$c" || die "BusyBox has devmem ($c)"
done
[ ! -e "$T/sbin/devmem" ] && [ ! -e "$T/bin/devmem" ] && [ ! -e "$T/usr/bin/devmem" ] &&
    [ ! -e "$T/usr/sbin/devmem" ] || die "a devmem program is installed"
# Nothing of FlashForge's may be in the image. The modding group's installer repository
# holds some (its camera firmware and updater, FlashForge's boot pictures, the step that
# works on FlashForge's update files); build.sh leaves them out of the seed. This stops the
# build if one of them, by name, is anywhere in the root file system all the same.
bad=$(find "$T" \( -iname 'stock-logo*' -o -iname 'V4L2_FWUpdate*' -o -iname 'x1226*.bin' \
    -o -iname '*flash-mcu-firmware*' -o -iname '*flash-camera-firmware*' -o -iname 'camera-firmware' \
    -o -iname 'start.img' -o -iname 'end.img' -o -iname 'runFirmwareExe.sh' -o -iname 'stock-2.0' \
    -o -iname 'VDS_V*.hex' \) 2>/dev/null | head -n 5)
[ -z "$bad" ] || die "FlashForge material in the image: $bad"

# The package carries neither OpenCreator's file tree nor its Kalico (docs/plan.md Q55):
# the printer fetches them. No git repository may be in the seed, and none of their files.
bad=$(find "$T/usr/share/ocfs" \( -name '*.git' -o -name 'printer*.cfg' -o -name klippy -o -name 'creator5_*.py' \) 2>/dev/null | head -n 5)
[ -z "$bad" ] || die "OpenCreator's or Kalico's files in the image (they are fetched, not shipped): $bad"
[ -s "$T/usr/share/ocfs/seed/stack/pins" ] || [ ! -d "$T/usr/share/ocfs/seed/stack" ] ||
    die "the seed names no commits for first boot to fetch (seed/stack/pins)"

exit 0
