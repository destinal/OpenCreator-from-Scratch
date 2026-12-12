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
#              with the Creator 5's partition table -> out/u-boot-with-spl.bin (the SPL
#              alone, 24576 bytes; pack.py puts it behind its MBR and GPT)
#   kernel     Linux 5.10.186 from Ingenic's SDK v5.0, c5-kernel-test's configuration
#              fragments, boot/kernel/ (GPL-2.0: our fragment, patches, the board's device
#              tree), ieee754=relaxed built in -> out/xImage, kernel.config, System.map
#   modules    8821cu.ko (morrownr, power_on=<pin>), gt9xx_touch.ko (SDK), soc_mcu.ko once
#              the clean room has written CR6 -> out/modules/
#   python     python-hf for the c5 target with build-python-13 (Python 3.13, Klippy's
#              packages, Kalico's c_helper.so) -> out/seed/stack/python-hf-c5-release.zip
#   kalico     the commits of Kalico's host tree and OpenCreator's files that first boot
#              fetches from their upstream (not carried) -> out/seed/stack/pins
#   armtc      with OCFS_TC=own: the chips' compiler and C library (GCC 13.2.1, binutils
#              2.41, newlib and newlib-nano) built from Arm's 13.2.Rel1 sources by
#              toolchain/arm/build-arm-none-eabi.sh -> work/armtc/install (about 40 min)
#   chips      Kalico for the printer's four controller chips, from the commit OpenCreator
#              names for them, with Arm's GNU toolchain 13.2.Rel1 (prebuilt, or with
#              OCFS_TC=own the armtc stage's) -> out/seed/mcu/ (the four
#              .hex files, SHA256SUMS, VERSION), which the printer flashes at power-on
#   firstboot  OpenCreator's installer steps from pinned sources -> out/seed/installer/
#   stack      GrumpyScreen, ustreamer and Moonraker's two compiled Python packages, from
#              source -> out/seed/stack/, out/seed/installer/soc/wheels/
#   rootfs     Buildroot 2026.02.3 (LTS) with Ingenic's r6.0.0 toolchain as external
#              toolchain, rootfs/ as BR2_EXTERNAL (OpenCreator's mount points and start-up
#              order, our init scripts, the clean-room parts, first boot and out/seed/ as
#              /usr/share/ocfs/seed/) -> out/rootfs.squashfs
#   package    out/OCFS-creator5-<version>.ingenic for the Creator 5 and
#              out/OCFS-creator5pro-<version>.ingenic for the Creator 5 Pro (ingenic/pack.py),
#              and a -keep-spl package of each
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
STAGES="fetch toolchain boot kernel modules python kalico armtc chips firstboot stack rootfs package"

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
    # The eMMC's pads (MSC0) at 1.8 V, as the printer's own SPL and kernel set them; Ingenic's
    # board header says 3.3 V (every OCFS package before 2026-12-05 had that in its SPL).
    sed -i 's|^#define CONFIG_VDD_SD_VOLTAGE	GPIO_VOLTAGE_3V3$|#define CONFIG_VDD_SD_VOLTAGE	GPIO_VOLTAGE_1V8|' "$h"
    grep -q '^#define CONFIG_VDD_SD_VOLTAGE	GPIO_VOLTAGE_1V8$' "$h" || die "boot: the eMMC pads are not set to 1.8 V in the board header"
    # The SPL's small files that Ingenic's tree carries with no licence text
    # (docs/provenance-audit.md, section 3): four are replaced by the clean room's
    # (cleanroom/CR9-spl), and the two the SPL does not use (traps.c, usb_boot.c: nothing
    # of them was linked) are taken out of the SPL's object list.
    for f in common/spl/spl_gpt_partition.c common/spl/spl_auto_args_mem.c \
             arch/mips/cpu/xburst2/x2600/pllsetting.c arch/mips/cpu/xburst2/x2600/check_socid.c; do
        cp "$TOP/cleanroom/CR9-spl/${f##*/}" "$U/$f"
    done
    m=$U/arch/mips/cpu/xburst2/Makefile
    grep -q 'OCFS' "$m" || sed -i \
        -e 's|^COBJS-\$(CONFIG_XBURST_TRAPS) += traps.o$|ifndef CONFIG_SPL_BUILD # OCFS: not in the SPL\nCOBJS-$(CONFIG_XBURST_TRAPS) += traps.o\nendif|' \
        -e 's|^COBJS-\$(CONFIG_SOFT_BURNER) += usb_boot.o$|ifndef CONFIG_SPL_BUILD # OCFS: not in the SPL\nCOBJS-$(CONFIG_SOFT_BURNER) += usb_boot.o\nendif|' "$m"
    [ "$(grep -c 'OCFS: not in the SPL' "$m")" = 2 ] || die "boot: arch/mips/cpu/xburst2/Makefile is not as expected"
    # The eMMC: once the clean room's slot choice (CR10) is there, the SPL reads the eMMC with
    # U-Boot's own GPL MMC code, trimmed to fit (boot/spl/patches/, each says why), in place
    # of Ingenic's spl_jzsdhci.c (no licence text). Until then Ingenic's file stays.
    cr10=$TOP/cleanroom/CR10-spl/spl_ota_slot.c
    if [ -f "$cr10" ]; then
        cp "$cr10" "$U/common/spl/spl_ota_slot.c"
        for p in "$TOP"/boot/spl/patches/*.patch; do
            if ! (cd "$U" && patch -p1 -R -s -f --dry-run < "$p") >/dev/null 2>&1; then
                (cd "$U" && patch -p1 -s -f < "$p") || die "boot: $(basename "$p") does not apply"
            fi
        done
        spl_mmc=gpl
    else
        spl_mmc=ingenic
    fi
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
      $NICE make -s -j"$JOBS" CROSS_COMPILE="$cc" HOSTCC="$hostcc" USE_PRIVATE_LIBGCC=yes ) > "$WORK/uboot/build.log" 2>&1 ||
        die "boot: the build failed, see $WORK/uboot/build.log"
    [ -f "$U/u-boot-with-spl-mbr-gpt.bin" ] || die "boot: no u-boot-with-spl-mbr-gpt.bin"
    mkdir -p "$OUT"
    rm -f "$OUT/u-boot-with-spl-mbr-gpt.ingenic.bin"
    # What goes to 0x4400, behind the MBR and GPT: the SPL alone, in its padded size
    # (CONFIG_SPL_PAD_TO). Ingenic's image goes on with U-Boot proper, which this
    # configuration never starts: it boots Linux from kernel/kernel2 (SPL_OS_OTA_BOOT), and
    # the only path that reads U-Boot proper (SPL_AUTO_DETECT_BOOT) is not compiled in.
    # So U-Boot proper is not shipped (built only because the tree's make builds it).
    pad=24576
    ac=$U/include/autoconf.mk
    grep -q '^CONFIG_SPL_OS_OTA_BOOT=y$' "$ac" && ! grep -q '^CONFIG_SPL_AUTO_DETECT_BOOT=' "$ac" ||
        die "boot: the SPL's configuration could start U-Boot proper: not shipping it alone"
    grep -q "^CONFIG_SPL_PAD_TO=$pad\$" "$ac" || die "boot: CONFIG_SPL_PAD_TO is not $pad"
    spl=$(wc -c < "$U/spl/u-boot-spl.bin")
    [ "$spl" -le "$pad" ] || die "boot: the SPL ($spl bytes) is larger than $pad"
    tail -c +17409 "$U/u-boot-with-spl-mbr-gpt.bin" | head -c "$pad" > "$OUT/u-boot-with-spl.bin"
    head -c "$spl" "$OUT/u-boot-with-spl.bin" | cmp -s - "$U/spl/u-boot-spl.bin" ||
        die "boot: the SPL at 0x4400 of Ingenic's image is not spl/u-boot-spl.bin"
    # the two 64-bit shifts the SPL needs come from U-Boot's own GPL arch/mips/lib
    # (USE_PRIVATE_LIBGCC), not from the toolchain's prebuilt libgcc.a
    ! grep -q 'libgcc\.a(' "$U/spl/u-boot-spl.map" || die "boot: the SPL links the toolchain's libgcc.a"
    # nothing of the four replaced files' originals, nor the two left out
    for s in traps_init enter_usb_boot_mode; do
        ! "${cc}nm" "$U/spl/u-boot-spl" | grep -qw "$s" || die "boot: $s is in the SPL"
    done
    if [ "$spl_mmc" = gpl ]; then
        "${cc}nm" "$U/spl/u-boot-spl" | grep -qw spl_ota_load_kernel && ! "${cc}nm" "$U/spl/u-boot-spl" | grep -qw jzmmc_init ||
            die "boot: the SPL does not read the eMMC with U-Boot's MMC code and CR10"
    fi
    # what the SPL's 22 KiB of on-chip memory holds (text, data and bss; the linker refuses more)
    used=$("${cc}size" "$U/spl/u-boot-spl" | awk 'NR == 2 { print $4 }')
    grep -q '^CONFIG_SPL_MAX_SIZE="(22 \* 1024)"$' "$ac" || die "boot: CONFIG_SPL_MAX_SIZE is not 22 KiB"
    say "boot: SPL eMMC code: $spl_mmc; $used of 22528 bytes of SPL memory used"
    say "boot: $OUT/u-boot-with-spl.bin (the SPL, $spl bytes, padded to $pad; U-Boot proper not shipped)"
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
# (the kernel's banner names who built it, where and when: fixed, so that a build says
# nothing about the build machine and two builds of the same sources agree)
kmake() { PATH=$TC_BIN:$WORK/hostbin:$PATH KBUILD_BUILD_USER=ocfs KBUILD_BUILD_HOST=ocfs KBUILD_BUILD_TIMESTAMP="${OCFS_BUILD_DATE:-Thu Jan  1 00:00:00 UTC 2026}" KBUILD_BUILD_VERSION=1 $NICE make -C "$KSRC" O="$KOUT" ARCH=mips CROSS_COMPILE=mips-xburst2-linux-gnu- "$@"; }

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
    # (an out-of-tree module's __FILE__ is its absolute path on the build machine: made
    # relative to the module's folder)
    d=$1; shift
    kmake M="$d" KCFLAGS="-ffile-prefix-map=$d/=" "$@" modules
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

# The root file system's toolchain: OCFS_TC=own (the default: built by Buildroot from
# source with the patches of toolchain/; docs/plan.md Q57) or OCFS_TC=ingenic (Ingenic's
# prebuilt r6.0.0). Each has its own Buildroot build folder.
OCFS_TC=${OCFS_TC:-own}
case $OCFS_TC in
ingenic) ;;
own) BR_OUT=$WORK/rootfs-own ;;
*) die "OCFS_TC must be ingenic or own" ;;
esac
HOSTCC_DIR=$WORK/hostcc

# The toolchain for what is built outside Buildroot for the printer's user space (python-hf,
# GrumpyScreen, ustreamer, Moonraker's compiled packages): a folder laid out as Ingenic's
# r6.0.0 is (bin/mips-xburst2-linux-gnu-*, sysroot/), because the modding group's recipes
# look for that. OCFS_TC=ingenic: Ingenic's. OCFS_TC=own: $WORK/tc-own, small scripts that
# run the tools Buildroot built (its root-file-system stage must have run).
USER_TC=$WORK/toolchain/mips-xburst2-linux-toolchain-r6.0.0
PYDIR=$WORK/python                       # python-hf's build
[ "$OCFS_TC" = own ] && { USER_TC=$WORK/tc-own; PYDIR=$WORK/python-own; }
user_tc() {
    if [ "$OCFS_TC" != own ]; then
        [ -x "$USER_TC/bin/mips-xburst2-linux-gnu-gcc" ] || stage_toolchain
        return 0
    fi
    h=$BR_OUT/host
    [ -x "$h/bin/mipsel-buildroot-linux-gnu-gcc" ] ||
        die "OCFS_TC=own: the toolchain is built by the root file system stage first (OCFS_TC=own ./build.sh rootfs)"
    rm -rf "$USER_TC"; mkdir -p "$USER_TC/bin"
    for t in "$h"/bin/mipsel-buildroot-linux-gnu-*; do
        n=${t##*/mipsel-buildroot-linux-gnu-}
        case $n in *.br_real) continue ;; esac
        printf '#!/bin/sh\nexec "%s" "$@"\n' "$t" > "$USER_TC/bin/mips-xburst2-linux-gnu-$n"
        chmod 755 "$USER_TC/bin/mips-xburst2-linux-gnu-$n"
    done
    ln -s "$h/mipsel-buildroot-linux-gnu/sysroot" "$USER_TC/sysroot"
    say "toolchain: OCFS's own for the user-space stages ($("$USER_TC/bin/mips-xburst2-linux-gnu-gcc" -dumpfullversion), glibc from source)"
}

brmake() {
    # Buildroot's own make runs one package at a time; BR2_JLEVEL is each package's -j
    # (the build machine's compilers by way of $HOSTCC_DIR: see stage_rootfs; Buildroot
    # asks git for a version of its own tree: it must not find the OCFS repository above)
    OCFS_TOOLCHAIN=$WORK/toolchain/mips-xburst2-linux-toolchain-r6.0.0 OCFS_OUT=$OUT \
    OCFS_VERSION=$VERSION BR2_DL_DIR=$DL/buildroot GIT_CEILING_DIRECTORIES=$WORK \
        $NICE make -C "$BR_SRC" O="$BR_OUT" BR2_EXTERNAL="$TOP/rootfs" BR2_JLEVEL="$JOBS" \
        ${BR_HOSTCC:+HOSTCC="$HOSTCC_DIR/gcc" HOSTCXX="$HOSTCC_DIR/g++"} "$@"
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
    # OCFS's changes to Buildroot itself (toolchain/patches/buildroot): once per tree
    for p in "$TOP/toolchain/patches/buildroot/$BR_VER"/*.patch; do
        [ -f "$p" ] || continue
        m=$BR_SRC/.ocfs-applied-$(basename "$p")
        [ -f "$m" ] && continue
        patch -d "$BR_SRC" -p1 -s < "$p" || die "rootfs: cannot apply $p to Buildroot"
        touch "$m"
    done
    mkdir -p "$BR_OUT" "$OUT" "$DL/buildroot"
    BR_HOSTCC=
    if [ "$OCFS_TC" = own ]; then
        # GCC 14's own sources do not build with a build machine's compiler that defaults
        # to C23 / C++20 or later: Buildroot is given the build machine's compilers with
        # the older defaults (a package that names a standard itself still gets its own)
        mkdir -p "$HOSTCC_DIR"
        printf '#!/bin/sh\nexec %s -std=gnu17 "$@"\n' "$(command -v gcc)" > "$HOSTCC_DIR/gcc"
        printf '#!/bin/sh\nexec %s -std=gnu++17 "$@"\n' "$(command -v g++)" > "$HOSTCC_DIR/g++"
        chmod 755 "$HOSTCC_DIR/gcc" "$HOSTCC_DIR/g++"
        BR_HOSTCC=1
    fi
    [ -d "$OUT/seed/installer" ] || stage_firstboot
    [ -d "$OUT/modules" ] || say "rootfs: no out/modules yet (./build.sh modules): the seed gets no kernel modules"
    cat "$TOP/rootfs/configs/ocfs_creator5_defconfig" "$TOP/rootfs/configs/toolchain-$OCFS_TC.fragment" > "$BR_OUT/ocfs.defconfig"
    brmake defconfig BR2_DEFCONFIG="$BR_OUT/ocfs.defconfig" >/dev/null
    say "rootfs: toolchain: $OCFS_TC"
    # the clean-room parts are local sources that change: always taken afresh
    brmake ocfs-cleanroom-dirclean >/dev/null
    # licence texts (docs/provenance-audit.md, a): Buildroot's own collection for its
    # packages, and the texts of what is built outside it; post-build.sh puts both into
    # the image at /usr/share/licenses, and out/legal-info goes with a release
    rm -rf "$OUT/legal-info"; mkdir -p "$OUT/legal-info/other"
    if brmake legal-info > "$WORK/legal-info.log" 2>&1; then
        # (its lines for OCFS's own packages name the build machine's folder: "." instead)
        sed "s#$TOP/rootfs/\.\./#./#g; s#$TOP/#./#g" "$BR_OUT/legal-info/manifest.csv" > "$OUT/legal-info/buildroot-manifest.csv"
        cp -R "$BR_OUT/legal-info/licenses" "$OUT/legal-info/buildroot"
    else
        say "rootfs: WARNING: Buildroot's legal-info failed ($WORK/legal-info.log): no licence texts for its packages"
    fi
    for l in "OCFS:$TOP/LICENSE" "linux-ingenic-x2600:$KSRC/COPYING" \
        "u-boot-ingenic-x2600-spl:$WORK/uboot/$SDK5/u-boot/COPYING" \
        "kalico:$DL/kalico-c5/COPYING" "opencreator-fs:$DL/opencreator-fs/LICENSE" \
        "opencreator-installer:$DL/opencreator-installer/LICENSE.md" \
        "grumpyscreen:$DL/grumpyscreen/LICENSE" "ustreamer:$DL/ustreamer-c5/LICENSE" \
        "rtl8821cu:$DL/rtl8821cu/LICENSE" "build-python-13:$DL/build-python-13/LICENSE"; do
        [ -f "${l#*:}" ] && cp "${l#*:}" "$OUT/legal-info/other/${l%%:*}.txt"
    done
    # what the chips' compiler links into their images (with OCFS_TC=own, built by armtc)
    a=$ARMTC/src/arm-gnu-toolchain-src-snapshot-13.2.Rel1
    for l in "chips-newlib:$ARMTC/src/newlib-cygwin/COPYING.NEWLIB" \
        "chips-libgloss:$ARMTC/src/newlib-cygwin/COPYING.LIBGLOSS" \
        "chips-libgcc-runtime-exception:$a/COPYING.RUNTIME" "chips-libgcc-gpl-3.0:$a/COPYING3"; do
        [ -f "${l#*:}" ] && cp "${l#*:}" "$OUT/legal-info/other/${l%%:*}.txt"
    done
    if [ "$OCFS_TC" = own ]; then
        tcnote="The C library (glibc) and the compiler's run-time libraries (libgcc, libstdc++,
libatomic) are built from source with the rest (buildroot/: glibc, gcc-final; glibc:
LGPL-2.1-or-later; GCC's libraries: GPL-3.0-or-later with the GCC Runtime Library Exception)."
    else
        tcnote="The C library and the compiler's run-time libraries come from Ingenic's toolchain
release r6.0.0 (glibc: LGPL-2.1-or-later; GCC's libraries: GPL-3.0-or-later with the GCC
Runtime Library Exception)."
    fi
    cat > "$OUT/legal-info/SOURCE-OFFER.txt" <<'EOL'
This package contains software under the GNU General Public License versions 2 and 3, the
GNU Lesser General Public License and other free software licences; the licence texts are
in /usr/share/licenses of the image and in the legal-info archive of this release.

For three years from the date of this release, the OpenCreator from Scratch project will
give anyone who asks the complete corresponding source code of every program in this
package that is under the GNU General Public License or the GNU Lesser General Public
License, as used to build it: the source archives and repositories named in sources.lock
at this release's tag (with their checksums), the patches and configuration in the
project's repository at that tag, and the build script build.sh, on a common medium or by
download, for no more than the cost of making the copy. Ask by opening an issue at
https://github.com/destinal/OpenCreator-from-Scratch/issues

The same sources can be fetched by anyone with `./build.sh fetch`, which checks each
against sources.lock.
EOL
    cat > "$OUT/legal-info/README.txt" <<EOL
Licence texts for what this image holds. buildroot/ and buildroot-manifest.csv: the packages
Buildroot built (name, version, licence, source). other/: what OCFS builds outside Buildroot
or carries as source; chips-*: the C library (newlib) and libgcc linked into the controller
chips' firmware with Kalico. $tcnote
Python and its libraries carry their licences inside python-hf. Where each file comes from:
docs/provenance-audit.md in the OCFS repository.
EOL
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
# ---- the stack's seed (phase 4b) ----
# What a printer with no OpenCreator on its user data gets from OCFS itself, so that its
# first boot needs no network: out/seed/stack/, which the rootfs stage puts at
# /usr/share/ocfs/seed/stack/ (firstboot/steps/install.sh installs from there).

# python-hf: Python 3.13 with Klippy's packages and Kalico's c_helper.so, by the modding
# group's own recipe (build-python-13, MIT, pinned), with OCFS's toolchain download and the
# pinned Kalico commit. The recipe checks its sources against its own sources.txt, trains
# the interpreter and runs its tests under the build host's qemu-mipsel (user mode).
stage_python() {
    fetch_one build-python-13; fetch_one kalico-c5
    f=$DL/mips-xburst2-linux-toolchain-r6.0.0.tar.bz2
    [ -f "$f" ] || fetch_one mips-xburst2-toolchain
    user_tc
    P=$PYDIR
    mkdir -p "$OUT/seed/stack"
    # c_helper.so is built from Kalico's klippy/chelper: python-hf is built again when that
    # folder changes, not at every Kalico commit (a Klippy-only change leaves it as it is)
    chelper=$(git -C "$DL/kalico-c5" rev-parse "$(lock_get kalico-c5 3):klippy/chelper")
    stamp="$(lock_get build-python-13 3) $chelper"
    [ "$OCFS_TC" = own ] && stamp="$stamp own-$("$USER_TC/bin/mips-xburst2-linux-gnu-gcc" -dumpfullversion)"
    # (a build from before the stamp named the folder: its Kalico commit has the same one?)
    old=$(cat "$P/built" 2>/dev/null || true)
    case $old in
    "$(lock_get build-python-13 3) "*)
        oc=${old#* }
        if [ "$oc" != "$chelper" ] && [ "$(git -C "$DL/kalico-c5" rev-parse "$oc:klippy/chelper" 2>/dev/null)" = "$chelper" ]; then
            echo "$stamp" > "$P/built"
        fi ;;
    esac
    if [ "$(cat "$P/built" 2>/dev/null)" = "$stamp" ] && [ -f "$P/src/out/python-hf-c5.tar.gz" ]; then
        say "python: already built from the pinned recipe and Kalico (remove $P/built to build again)"
        python_zip
        return 0
    fi
    rm -rf "$P/src" "$P/built"; mkdir -p "$P/src" "$P/cache/downloads"
    (cd "$DL/build-python-13" && git archive --format=tar HEAD) | tar -xf - -C "$P/src"
    ln -sf "$f" "$P/cache/downloads/$(basename "$f")"
    chmod +x "$P/src/tests"/*.sh     # the recipe runs them by path
    # GCC 13 and later install GCC's limits.h and syslimits.h in include/, not include-fixed/
    # (Ingenic's GCC 12 has them there): the recipe's "gcc kit" step copies them from there
    if [ "$OCFS_TC" = own ]; then
        # and Buildroot's sysroot has libstdc++ in usr/lib, where Ingenic's has it in lib
        sed -i -e 's|/include-fixed/{limits.h,syslimits.h}|/include/{limits.h,syslimits.h}|' \
            -e 's|^    SYSLIBS="\$SYSROOT/lib"$|    SYSLIBS="$SYSROOT/lib $SYSROOT/usr/lib"|' "$P/src/build.sh"
        grep -q '/include/{limits.h,syslimits.h}' "$P/src/build.sh" &&
            [ "$(grep -c '^    SYSLIBS="\$SYSROOT/lib \$SYSROOT/usr/lib"$' "$P/src/build.sh")" = 2 ] ||
            die "python: the recipe's gcc kit and bundle steps are not as expected"
    fi
    # The build machine's own Python 3.13, which the recipe needs to cross-build CPython.
    # Built here, where the recipe looks for it, without the ssl and hashlib modules: a
    # build host's OpenSSL can be newer than this Python's _ssl.c compiles against
    # (OpenSSL 4), and nothing in the cross build uses them.
    if [ ! -x "$P/cache/hostpy/bin/python3.13" ]; then
        line=$(grep '^Python-3\.13\.[0-9]*\.tar\.xz ' "$P/src/sources.txt") || die "python: no Python source in the recipe's sources.txt"
        # shellcheck disable=SC2086
        set -- $line
        t=$P/cache/downloads/$1
        [ -f "$t" ] || { curl -fsSL --retry 3 -o "$t.part" "$3"; mv "$t.part" "$t"; }
        [ "$(sha256_of "$t")" = "$2" ] || die "python: checksum mismatch ($t)"
        say "python: the build machine's Python ($1)"
        rm -rf "$P/cache/hostpy-src" "$P/cache/hostpy"; mkdir -p "$P/cache/hostpy-src"
        tar -xJf "$t" -C "$P/cache/hostpy-src" --strip-components=1
        (cd "$P/cache/hostpy-src" &&
            ./configure --prefix="$P/cache/hostpy" --without-ensurepip py_cv_module__ssl=n/a py_cv_module__hashlib=n/a >/dev/null &&
            $NICE make -j"$JOBS" && $NICE make install) > "$P/hostpy.log" 2>&1 ||
            { rm -rf "$P/cache/hostpy"; die "python: the build machine's Python failed, see $P/hostpy.log"; }
    fi
    # The recipe unpacks Ingenic's toolchain into its cache as tc-r6 when none is there:
    # with OCFS's own toolchain, tc-r6 is that one.
    if [ "$OCFS_TC" = own ]; then
        rm -rf "$P/cache/tc-r6"; ln -s "$USER_TC" "$P/cache/tc-r6"
    fi
    test=; command -v qemu-mipsel >/dev/null 2>&1 || command -v qemu-mipsel-static >/dev/null 2>&1 || test=--no-test
    say "python: build-python-13 c5 (nice, -j$JOBS; about an hour the first time), log in $P/build.log"
    # The cross build must not see the build machine's own libraries through pkg-config
    # (readline, ncurses: CPython's configure would switch those modules on and fail).
    mkdir -p "$P/no-pkgconfig"
    (cd "$P/src" && WORK=$P/cache J=$JOBS KALICO_DIR=$DL/kalico-c5 PKG_CONFIG_LIBDIR=$P/no-pkgconfig PKG_CONFIG_PATH= \
        $NICE bash ./build.sh c5 $test) > "$P/build.log" 2>&1 ||
        die "python: the build failed, see $P/build.log"
    grep -q "$(lock_get kalico-c5 3)" "$P/src/out/BUILDINFO-c5" || die "python: c_helper.so is not from the pinned Kalico commit"
    echo "$stamp" > "$P/built"
    python_zip
}
# The bundle as the release zip OpenCreator's install-python.sh takes (the .tar.gz, its
# checksum, the build record), with the build machine's folder names taken out of it
# (rootfs/scrub-build-paths.py: they are in configuration records and assertion texts).
python_zip() {
    P=$PYDIR
    Z=$P/zip; rm -rf "$Z"; mkdir -p "$Z"
    python3 "$TOP/rootfs/scrub-build-paths.py" "$P/src/out/python-hf-c5.tar.gz" "$Z/python-hf-c5.tar.gz" \
        "$P" "$TOP" "$DL" "${HOME:-$TOP}" || die "python: could not clean the bundle of build paths"
    # and of the compiler's name in its programs (.comment; rootfs/strip-comment.py)
    python3 "$TOP/rootfs/strip-comment.py" "$USER_TC/bin/mips-xburst2-linux-gnu-objcopy" "$Z/python-hf-c5.tar.gz" >/dev/null ||
        die "python: could not take .comment out of the bundle"
    (cd "$Z" && sha256sum python-hf-c5.tar.gz > python-hf-c5.tar.gz.sha256)
    sed "s|$TOP|/ocfs-build|g; s|${HOME:-$TOP}|/ocfs-build|g; s|(Buildroot -g[0-9a-f]*\(-dirty\)\{0,1\})|(Buildroot)|g" \
        "$P/src/out/BUILDINFO-c5" > "$Z/BUILDINFO-c5"
    rm -f "$OUT/seed/stack/python-hf-c5-release.zip"
    (cd "$Z" && python3 -m zipfile -c "$OUT/seed/stack/python-hf-c5-release.zip" \
        python-hf-c5.tar.gz python-hf-c5.tar.gz.sha256 BUILDINFO-c5)
    # which klippy/chelper the bundle's c_helper.so was built from (first boot checks the
    # seed's Kalico against it before it hands that file out)
    git -C "$DL/kalico-c5" rev-parse "$(lock_get kalico-c5 3):klippy/chelper" > "$OUT/seed/stack/python-hf-chelper-tree"
    say "python: $OUT/seed/stack/python-hf-c5-release.zip ($(wc -c < "$OUT/seed/stack/python-hf-c5-release.zip") bytes)"
}
# Kalico's host tree and OpenCreator's files (LoopScript, the printer's configuration) are
# NOT carried in the package (docs/plan.md Q55): the printer fetches them from their
# upstream at first boot (firstboot/steps/fetch.sh). The seed only names what to fetch:
# NAME URL COMMIT BRANCH (the branch OpenCreator's installer asks for).
stage_kalico() {
    S=$OUT/seed/stack; mkdir -p "$S"
    rm -rf "$S/kalico.git" "$S/opencreator-fs.git" "$S/opencreator-fs.sparse"
    {
        echo "opencreator-fs $(lock_get opencreator-fs 4) $(lock_get opencreator-fs 3) main"
        echo "kalico $(lock_get kalico-c5 4) $(lock_get kalico-c5 3) something"
    } > "$S/pins"
    grep -c . "$S/pins" | grep -qx 2 && ! grep -qv '^[a-z-]* https://[^ ]* [0-9a-f]\{40\} [a-z]*$' "$S/pins" ||
        die "kalico: the pins for first boot's fetch are not two full commit ids"
    say "kalico: first boot fetches $(tr '\n' ';' < "$S/pins")"
}

# ---- the four controller chips' firmware (docs/plan.md Q33) ----
# Kalico built for the mainboard (GD32H737), the eBoard and heaterBoard (N32G455) and the
# levelBoard (N32G430) by Kalico's own update maker (scripts/build_c5_update.py build), which
# also checks each image: its configuration, that it lies inside the board's application
# area (above FlashForge's boot stage on the three Nations boards) and its reset vector.
# The commit is the one OpenCreator's own files name for the chips, so the printer's chips
# report the version OpenCreator's updater expects and it leaves them alone. Built in a
# clone without tags, as Kalico's notes ask: the version is then the bare commit.
ARM_TC=arm-gnu-toolchain-13.2.Rel1-x86_64-arm-none-eabi
ARMTC=$WORK/armtc
stage_armtc() {
    [ "$OCFS_TC" = own ] || { say "armtc: not used (OCFS_TC=$OCFS_TC: the chips use Arm's prebuilt toolchain)"; return 0; }
    fetch_one arm-gnu-toolchain-src
    if [ -x "$ARMTC/install/bin/arm-none-eabi-gcc" ] && [ -f "$ARMTC/nano.done" ]; then
        say "armtc: present ($("$ARMTC/install/bin/arm-none-eabi-gcc" --version | head -n 1))"; return 0
    fi
    say "armtc: building (nice, -j$JOBS; about 40 minutes), logs in $ARMTC"
    $NICE sh "$TOP/toolchain/arm/build-arm-none-eabi.sh" "$DL/$(basename "$(lock_get arm-gnu-toolchain-src 4)")" \
        "$ARMTC" "$ARMTC/install" "$JOBS" || die "armtc: the build failed, see the logs in $ARMTC"
}
stage_chips() {
    fetch_one kalico-c5-mcu; fetch_one opencreator-fs
    C=$WORK/chips
    if [ "$OCFS_TC" = own ]; then
        A=$ARMTC/install/bin
        [ -x "$A/arm-none-eabi-gcc" ] || die "chips: build the chips' toolchain first (OCFS_TC=own ./build.sh armtc)"
        tcname="own-$("$A/arm-none-eabi-gcc" -dumpfullversion)"
    else
        f=$DL/arm-gnu-toolchain-13.2.rel1-x86_64-arm-none-eabi.tar.xz
        [ -f "$f" ] || fetch_one arm-gnu-toolchain
        A=$C/toolchain/$ARM_TC/bin
        if [ ! -x "$A/arm-none-eabi-gcc" ]; then
            say "chips: unpacking Arm's toolchain"
            rm -rf "$C/toolchain"; mkdir -p "$C/toolchain"; $NICE tar -xJf "$f" -C "$C/toolchain"
        fi
        tcname=$ARM_TC
    fi
    ver=$(lock_get kalico-c5-mcu 3)
    want=$(git -C "$DL/opencreator-fs" show "$(lock_get opencreator-fs 3):mcu-firmware/VERSION" | tr -d ' \r\n')
    case $ver in
    "$want"*) [ ${#want} -ge 7 ] || die "chips: opencreator-fs names no usable chip version ('$want')" ;;
    *) die "chips: sources.lock pins Kalico $ver for the chips, opencreator-fs's mcu-firmware/VERSION says $want" ;;
    esac
    M=$OUT/seed/mcu
    stamp="$ver $tcname"
    if [ "$(cat "$C/built" 2>/dev/null)" != "$stamp" ] || [ ! -f "$C/live/SHA256SUMS" ]; then
        rm -rf "$C/src" "$C/build" "$C/live" "$C/built"; mkdir -p "$C/build" "$C/live"
        git clone -q --no-tags "file://$DL/kalico-c5-mcu" "$C/src"
        git -C "$C/src" -c advice.detachedHead=false checkout -q "$ver"
        git -C "$C/src" config core.abbrev "${#want}"
        for b in eBoard heaterBoard levelBoard mainBoardGD; do
            say "chips: $b"
            (cd "$C/src" && PATH=$A:$PATH $NICE python3 scripts/build_c5_update.py build --board "$b" \
                --output-dir "$C/build/$b" --jobs "$JOBS") > "$C/build-$b.log" 2>&1 ||
                die "chips: $b did not build or did not pass Kalico's checks, see $C/build-$b.log"
            v=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$C/build/$b/klipper.dict")
            [ "$v" = "$want" ] || die "chips: $b would report version '$v', not '$want'"
            cp "$C/build/$b/$b.hex" "$C/live/$b.hex"
        done
        (cd "$C/live" && sha256sum eBoard.hex heaterBoard.hex levelBoard.hex mainBoardGD.hex > SHA256SUMS)
        echo "$want" > "$C/live/VERSION"
        echo "$stamp" > "$C/built"
    else
        say "chips: already built from the pinned Kalico (remove $C/built to build again)"
    fi
    # nothing of the build machine in the images
    if grep -l -a -F -e "$TOP" -e "${HOME:-$TOP}" "$C/live"/*.hex >/dev/null 2>&1; then die "chips: an image names a build folder"; fi
    rm -rf "$M"; mkdir -p "$M"
    cp "$C/live"/*.hex "$C/live/SHA256SUMS" "$C/live/VERSION" "$M/"
    # for the record: are they, byte for byte, the builds OpenCreator publishes?
    same=0
    for b in eBoard heaterBoard levelBoard mainBoardGD; do
        if git -C "$DL/opencreator-fs" show "$(lock_get opencreator-fs 3):mcu-firmware/$b.hex" | cmp -s - "$M/$b.hex"; then same=$((same + 1)); fi
    done
    say "chips: $M (Kalico $want; $same of 4 images are byte for byte OpenCreator's published builds)"
}

# The screen, the camera streamer and Moonraker's two compiled packages, from source.
stage_stack() {
    user_tc
    S=$OUT/seed/stack; mkdir -p "$S"
    cross=$USER_TC/bin/mips-xburst2-linux-gnu-

    # GrumpyScreen (GPL-3.0): the modding group's fork with its submodules (LVGL, its drivers,
    # libhv, fmt), by its own Makefile. Linked against the printer's glibc, with the C++
    # library inside (the modding group's own build is a static musl one).
    fetch_one grumpyscreen
    git -C "$DL/grumpyscreen" submodule -q update --init --depth 1 2>/dev/null ||
        git -C "$DL/grumpyscreen" submodule -q update --init
    G=$WORK/grumpyscreen; rm -rf "$G"; mkdir -p "$G"
    (cd "$DL/grumpyscreen" && git archive --format=tar HEAD) | tar -xf - -C "$G"
    for m in $(git -C "$DL/grumpyscreen" config -f .gitmodules --get-regexp 'submodule\..*\.path' | cut -d' ' -f2); do
        (cd "$DL/grumpyscreen/$m" && git archive --format=tar HEAD) | tar -xf - -C "$G/$m"
    done
    gver=$(lock_get grumpyscreen 3)
    say "stack: GrumpyScreen $(echo "$gver" | cut -c1-8) (nice, -j$JOBS)"
    # OCFS's own compiler makes position-independent programs by default (Buildroot's
    # hardening), and its static libatomic is not position-independent: GrumpyScreen is linked
    # as an ordinary program, as with Ingenic's compiler
    nopie=; [ "$OCFS_TC" = own ] && nopie=-no-pie
    ( cd "$G" && export CROSS_COMPILE="$cross" GUPPYSCREEN_VERSION="$gver" GUPPYSCREEN_BRANCH=main &&
      $NICE make -s wpaclient && $NICE make -s libhv.a &&
      $NICE make -s -j"$JOBS" LDFLAGS="$nopie"' -Wl,--gc-sections -static-libstdc++ -static-libgcc -lm -L$(DEPS_LIB_DIR) -l:libhv.a -l:libatomic.a -lpthread -l:libwpa_client.a -lstdc++fs'
    ) > "$WORK/grumpyscreen.log" 2>&1 || die "stack: GrumpyScreen failed, see $WORK/grumpyscreen.log"
    mkdir -p "$S/grumpyscreen"
    # (its assertion texts name the toolchain's folder on the build machine: taken out)
    python3 "$TOP/rootfs/scrub-build-paths.py" "$G/build/bin/grumpyscreen" "$S/grumpyscreen/grumpyscreen" "$TOP" "${HOME:-$TOP}" >/dev/null ||
        die "stack: could not clean GrumpyScreen of build paths"
    chmod 755 "$S/grumpyscreen/grumpyscreen"
    echo "$gver" > "$S/grumpyscreen/COMMIT"

    # ustreamer (GPL-3.0): the modding group's creator5 branch, by its own c5/build.sh
    # (static, with libevent and libjpeg, which it fetches and checks itself).
    fetch_one ustreamer-c5
    U=$WORK/ustreamer; rm -rf "$U/src"; mkdir -p "$U/src" "$U/build"
    (cd "$DL/ustreamer-c5" && git archive --format=tar HEAD) | tar -xf - -C "$U/src"
    sed -i "s/-j8/-j$JOBS/g" "$U/src/c5/build.sh"
    say "stack: ustreamer $(lock_get ustreamer-c5 3 | cut -c1-8)"
    ( cd "$U/src/c5" && INGENIC_TOOLCHAIN=$USER_TC WORK=$U/build \
        $NICE bash ./build.sh ) > "$WORK/ustreamer.log" 2>&1 || die "stack: ustreamer failed, see $WORK/ustreamer.log"
    mkdir -p "$S/ustreamer"
    cp "$U/src/c5/dist/ustreamer" "$S/ustreamer/ustreamer"
    lock_get ustreamer-c5 3 > "$S/ustreamer/COMMIT"

    # Moonraker's Pillow and streaming-form-data for python-hf, cross-built the way
    # build-python-13's wheels.sh does it (the build machine's Python 3.13 told it is the
    # target), from pinned files. They go where OpenCreator's installer looks for them.
    P=$PYDIR
    [ -x "$P/cache/hostpy/bin/python3.13" ] && [ -f "$S/python-hf-c5-release.zip" ] || die "stack: build python first (./build.sh python)"
    B=$WORK/wheels; rm -rf "$B"; mkdir -p "$B/tools" "$B/stage" "$B/xsys" "$B/out" "$B/none"
    for n in pypi-pip pypi-setuptools pypi-wheel pypi-pybind11 pypi-cython pillow streaming-form-data; do fetch_one "$n"; done
    for n in pypi-pip pypi-setuptools pypi-wheel pypi-pybind11 pypi-cython; do
        python3 -m zipfile -e "$DL/$(basename "$(lock_get "$n" 4)")" "$B/tools"
    done
    tar -xzf "$P/src/out/python-hf-c5.tar.gz" -C "$B/stage"
    PH=$B/stage/python-hf
    cfg=$(ls "$PH"/lib/python3.13/_sysconfigdata__*.py | head -n 1)
    sed "s#/usr/data/python-hf#$PH#g" "$cfg" > "$B/xsys/$(basename "$cfg")"
    for n in pillow streaming-form-data; do
        sd=$DL/$(basename "$(lock_get "$n" 4)")
        say "stack: wheel of $(basename "$sd")"
        env _PYTHON_HOST_PLATFORM=linux-mips _PYTHON_SYSCONFIGDATA_NAME="$(basename "$cfg" .py)" \
            PYTHONPATH="$B/xsys:$B/tools" CC="${cross}gcc -march=xburst2" AR="${cross}ar" \
            LDSHARED="${cross}gcc -shared -fPIC -L$PH/lib -Wl,-rpath,/usr/data/python-hf/lib" \
            CFLAGS="-O2 -I$PH/include -ffile-prefix-map=$WORK=/ocfs-build" LDFLAGS="-L$PH/lib" SKIP_CYTHON=1 \
            PKG_CONFIG_LIBDIR="$B/none" PKG_CONFIG_PATH= \
            $NICE "$P/cache/hostpy/bin/python3.13" -m pip wheel -q --no-deps --no-build-isolation --no-cache-dir --no-index \
            -w "$B/out" -C platform-guessing=disable -C xcb=disable "$sd" > "$B/$n.log" 2>&1 ||
            die "stack: the wheel of $n failed, see $B/$n.log"
    done
    python3 "$TOP/rootfs/strip-comment.py" "${cross}objcopy" "$S/grumpyscreen/grumpyscreen" "$S/ustreamer/ustreamer" "$B"/out/*.whl >/dev/null ||
        die "stack: could not take .comment out of the programs"
    for whl in "$B"/out/*.whl; do
        rm -rf "$B/check"; mkdir -p "$B/check"; python3 -m zipfile -e "$whl" "$B/check"
        for so in $(find "$B/check" -name '*.so'); do
            "${cross}readelf" -A "$so" | grep -q 'Hard float' || die "stack: not hard-float: $so"
            case $so in *.cpython-313-mipsel-linux-gnu.so) ;; *) die "stack: wrong ABI suffix: $so" ;; esac
        done
    done
    W=$OUT/seed/installer/soc/wheels
    [ -d "$OUT/seed/installer" ] || stage_firstboot
    rm -rf "$W"; mkdir -p "$W"; cp "$B"/out/*.whl "$W/"
    say "stack: $(ls "$S/grumpyscreen/grumpyscreen" "$S/ustreamer/ustreamer" "$W"/*.whl | tr '\n' ' ')"
}
# ---- first boot's seed (phase 4) ----
# What first boot needs from pinned sources besides OCFS's own files and the stack's seed,
# put into out/seed/ for the rootfs stage to copy to /usr/share/ocfs/seed/: OpenCreator's
# installer steps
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
    # the chips are flashed by OCFS itself (firstboot/steps/mcu.sh) with the clean-room
    # flashers and the images of the stage `chips`, never by the installer's step for
    # FlashForge's update packages (which is not used, and goes)
    rm -f "$S/installer/common/flash-mcu-firmware.sh" "$S/installer/installers"/*/95-flash-mcu-firmware.sh
    # FlashForge's boot picture (the installer keeps it for its "back to stock"), and tunneled
    # mode, which OCFS does not set up
    rm -f "$S/installer/common/stock-logo.jpeg"
    rm -rf "$S/installer/tunnel" "$S/installer/installers/tunnel"
    git -C "$DL/opencreator-installer" rev-parse HEAD > "$S/installer/COMMIT"
    # Moonraker's two compiled packages, where the stage `stack` has built them already
    # (it puts them here itself when it runs after this stage)
    if ls "$WORK/wheels/out"/*.whl >/dev/null 2>&1; then
        mkdir -p "$S/installer/soc/wheels"; cp "$WORK/wheels/out"/*.whl "$S/installer/soc/wheels/"
    fi
    # nothing binary may be left: the seed is scripts and pictures only
    bad=$(find "$S/installer" -type f \( -name '*.bin' -o -name '*.whl' -o -name '*_mips' -o -name '*.ko' \) ! -path "$S/installer/soc/wheels/*" | head -n 3)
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
    [ -f "$OUT/u-boot-with-spl.bin" ] || say "package: no SPL built (./build.sh boot): only the keep-spl packages are written"
    # one package per model, the same system in each: the model is written into the
    # package (ota.bin, after the boot flag), and first boot sets the printer up as that
    # model (docs/plan.md Q1)
    for model in Creator5 Creator5Pro; do
        name=OCFS-$(echo "$model" | tr 'A-Z' 'a-z')-$VERSION
        # the same system for a printer that keeps the SPL it has (boot/spl/README.md)
        python3 "$TOP/ingenic/pack.py" pack --model "$model" --out "$OUT/$name-keep-spl.ingenic" --keep-boot "$@"
        if [ -f "$OUT/u-boot-with-spl.bin" ]; then
            python3 "$TOP/ingenic/pack.py" pack --model "$model" --out "$OUT/$name.ingenic" "$@" --spl "$OUT/u-boot-with-spl.bin"
        else
            rm -f "$OUT/$name.ingenic"
        fi
    done
}

case "${1:-}" in
--list)
    for s in $STAGES; do
        printf '%-10s %s\n' "$s" works
    done
    exit 0 ;;
-h|--help) sed -n '2,43p' "$0"; exit 0 ;;
esac

run="$*"
[ -n "$run" ] || run=$STAGES
for s in $run; do
    case " $STAGES " in *" $s "*) ;; *) die "unknown stage $s (see --list)" ;; esac
    say "== $s"
    "stage_$s"
done
