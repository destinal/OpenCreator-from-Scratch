#!/bin/sh
# SPDX-License-Identifier: MIT
# OCFS first boot. Run by the root file system's S10firstboot, after usershare (/usr/prog)
# is mounted and before the early hook (S11) runs anything from it, whenever usershare was
# not set up by this OCFS version (/usr/prog/.ocfs-firstboot).
#
# It makes /usr/prog OCFS's own and keeps the printer's user data (docs/plan.md Q12):
#
#   1. guard     what FlashForge's firmware keeps on usershare is moved into
#                /usr/prog/before-ocfs/ (never deleted, never run): its kernel modules above
#                all, which lock up OCFS's kernel (docs/flashforge-modules.md), its programs
#                and libraries, its /etc
#   2. etc       /usr/prog/etc made from this root file system's /etc, or merged with it
#                after an OCFS update (files the user changed are kept), and bound on /etc
#   3. usershare the clean-room parts from the seed (CR2: modules, flashers, OpenCreator's
#                early hook and launcher, CR1's start-up script with the printer's model),
#                nginx's folder
#   4. userdata  CR3's default calibration files where the printer has none
#   5. stack     where userdata has no OpenCreator yet: its file tree and its Kalico are
#                fetched from their repositories once the printer has a network (in the
#                background, firstboot/steps/fetch.sh; the printer then restarts), and the
#                next boot runs OpenCreator's own install steps (firstboot/steps/install.sh);
#                what
#                does need one (Moonraker, the web interface, Entware) follows in the
#                background once the printer has a network (firstboot/steps/network.sh)
#   6. settle    what a kept OpenCreator install needs for OCFS: the camera streamer, and
#                what its installer had written into the old /etc (by the installer's own
#                step)
#
# Every step can run again. A step that fails is reported and the boot goes on: the
# printer still reaches a login prompt, and the next boot tries again (the stamp is only
# written when every step worked).
#
# OCFS_ROOT (empty on the printer) prefixes every path; the host tests use it.
set -u

R=${OCFS_ROOT:-}
PROG=$R/usr/prog
DATA=$R/usr/data
SHARE=${OCFS_SHARE:-$R/usr/share/ocfs}
SEED=$SHARE/seed
STAMP=$PROG/.ocfs-firstboot
GUARDED=$PROG/.ocfs-guarded
ETC_SUMS=$PROG/.ocfs-etc.md5
ASIDE=$PROG/before-ocfs
OC=$DATA/opencreator
VERSION=$(cat "$R/etc/ocfs-version" 2>/dev/null || echo unknown)
LOG=$DATA/ocfs/firstboot.log
failed=
waiting=

say() {
    echo "ocfs first boot: $*"
    [ -d "$DATA/ocfs" ] && echo "$(date '+%F %T') $*" >> "$LOG"
    return 0
}
fail() { say "FAILED: $*"; failed="$failed ${step:-?}"; }

mounted() {  # MOUNTPOINT
    while read -r _dev mnt _rest; do
        [ "$mnt" = "$1" ] && return 0
    done < "$R/proc/mounts"
    return 1
}

aside() {  # PATH under /usr/prog: moved to before-ocfs/ under the same name
    [ -e "$PROG/$1" ] || [ -L "$PROG/$1" ] || return 0
    dest=$ASIDE/$1
    mkdir -p "$(dirname "$dest")"
    n=1
    while [ -e "$dest" ] || [ -L "$dest" ]; do dest=$ASIDE/$1.$n; n=$((n + 1)); done
    mv "$PROG/$1" "$dest" && say "moved aside: /usr/prog/$1" || fail "cannot move /usr/prog/$1 aside"
}

# ---- 1. guard -----------------------------------------------------------------------------
# What FlashForge's firmware keeps on usershare (docs/inventory.md, section 4), by name.
# These go aside; OCFS puts its own PROGRAM, module, modules, etc and nginx in their place.
# Names not listed stay where they are: OpenCreator's own installs (Moonraker and its
# environment, the tunnel bridge, the Legacy scripts), the user's Wi-Fi networks, and
# whatever else the user put there. app_startup.sh stays until CR1's installer has read
# the model from it (a copy goes aside).
FF_NAMES="PROGRAM module modules etc nginx klipper Python-3.8.2 openssl-1.0.2d libffi-3.4.4
libsodium libzip-1.10.1 curl-7.55.1 ffmpeg-402 ffmpeg-4.0.2 x264 opencv-4.2 tslib-1.12 nim
bin mjpg-streamer libmcu-bare.bin main2.jpg start.img manifest.xml (dev).tmpl
wifi/bin wifi/rtl_hostapd_2G.conf wifi/udhcpd.conf"

guard() {
    step=guard
    if [ -f "$STAMP" ]; then
        say "usershare was set up by OCFS $(cat "$STAMP"): nothing to move aside"
    elif [ -f "$GUARDED" ]; then
        # a first boot that is waiting for the fetch has done this already: what is on
        # usershare under these names now is OCFS's own
        say "usershare was cleared by OCFS at an earlier start: nothing to move aside"
    else
        for name in $FF_NAMES; do aside "$name"; done
        # FlashForge's Moonraker: OpenCreator's installer would delete it when it installs
        # its own. On a printer without OpenCreator it goes aside with the rest; with
        # OpenCreator, /usr/prog/moonraker is OpenCreator's and stays.
        [ -x "$DATA/python-hf/bin/python3.13" ] || aside moonraker
        if [ -f "$PROG/app_startup.sh" ]; then
            mkdir -p "$ASIDE"
            cp -p "$PROG/app_startup.sh" "$ASIDE/app_startup.sh" 2>/dev/null
        fi
        # FlashForge's boot picture goes; OpenCreator's or the user's own stays
        if [ -f "$PROG/logo.jpeg" ] && [ -f "$OC/logo.jpeg.stock" ] &&
            cmp -s "$PROG/logo.jpeg" "$OC/logo.jpeg.stock"; then
            aside logo.jpeg
        fi
        : > "$GUARDED"
    fi
    # Whatever the stamp says: no kernel module on usershare but OCFS's three, and no panel
    # script. These are checked at every run because loading one locks the kernel up.
    for m in "$PROG"/modules/* "$PROG"/module/*; do
        [ -e "$m" ] || continue
        case ${m#"$PROG"/} in
        modules/soc_mcu.ko|modules/8821cu.ko|modules/gt9xx_touch.ko|module/driver.sh) ;;
        *) aside "${m#"$PROG"/}" ;;
        esac
    done
    for m in soc_mcu.ko 8821cu.ko gt9xx_touch.ko; do
        f=$PROG/modules/$m
        [ -f "$f" ] || continue
        cmp -s "$f" "$SEED/usershare/modules/$m" || aside "modules/$m"
    done
}

# ---- 2. /etc ------------------------------------------------------------------------------
# /usr/prog/etc is the printer's writable /etc (CR1 binds it). A new one is a copy of this
# root file system's /etc. After an OCFS update the root file system's files replace the
# copies the user did not change (compared with the checksums kept when they were copied);
# changed files and the user's own files stay. The account files are never replaced once
# they exist, and never compared.
etc_files() { (cd "$1" && find . \( -type f -o -type l \) | sed 's#^\./##' | sort); }
sum_of() { if [ -L "$1" ]; then echo "link:$(readlink "$1")"; else md5sum < "$1" | cut -d' ' -f1; fi; }
account_file() { case $1 in passwd|passwd-|shadow|shadow-|group|group-|gshadow|gshadow-) return 0 ;; esac; return 1; }

etc_setup() {
    step=etc
    if mounted /etc; then
        say "/etc is already bound: left as it is"
        return 0
    fi
    if [ ! -d "$PROG/etc" ]; then
        say "making /usr/prog/etc from this root file system's /etc"
        rm -rf "$PROG/etc.new"
        cp -a "$R/etc" "$PROG/etc.new" && sync && mv "$PROG/etc.new" "$PROG/etc" ||
            { fail "cannot copy /etc to /usr/prog/etc"; rm -rf "$PROG/etc.new"; return 1; }
        etc_files "$R/etc" | while IFS= read -r f; do
            account_file "$f" || echo "$(sum_of "$R/etc/$f")  $f"
        done > "$ETC_SUMS"
    elif [ -f "$ETC_SUMS" ]; then
        new=0; kept=0
        etc_files "$R/etc" > "$PROG/.ocfs-etc.list"
        : > "$ETC_SUMS.new"
        while IFS= read -r f; do
            account_file "$f" && { [ -e "$PROG/etc/$f" ] || cp -a "$R/etc/$f" "$PROG/etc/$f"; continue; }
            want=$(sum_of "$R/etc/$f")
            echo "$want  $f" >> "$ETC_SUMS.new"
            if [ -e "$PROG/etc/$f" ] || [ -L "$PROG/etc/$f" ]; then
                have=$(sum_of "$PROG/etc/$f")
                [ "$have" = "$want" ] && continue
                # changed by the user since OCFS copied it: kept
                grep -qxF "$have  $f" "$ETC_SUMS" || { kept=$((kept + 1)); continue; }
            fi
            mkdir -p "$(dirname "$PROG/etc/$f")"
            rm -f "$PROG/etc/$f.ocfs-new"
            cp -a "$R/etc/$f" "$PROG/etc/$f.ocfs-new" && mv "$PROG/etc/$f.ocfs-new" "$PROG/etc/$f" &&
                new=$((new + 1))
        done < "$PROG/.ocfs-etc.list"
        mv "$ETC_SUMS.new" "$ETC_SUMS"; rm -f "$PROG/.ocfs-etc.list"
        say "/usr/prog/etc merged with this root file system's /etc: $new files taken, $kept changed files kept"
    else
        say "/usr/prog/etc has no OCFS checksums: left as it is"
    fi
    sync
    mount -o bind "$PROG/etc" "$R/etc" || fail "cannot bind /usr/prog/etc on /etc"
}

# ---- 3. usershare -------------------------------------------------------------------------
# The touch driver, for the model question: loaded with the parameters OpenCreator's
# driver.sh gives it (opencreator-fs, firmware/driver.sh: the bus, the reset and interrupt
# pins, the ranges), so that the question sees the touches GrumpyScreen sees later, and so
# that driver.sh's own insmod later in this boot finds the module loaded the same way.
load_touch() {
    grep -q '^gt9xx_touch ' /proc/modules 2>/dev/null && return 0
    insmod "$SEED/usershare/modules/gt9xx_touch.ko" gtp_i2c_bus_num=0 \
        gtp_x_coords_min=0 gtp_y_coords_min=0 gtp_x_coords_max=800 gtp_y_coords_max=480 \
        gtp_x_coords_flip=0 gtp_y_coords_flip=0 gtp_x_y_coords_exchange=0 gtp_version=0x4 \
        gtp_regulator_name=-1 gtp_power_on_gpio=-1 gtp_reset_gpio=PC08 gtp_irq_gpio=PC07 \
        gtp_max_touch_number=2 2>/dev/null
}

usershare() {
    step=usershare
    # nginx: OpenCreator starts /usr/prog/nginx/sbin/nginx with /usr/prog/nginx as its prefix
    N=$PROG/nginx
    mkdir -p "$N/sbin" "$N/conf" "$N/logs" "$N/html"
    ln -snf /usr/sbin/nginx "$N/sbin/nginx"
    cp "$SEED/usershare/nginx/conf/nginx.conf" "$N/conf/nginx.conf.ocfs-new" &&
        mv "$N/conf/nginx.conf.ocfs-new" "$N/conf/nginx.conf" || fail "cannot write nginx.conf"
    cp "$R/etc/nginx/mime.types" "$N/conf/mime.types" 2>/dev/null ||
        fail "this root file system has no /etc/nginx/mime.types"

    # OpenCreator's camera start-up changes into this folder before it starts any streamer,
    # ustreamer too (startup/scripts/30-camera.sh): an empty one is enough
    mkdir -p "$PROG/mjpg-streamer"

    if [ ! -f "$OC/firmware/firmwareExe" ] || [ ! -f "$OC/firmware/driver.sh" ]; then
        say "no OpenCreator on userdata yet: its launcher goes onto usershare after the install"
        return 0
    fi
    # a printer whose model is not known yet is asked on the touchscreen by CR1's installer
    # (cleanroom/QUESTIONS.md Q1): the touch driver is not loaded this early, so load it
    if ! grep -q '^[[:space:]]*MACHINE=Creator5' "$PROG/app_startup.sh" 2>/dev/null &&
        [ ! -s "$DATA/ocfs-machine" ]; then
        say "the printer's model is not known: it is asked on the touchscreen"
        load_touch
    fi
    out=$(sh "$SEED/usershare-setup.sh" "$SEED" "$OC" 2>&1) || fail "usershare-setup.sh: $out"
    say "$(echo "$out" | tail -n 3 | tr '\n' ' ')"
}

# ---- 4. userdata --------------------------------------------------------------------------
userdata() {
    step=userdata
    out=$(sh "$SEED/firmwareres-defaults.sh" 2>&1) || fail "firmwareres-defaults.sh: $out"
    [ -z "$out" ] || say "$(echo "$out" | tr '\n' ' ')"
}

# ---- 5. the stack -------------------------------------------------------------------------
# OpenCreator's own install steps for a printer that has no OpenCreator on userdata. They
# are separate files so that each can be run again by hand; a missing steps folder (a root
# file system built without the stack's seed) is said, and the boot goes on.
stack() {
    step=stack
    if [ -f "$OC/firmware/firmwareExe" ] && [ -x "$DATA/python-hf/bin/python3.13" ] &&
        [ -d "$OC/klipper/klipper/klippy" ]; then
        say "OpenCreator is installed on userdata: kept"
        return 0
    fi
    if [ ! -f "$SHARE/firstboot/steps/install.sh" ] || [ ! -d "$SEED/stack" ]; then
        fail "userdata has no OpenCreator, and this root file system has no install steps or no seed for them (firstboot/steps, seed/stack)"
        return 1
    fi
    # The model, where nothing on the printer says it (an erased printer): asked now, on the
    # touchscreen, before the minutes of installing, and kept where CR1's installer looks
    if [ -z "$R" ] && ! grep -q '^[[:space:]]*MACHINE=Creator5' "$PROG/app_startup.sh" 2>/dev/null &&
        [ ! -s "$DATA/ocfs-machine" ]; then
        say "the printer's model is not known: it is asked on the touchscreen"
        load_touch
        m=$(ocfs-ask-model 2>/dev/console)   # its page lines ("ocfs-ask-model: offering ...") go to the console
        case $m in
        Creator5|Creator5Pro) echo "$m" > "$DATA/ocfs-machine" && say "model $m chosen on the touchscreen" ;;
        *) say "the touchscreen gave no model: it is asked again after the install" ;;
        esac
    fi
    # OpenCreator's file tree and its Kalico are not in the package (docs/plan.md Q55): the
    # fetch step gets them once the printer has a network, and restarts the printer
    if [ -z "$R" ] && ! cmp -s "$SEED/stack/pins" "$DATA/ocfs/fetch/complete"; then
        : > "$DATA/ocfs/stack-fetch.pending"
        say "OpenCreator is fetched once the printer has a network (a USB Ethernet adapter, or a USB stick with the file ocfs-wifi.txt); then the printer restarts and installs it"
        waiting=1
        return 0
    fi
    say "installing OpenCreator from the fetched commits (a few minutes; no network needed)"
    sh "$SHARE/firstboot/steps/install.sh" || { fail "the OpenCreator install did not finish"; return 1; }
    usershare
}

# ---- 6. settle ----------------------------------------------------------------------------
settle() {
    step=settle
    # the camera: OCFS has no mjpg-streamer (plan Q6). A camera.conf that chooses it is
    # switched to ustreamer; the file's other lines stay, and a copy of the old file is kept.
    C=$OC/klipper/config/camera.conf
    if [ -f "$C" ] && [ ! -x "$PROG/mjpg-streamer/mjpg_streamer" ] &&
        grep -q '^[[:space:]]*streamer[[:space:]]*[:=][[:space:]]*mjpg_streamer' "$C"; then
        cp -p "$C" "$C.before-ocfs" &&
            sed 's/^\([[:space:]]*streamer[[:space:]]*[:=][[:space:]]*\)mjpg_streamer/\1ustreamer/' "$C.before-ocfs" > "$C.ocfs-new" &&
            mv "$C.ocfs-new" "$C" && say "camera.conf: streamer set to ustreamer (the old file is camera.conf.before-ocfs)" ||
            fail "cannot change camera.conf"
    fi
    # What OpenCreator's installer wrote into the old /etc, written into the new one by the
    # installer's own steps (the pinned touchscreen-installer, in the seed as it is): the
    # root login it sets up on every OpenCreator printer (docs/plan.md, "Root login": OCFS
    # writes none itself), and Entware's folders on the login shell's PATH.
    if mounted /etc || [ -n "$R" ]; then
        I=$SEED/installer/common
        if [ -f "$I/enable-root.sh" ]; then
            out=$(OC_DEMO_ROOT=$R sh "$I/enable-root.sh" 2>&1) || fail "OpenCreator's enable-root.sh: $out"
            say "OpenCreator's enable-root.sh: $(echo "$out" | sed 's/^STAGE //;s/, password.*//' | tail -n 1)"
        else
            say "this root file system has no OpenCreator installer steps: no root login was set up"
        fi
        grep -q '/opt/bin' "$R/etc/profile" 2>/dev/null ||
            echo 'export PATH=/opt/bin:/opt/sbin:$PATH' >> "$R/etc/profile"
    fi
}

mkdir -p "$DATA/ocfs" 2>/dev/null
say "OCFS $VERSION: setting up usershare (was: $(cat "$STAMP" 2>/dev/null || echo 'not set up by OCFS'))"
guard
etc_setup
usershare
# the chips, as early as the flashers are in place and before the long install (steps/mcu.sh)
[ -n "$R" ] || [ ! -f "$SHARE/firstboot/steps/mcu.sh" ] || sh "$SHARE/firstboot/steps/mcu.sh" early
userdata
stack
[ -n "$waiting" ] || settle
if [ -n "$waiting" ] && [ -z "$failed" ]; then
    sync
    say "waiting for the fetch: it goes on at the next start"
elif [ -z "$failed" ]; then
    echo "$VERSION" > "$STAMP.new" && mv "$STAMP.new" "$STAMP"
    sync
    say "done"
else
    sync
    say "not finished (failed:$failed): it runs again at the next boot"
fi
# /etc was bound for the steps above only: CR1's start-up script binds it at the end of
# every boot, as on any OpenCreator printer, and OpenCreator's early hook waits for that
mounted /etc && umount "$R/etc"
[ ! -d "$ASIDE" ] || say "files that were on usershare before OCFS are in /usr/prog/before-ocfs (not used; delete the folder to free its space)"
exit 0
