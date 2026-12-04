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
#              fragments and patches (GPL-2.0, boot/kernel/), ieee754=relaxed built in
#              -> out/xImage
#   modules    soc_mcu.ko (CR6), 8821cu.ko (morrownr, power_on=<pin>), gt9xx_touch.ko (SDK)
#   rootfs     Buildroot (Ingenic's 2023.08.3 from the SDK) to OpenCreator's layout, init
#              scripts of our own (rootfs/) -> out/rootfs.squashfs
#   python     python-hf for the c5 target with build-python-13 -> out/python-hf-c5.tar.gz
#   kalico     Kalico host tree (klippy) and the four chips' firmware (eBoard, heaterBoard,
#              levelBoard, mainBoardGD) at the pinned commit
#   stack      Moonraker, Fluidd, Mainsail, nginx, ustreamer, mjpg-streamer, GrumpyScreen
#   firstboot  the first-boot seed (firstboot/ + the stack + python-hf + clean-room parts)
#              packed into the rootfs at /usr/share/ocfs/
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
    [ -x "$T/mips-xburst2-linux-toolchain-r6.0.0/bin/mips-linux-gnu-gcc" ] && { say "toolchain: present"; return; }
    mkdir -p "$T"; $NICE tar -xjf "$f" -C "$T"
    say "toolchain: $T"
}

todo() { say "$1: not written yet (phase 2) - $2"; return 0; }

stage_boot()      { todo boot "Ingenic SDK v5.0 u-boot, config x2600e_base_ota_xImage_msc0, partitions.tab from ingenic/creator5-layout.json, loglevel/console/mem arguments as the printer's SPL"; }
stage_kernel()    { todo kernel "SDK v5.0 kernel-5.10, x2600_module_base_linux_mmc0_defconfig + c5-kernel-test config/*.fragment + boot/kernel/patches, CMDLINE ieee754=relaxed, IKCONFIG_PROC, the board DT (CR7)"; }
stage_modules()   { todo modules "soc_mcu.ko (CR6), 8821cu.ko (morrownr + power_on param), gt9xx_touch.ko (SDK module_drivers)"; }
stage_rootfs()    { todo rootfs "Buildroot 2023.08.3 (SDK) with rootfs/ defconfig and overlay: busybox init, S09/S11/S21/S99 hooks, mount_mmc_ext4 equivalent, wpa_supplicant, dropbear, e2fsprogs, glibc 2.33 compatible with python-hf"; }
stage_python()    { todo python "build-python-13 ./build.sh c5 with KALICO_REF from sources.lock"; }
stage_kalico()    { todo kalico "Kalico klippy at the pinned commit; chip builds (OpenCreator's mcu-firmware configs)"; }
stage_stack()     { todo stack "Moonraker checkout + venv recipe, Fluidd/Mainsail release zips, nginx, ustreamer (creator5 branch), mjpg-streamer, GrumpyScreen"; }
stage_firstboot() { todo firstboot "firstboot/: format check, usershare per CR2, userdata, CR3 defaults, OpenCreator install steps (Entware as OpenCreator fetches it, no devmem), seed archive"; }

stage_package() {
    mkdir -p "$OUT"
    if [ ! -f "$OUT/xImage" ] || [ ! -f "$OUT/rootfs.squashfs" ]; then
        say "package: no kernel/rootfs built yet: writing the phase-1 placeholder package"
        sh "$TOP/ingenic/make-placeholder.sh" "$OUT/placeholder" "${OPENCREATOR_FS:-$DL/opencreator-fs}"
        return
    fi
    set -- --image "xImage=$OUT/xImage" --image "rootfs.squashfs=$OUT/rootfs.squashfs"
    [ -f "$OUT/u-boot-with-spl.bin" ] && set -- "$@" --spl "$OUT/u-boot-with-spl.bin"
    python3 "$TOP/ingenic/pack.py" pack --out "$OUT/OCFS-creator5-$VERSION.ingenic" "$@"
}

case "${1:-}" in
--list)
    for s in $STAGES; do
        case $s in fetch|toolchain|package) st=works ;; *) st="not yet" ;; esac
        printf '%-10s %s\n' "$s" "$st"
    done
    exit 0 ;;
-h|--help) sed -n '2,32p' "$0"; exit 0 ;;
esac

run="$*"
[ -n "$run" ] || run=$STAGES
for s in $run; do
    case " $STAGES " in *" $s "*) ;; *) die "unknown stage $s (see --list)" ;; esac
    say "== $s"
    "stage_$s"
done
