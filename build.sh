#!/bin/sh
# SPDX-License-Identifier: MIT
# OCFS build: everything from pinned sources (sources.lock) into out/.
#
#   ./build.sh [STAGE ...]        stages in order; none = all
#   ./build.sh --list             the stages and whether they work yet
#
# Stages:
#   fetch      download every pinned source into dl/ and check its checksum
#   toolchain  unpack Ingenic's mips-xburst2 r6.0.0 toolchain (GCC 12.1, glibc 2.33)
#   boot       SPL from Ingenic's U-Boot 2013.07 (SDK v5.0), x2600e_base_ota_xImage_msc0
#              with the Creator 5's partition table -> out/u-boot-with-spl-mbr-gpt.bin
#   kernel     Linux 5.10.186 from Ingenic's SDK v5.0, c5-kernel-test's configuration
#              fragments, boot/kernel/ (GPL-2.0: our fragment, patches, the board's device
#              tree), ieee754=relaxed built in -> out/xImage, kernel.config, System.map
#   modules    8821cu.ko (morrownr, power_on=<pin>), gt9xx_touch.ko (SDK), soc_mcu.ko once
#              the clean room has written CR6 -> out/modules/
#   rootfs     Buildroot 2026.02.3 (LTS) with Ingenic's r6.0.0 toolchain as external
#              toolchain, rootfs/ as BR2_EXTERNAL (OpenCreator's mount points and start-up
#              order, our init scripts, the clean-room parts) -> out/rootfs.squashfs
#   python     python-hf for the c5 target with build-python-13 -> out/python-hf-c5.tar.gz
#   kalico     Kalico host tree (klippy) and the four chips' firmware (eBoard, heaterBoard,
#              levelBoard, mainBoardGD) at the pinned commit
#   stack      Moonraker, Fluidd, Mainsail, nginx, ustreamer, mjpg-streamer, GrumpyScreen
#   firstboot  the first-boot seed from pinned sources (OpenCreator's installer steps; later
#              the stack and python-hf) -> out/seed/, which the rootfs stage puts at
#              /usr/share/ocfs/seed/ beside firstboot/ and the clean-room parts
#   package    out/OCFS-creator5-<version>.ingenic (ingenic/pack.py)
#
# Load: builds run under `nice -n 19` with at most -j4 (JOBS=); one stage at a time.
# Host: Linux x86_64 (WSL2 works); the toolchain is Ingenic's Linux build. Downloaded
# sources are data until their stage unpacks them; nothing from a printer is used.
set -eu

TOP=$(cd "$(dirname "$0")" && pwd)
DL=${DL:-$TOP/dl}
WORK=${WORK:-$TOP/work}
OUT=${OUT:-$TOP/out}
JOBS=${JOBS:-4}
VERSION=${OCFS_VERSION:-0.0.0-dev}
NICE="nice -n 19"
STAGES="fetch toolchain boot kernel modules rootfs python kalico stack firstboot package"

say() { printf '%s\n' "ocfs: $*"; }
die() { printf '%s\n' "ocfs: error: $*" >&2; exit 1; }

# sources.lock: NAME KIND VERSION LOCATION CHECKSUM LICENSE
lock_get() {  # NAME FIELD(2..6)
    awk -v n="$1" -v f="$2" '$1 == n && $1 !~ /^#/ { print $f; exit }' "$TOP/sources.lock"
}

url_of() {  # LOCATION -> URL (ingenic-ftp: needs the published public login)
    case "$1" in
    ingenic-ftp:*)
        [ -n "${INGENIC_FTP_USER:-}" ] && [ -n "${INGENIC_FTP_PASS:-}" ] ||
            die "set INGENIC_FTP_USER and INGENIC_FTP_PASS (Ingenic's public login; see c5-kernel-test's README)"
        printf 'ftp://%s:%s@ftp.ingenic.com.cn/%s' "$INGENIC_FTP_USER" "$INGENIC_FTP_PASS" "${1#ingenic-ftp:}" ;;
    *) printf '%s' "$1" ;;
    esac
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

fetch_one() {  # NAME
    kind=$(lock_get "$1" 2); ver=$(lock_get "$1" 3); loc=$(lock_get "$1" 4); sum=$(lock_get "$1" 5)
    [ -n "$kind" ] || die "$1 is not in sources.lock"
    [ "$ver" != TBD ] && [ "$sum" != TBD ] || die "$1 is not pinned yet (TBD in sources.lock)"
    mkdir -p "$DL"
    case "$kind" in
    git)
        d=$DL/$1
        [ -d "$d/.git" ] || git clone -q "$loc" "$d"
        git -C "$d" cat-file -e "$ver^{commit}" 2>/dev/null || git -C "$d" fetch -q origin "$ver"
        git -C "$d" -c advice.detachedHead=false checkout -q "$ver"
        [ "$(git -C "$d" rev-parse HEAD)" = "$ver" ] || die "$1: not at $ver"
        ;;
    tarball|prebuilt-toolchain|wheel)
        f=$DL/$(basename "${loc#ingenic-ftp:}")
        [ -f "$f" ] || { say "fetching $1"; curl -fsSL --retry 3 -o "$f.part" "$(url_of "$loc")"; mv "$f.part" "$f"; }
        case "$sum" in
        sha256:*) [ "$(sha256_of "$f")" = "${sum#sha256:}" ] || die "$1: checksum mismatch ($f)" ;;
        md5:*)
            m=$(md5sum "$f" 2>/dev/null | cut -d' ' -f1 || md5 -q "$f")
            [ "$m" = "${sum#md5:}" ] || die "$1: md5 mismatch ($f)"
            seen=$OUT/sources.seen; mkdir -p "$OUT"; s=$(sha256_of "$f")
            old=$(awk -v n="$1" '$1 == n { print $2 }' "$seen" 2>/dev/null || true)
            [ -z "$old" ] || [ "$old" = "$s" ] || die "$1: sha256 changed since the last build"
            [ -n "$old" ] || printf '%s %s\n' "$1" "$s" >> "$seen" ;;
        *) die "$1: no usable checksum" ;;
        esac
        ;;
    fetched-at-first-boot) ;;   # the printer fetches it (Entware), as OpenCreator does
    *) die "$1: unknown kind $kind" ;;
    esac
}

stage_fetch() {
    for n in $(awk '$1 !~ /^#/ && NF >= 6 && $3 != "TBD" && $5 != "TBD" && $2 != "fetched-at-first-boot" { print $1 }' "$TOP/sources.lock"); do
        fetch_one "$n"
    done
    say "fetch: done (TBD entries skipped: $(awk '$1 !~ /^#/ && NF >= 6 && ($3 == "TBD" || $5 == "TBD") { printf "%s ", $1 }' "$TOP/sources.lock"))"
}

stage_toolchain() {
    f=$DL/mips-xburst2-linux-toolchain-r6.0.0.tar.bz2
    [ -f "$f" ] || fetch_one mips-xburst2-toolchain
    T=$WORK/toolchain
    [ -x "$T/mips-xburst2-linux-toolchain-r6.0.0/bin/mips-xburst2-linux-gnu-gcc" ] && { say "toolchain: present"; return; }
    mkdir -p "$T"; $NICE tar -xjf "$f" -C "$T"
    say "toolchain: $T"
}

todo() { say "$1: not written yet (phase 2) - $2"; return 0; }

# ---- the SPL (phase 6) ----
# Ingenic's U-Boot 2013.07 from the SDK, configuration x2600e_base_ota_xImage_msc0: an SPL
# that starts Linux itself (no U-Boot proper is used at boot), reads the `ota` partition
# and takes `kernel`/`rootfs` or `kernel2`/`rootfs2`. Two changes, both made here:
# the partition table built into it (boot/spl/partitions-tab.py from the layout file) and
# the board header's console and command line, as the printer's own SPL has them
# (docs/ingenic-format.md). NOT run by any emulator: see docs/plan.md Q2.
stage_boot() {
    stage_toolchain
    SDKU=ingenic-linux-kernel5.10-x2600-v5.0-20251115
    f=$DL/$SDKU.tar.bz2
    [ -f "$f" ] || fetch_one ingenic-x2600-sdk-v5.0
    U=$WORK/uboot/$SDKU/u-boot
    if [ ! -f "$U/boards.cfg" ]; then
        rm -rf "$WORK/uboot"; mkdir -p "$WORK/uboot"
        $NICE tar -xjf "$f" -C "$WORK/uboot" "$SDKU/u-boot"
    fi
    python3 "$TOP/boot/spl/partitions-tab.py" "$TOP/ingenic/creator5-layout.json" \
        > "$U/board/ingenic/x2600_base/partitions.tab"
    # The board header: the Creator 5's console (UART0, 115200; Ingenic's board has UART2 at
    # 3 Mbaud), no `quiet`, and the memory set aside as on the printer's own command line
    # (rmem 16 MiB, rtos_size 4 MiB). Each line replaces Ingenic's CONFIG_ARG_QUIET line.
    h=$U/include/configs/x2600_base.h
    grep -q 'OCFS' "$h" || sed -i 's|^#define CONFIG_ARG_QUIET$|/* OCFS: the Creator 5 */\
#define CONFIG_ARGS_EXTRA "loglevel=8"\
#define CONFIG_SYS_UART_INDEX 0\
#define CONFIG_BAUDRATE 115200\
#define CONFIG_RMEM_MB 16\
#define CONFIG_RTOS_SIZE_MB 4|' "$h"
    grep -q '^#define CONFIG_RTOS_SIZE_MB 4$' "$h" || die "boot: the board header is not as expected"
    # The host tools must take U-Boot's own libfdt and hash headers, not the ones of the
    # same names that a build host may have in /usr/include (libfdt, libmd).
    mkdir -p "$U/hostfdt"
    for h in libfdt.h libfdt_env.h fdt.h sha1.h sha256.h; do cp "$U/include/$h" "$U/hostfdt/"; done
    grep -q 'hostfdt' "$U/tools/Makefile" ||
        sed -i 's|^\(HOSTCPPFLAGS =\t\)-include|\1-I $(SRCTREE)/hostfdt -include|' "$U/tools/Makefile"
    grep -q 'hostfdt' "$U/tools/Makefile" || die "boot: tools/Makefile is not as expected"
    cc=$WORK/toolchain/mips-xburst2-linux-toolchain-r6.0.0/bin/mips-xburst2-linux-gnu-
    # 2013 host-tool sources: what GCC 14 and later refuse by default stays a warning
    hostcc="${HOSTCC:-cc} -Wno-error=implicit-function-declaration -Wno-error=implicit-int -Wno-error=int-conversion -Wno-error=incompatible-pointer-types"
    ( cd "$U" && $NICE make -s distclean >/dev/null 2>&1 || true
      cd "$U" && $NICE make -s CROSS_COMPILE="$cc" x2600e_base_ota_xImage_msc0_config &&
      $NICE make -s -j"$JOBS" CROSS_COMPILE="$cc" HOSTCC="$hostcc" ) > "$WORK/uboot/build.log" 2>&1 ||
        die "boot: the build failed, see $WORK/uboot/build.log"
    [ -f "$U/u-boot-with-spl-mbr-gpt.bin" ] || die "boot: no u-boot-with-spl-mbr-gpt.bin"
    mkdir -p "$OUT"
    cp "$U/u-boot-with-spl-mbr-gpt.bin" "$OUT/u-boot-with-spl-mbr-gpt.ingenic.bin"
    # what follows the MBR and GPT (34 sectors): the SPL as it goes to 0x4400
    tail -c +17409 "$U/u-boot-with-spl-mbr-gpt.bin" > "$OUT/u-boot-with-spl.bin"
    say "boot: $OUT/u-boot-with-spl.bin ($(wc -c < "$OUT/u-boot-with-spl.bin") bytes)"
}

# ---- kernel and modules (phase 2) ----
SDK5=ingenic-linux-kernel5.10-x2600-v5.0-20251115
TC_BIN=$WORK/toolchain/mips-xburst2-linux-toolchain-r6.0.0/bin
KSRC=$WORK/$SDK5/kernel/kernel-5.10      # the SDK's kernel tree, patched (below)
KOUT=$WORK/kernel-out                     # the build (O=)
# c5-kernel-test (GPL-2.0, pinned in sources.lock): its configuration fragments and the one
# patch OCFS takes from it (see boot/kernel/README.md for why the others are left out)
C5KT_FRAGMENTS="stock.fragment usb-serial.fragment usb-ethernet.fragment"
C5KT_PATCHES="0004-dwc2-split-bulk-in-nak-delay.patch"

# the kernel's xImage target calls U-Boot's mkimage: our stand-in when the host has none
host_tools() {
    command -v mkimage >/dev/null 2>&1 && return 0
    mkdir -p "$WORK/hostbin"
    printf '#!/bin/sh\nexec python3 "%s" "$@"\n' "$TOP/boot/tools/mkimage.py" > "$WORK/hostbin/mkimage"
    chmod +x "$WORK/hostbin/mkimage"
}
kmake() { PATH=$TC_BIN:$WORK/hostbin:$PATH $NICE make -C "$KSRC" O="$KOUT" ARCH=mips CROSS_COMPILE=mips-xburst2-linux-gnu- "$@"; }

apply_patch() {  # TREE PATCH: once (a patch that reverses cleanly is in already)
    patch -d "$1" -p1 -R --dry-run -s -f < "$2" >/dev/null 2>&1 && return 0
    patch -d "$1" -p1 -s -N < "$2" || die "patch $(basename "$2") does not apply"
}

kernel_tree() {
    [ -x "$TC_BIN/mips-xburst2-linux-gnu-gcc" ] || stage_toolchain
    fetch_one c5-kernel-test
    if [ ! -f "$KSRC/.ocfs-unpacked" ]; then
        fetch_one ingenic-x2600-sdk-v5.0
        say "kernel: unpacking the SDK's kernel/kernel-5.10 (a few minutes)"
        rm -rf "$WORK/$SDK5.part"; mkdir -p "$WORK/$SDK5.part"
        $NICE tar -xjf "$DL/$SDK5.tar.bz2" -C "$WORK/$SDK5.part" "$SDK5/kernel/kernel-5.10"
        rm -rf "${WORK:?}/$SDK5"; mv "$WORK/$SDK5.part/$SDK5" "$WORK/$SDK5"; rmdir "$WORK/$SDK5.part"
        touch "$KSRC/.ocfs-unpacked"
    fi
    grep -q '^SUBLEVEL = 186$' "$KSRC/Makefile" || die "$KSRC is not Linux 5.10.186"
    for p in $C5KT_PATCHES; do apply_patch "$KSRC" "$DL/c5-kernel-test/patches/$p"; done
    for p in "$TOP"/boot/kernel/patches/*.patch; do apply_patch "$KSRC" "$p"; done
    cp "$TOP/boot/kernel/src/panel-ocfs-kx070.c" "$KSRC/module_drivers/drivers/video/fbdev/ingenic/fb_stage/displays/"
    cp "$TOP/boot/kernel/dts/ocfs-creator5.dts" "$KSRC/module_drivers/dts/"
}

stage_kernel() {
    kernel_tree
    host_tools
    frags=""
    for f in $C5KT_FRAGMENTS; do frags="$frags $DL/c5-kernel-test/config/$f"; done
    frags="$frags $TOP/boot/kernel/config/ocfs.fragment"
    mkdir -p "$KOUT" "$OUT"
    kmake x2600_module_base_linux_mmc0_defconfig >/dev/null
    # shellcheck disable=SC2086
    PATH=$TC_BIN:$PATH "$KSRC/scripts/kconfig/merge_config.sh" -m -O "$KOUT" "$KOUT/.config" $frags >/dev/null
    kmake olddefconfig >/dev/null
    # olddefconfig silently drops options whose dependencies are unmet (c5-kernel-test's check)
    for f in $frags; do
        while IFS= read -r line; do
            case $line in CONFIG_*) grep -qxF "$line" "$KOUT/.config" || die "config lost: $line ($f)" ;; esac
        done < "$f"
    done
    say "kernel: building (nice, -j$JOBS)"
    kmake -j"$JOBS" xImage modules
    rel=$(cat "$KOUT/include/config/kernel.release")
    [ "$rel" = "5.10.186+" ] || die "kernel release is $rel, not 5.10.186+"
    img=$KOUT/arch/mips/boot/compressed/xImage
    size=$(wc -c < "$img")
    [ "$size" -le 8388608 ] || die "xImage is $size bytes: larger than the 8 MiB kernel partition"
    cp "$img" "$OUT/xImage"
    cp "$KOUT/.config" "$OUT/kernel.config"
    cp "$KOUT/System.map" "$OUT/System.map"
    say "kernel: $OUT/xImage ($size bytes, $rel)"
}

modmake() {  # DIR [make variables...]: an out-of-tree module against $KOUT
    d=$1; shift
    kmake M="$d" "$@" modules
}

stage_modules() {
    [ -f "$KOUT/Module.symvers" ] || die "build the kernel first (./build.sh kernel)"
    M=$OUT/modules; mkdir -p "$M"
    # 8821cu.ko: morrownr's RTL8821CU driver (as Ingenic's Buildroot package builds it) with
    # OCFS's power hooks (boot/modules/8821cu/platform_ops.c: the power_on= pin parameter)
    fetch_one rtl8821cu
    d=$WORK/mod-8821cu; rm -rf "$d"; mkdir -p "$d"
    (cd "$DL/rtl8821cu" && git archive --format=tar HEAD) | tar -xf - -C "$d"
    cp "$TOP/boot/modules/8821cu/platform_ops.c" "$d/platform/platform_ops.c"
    modmake "$d" CONFIG_PLATFORM_AUTODETECT=n CONFIG_RTL8821CU=m -j"$JOBS" \
        USER_EXTRA_CFLAGS="-DCONFIG_LITTLE_ENDIAN -DCONFIG_IOCTL_CFG80211 -DRTW_USE_CFG80211_STA_EVENT -Wno-error"
    cp "$d/8821cu.ko" "$M/8821cu.ko"
    # gt9xx_touch.ko: the SDK's Goodix GT9xx driver as one module (its Kconfig only builds it in)
    d=$WORK/mod-gt9xx; rm -rf "$d"; mkdir -p "$d"
    cp "$KSRC"/module_drivers/drivers/input/touchscreen/gt9xx_touch/*.[ch] "$d/"
    cp "$TOP/boot/modules/gt9xx_touch/Kbuild" "$d/Kbuild"
    modmake "$d"
    cp "$d/gt9xx_touch.ko" "$M/gt9xx_touch.ko"
    # soc_mcu.ko: clean-room part CR6. Built here only once the clean room has written it
    # (cleanroom/CR6-soc-mcu/: Kbuild + sources); this script does not provide one.
    if [ -f "$TOP/cleanroom/CR6-soc-mcu/Kbuild" ]; then
        d=$WORK/mod-soc-mcu; rm -rf "$d"; cp -r "$TOP/cleanroom/CR6-soc-mcu" "$d"
        modmake "$d"
        cp "$d/soc_mcu.ko" "$M/soc_mcu.ko"
    else
        rm -f "$M/soc_mcu.ko"
        say "modules: soc_mcu.ko not built - CR6 is clean-room work, not written yet (cleanroom/CR6-soc-mcu.md)"
    fi
    for k in "$M"/*.ko; do PATH=$TC_BIN:$PATH mips-xburst2-linux-gnu-strip --strip-debug "$k"; done
    say "modules: $(cd "$M" && ls | tr "\n" " ")"
}
# ---- root file system (phase 3) ----
BR_VER=2026.02.3
BR_SRC=$WORK/buildroot-$BR_VER           # Buildroot, unpacked
BR_OUT=$WORK/rootfs-out                  # its build (O=)
ROOTFS_MAX=104857600                     # the rootfs partitions: 204800 sectors

brmake() {
    # Buildroot's own make runs one package at a time; BR2_JLEVEL is each package's -j
    OCFS_TOOLCHAIN=$WORK/toolchain/mips-xburst2-linux-toolchain-r6.0.0 OCFS_OUT=$OUT \
    OCFS_VERSION=$VERSION BR2_DL_DIR=$DL/buildroot \
        $NICE make -C "$BR_SRC" O="$BR_OUT" BR2_EXTERNAL="$TOP/rootfs" BR2_JLEVEL="$JOBS" "$@"
}

stage_rootfs() {
    [ -x "$TC_BIN/mips-xburst2-linux-gnu-gcc" ] || stage_toolchain
    if [ ! -f "$BR_SRC/.ocfs-unpacked" ]; then
        fetch_one buildroot
        rm -rf "$BR_SRC" "$WORK/buildroot.part"; mkdir -p "$WORK/buildroot.part"
        $NICE tar -xJf "$DL/buildroot-$BR_VER.tar.xz" -C "$WORK/buildroot.part"
        mv "$WORK/buildroot.part/buildroot-$BR_VER" "$BR_SRC"; rmdir "$WORK/buildroot.part"
        touch "$BR_SRC/.ocfs-unpacked"
    fi
    mkdir -p "$BR_OUT" "$OUT" "$DL/buildroot"
    [ -d "$OUT/seed/installer" ] || stage_firstboot
    [ -d "$OUT/modules" ] || say "rootfs: no out/modules yet (./build.sh modules): the seed gets no kernel modules"
    brmake ocfs_creator5_defconfig >/dev/null
    # the clean-room parts are local sources that change: always taken afresh
    brmake ocfs-cleanroom-dirclean >/dev/null
    say "rootfs: Buildroot $BR_VER (nice, -j$JOBS per package; the first build takes an hour or more)"
    brmake
    img=$BR_OUT/images/rootfs.squashfs
    size=$(wc -c < "$img")
    [ "$size" -le "$ROOTFS_MAX" ] || die "rootfs.squashfs is $size bytes: larger than the rootfs partition"
    cp "$img" "$OUT/rootfs.squashfs"
    say "rootfs: clean-room parts:"
    sed 's/^/    /' "$BR_OUT/target/usr/share/ocfs/cleanroom.txt" 2>/dev/null || true
    say "rootfs: $OUT/rootfs.squashfs ($size bytes)"
}
stage_python()    { todo python "build-python-13 ./build.sh c5 with KALICO_REF from sources.lock"; }
stage_kalico()    { todo kalico "Kalico klippy at the pinned commit; chip builds (OpenCreator's mcu-firmware configs)"; }
stage_stack()     { todo stack "Moonraker checkout + venv recipe, Fluidd/Mainsail release zips, nginx, ustreamer (creator5 branch), mjpg-streamer, GrumpyScreen"; }
# ---- first boot's seed (phase 4) ----
# What first boot needs from pinned sources besides OCFS's own files, put into out/seed/ for
# the rootfs stage to copy to /usr/share/ocfs/seed/: OpenCreator's installer steps
# (touchscreen-installer's payload-template, LGPL-3.0, as it is, with its licence) without
# its prebuilt parts (the camera firmware and its updater and the stock boot picture, which
# are FlashForge's, and the prebuilt wheels).
stage_firstboot() {
    fetch_one opencreator-installer
    S=$OUT/seed; rm -rf "$S/installer"; mkdir -p "$S/installer"
    (cd "$DL/opencreator-installer" && git archive --format=tar HEAD payload-template LICENSE.md) |
        tar -xf - -C "$S/installer" --strip-components=0
    mv "$S/installer/payload-template"/* "$S/installer/"; rmdir "$S/installer/payload-template"
    rm -rf "$S/installer/camera-firmware" "$S/installer/soc/wheels" "$S/installer/mcu-firmware"
    rm -f "$S/installer/common/flash-camera-firmware.sh" "$S/installer/installers"/*/96-flash-camera-firmware.sh
    # FlashForge's boot picture (the installer keeps it for its "back to stock"), and tunneled
    # mode, which OCFS does not set up
    rm -f "$S/installer/common/stock-logo.jpeg"
    rm -rf "$S/installer/tunnel" "$S/installer/installers/tunnel"
    git -C "$DL/opencreator-installer" rev-parse HEAD > "$S/installer/COMMIT"
    # nothing binary may be left: the seed is scripts and pictures only
    bad=$(find "$S/installer" -type f \( -name '*.bin' -o -name '*.whl' -o -name '*_mips' -o -name '*.ko' \) | head -n 3)
    [ -z "$bad" ] || die "firstboot: prebuilt files left in the installer seed: $bad"
    say "firstboot: $S/installer (touchscreen-installer $(cut -c1-7 "$S/installer/COMMIT"))"
}

stage_package() {
    mkdir -p "$OUT"
    if [ ! -f "$OUT/xImage" ] || [ ! -f "$OUT/rootfs.squashfs" ]; then
        say "package: no kernel/rootfs built yet: writing the phase-1 placeholder package"
        sh "$TOP/ingenic/make-placeholder.sh" "$OUT/placeholder" "${OPENCREATOR_FS:-$DL/opencreator-fs}"
        return
    fi
    set -- --image "xImage=$OUT/xImage" --image "rootfs.squashfs=$OUT/rootfs.squashfs"
    # the same system for a printer that keeps the SPL it has (boot/spl/README.md)
    python3 "$TOP/ingenic/pack.py" pack --out "$OUT/OCFS-creator5-$VERSION-keep-spl.ingenic" --keep-boot "$@"
    if [ -f "$OUT/u-boot-with-spl.bin" ]; then
        python3 "$TOP/ingenic/pack.py" pack --out "$OUT/OCFS-creator5-$VERSION.ingenic" "$@" --spl "$OUT/u-boot-with-spl.bin"
    else
        say "package: no SPL built (./build.sh boot): only the keep-spl package is written"
        rm -f "$OUT/OCFS-creator5-$VERSION.ingenic"
    fi
}

case "${1:-}" in
--list)
    for s in $STAGES; do
        case $s in fetch|toolchain|boot|kernel|modules|rootfs|firstboot|package) st=works ;; *) st="not yet" ;; esac
        printf '%-10s %s\n' "$s" "$st"
    done
    exit 0 ;;
-h|--help) sed -n '2,31p' "$0"; exit 0 ;;
esac

run="$*"
[ -n "$run" ] || run=$STAGES
for s in $run; do
    case " $STAGES " in *" $s "*) ;; *) die "unknown stage $s (see --list)" ;; esac
    say "== $s"
    "stage_$s"
done
