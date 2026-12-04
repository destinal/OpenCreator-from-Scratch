#!/bin/sh
# SPDX-License-Identifier: MIT
# OCFS first boot: fill /usr/prog (usershare) as OpenCreator expects it (clean-room part CR2,
# cleanroom/CR2-usershare.md). Safe to run again: it rewrites OCFS's own files and keeps the
# user's (Wi-Fi networks, the model).
#
#   usershare-setup.sh SEED [OPENCREATOR]
#
# SEED is OCFS's seed in the root file system (/usr/share/ocfs/seed), as the rootfs stage
# installs it:
#   app_startup.sh.in, install-app-startup.sh              CR1 (template; model installer)
#   usershare/modules/soc_mcu.ko 8821cu.ko gt9xx_touch.ko   the modules (build.sh modules)
#   usershare/PROGRAM/control/0.0.1/IAPCommand ISPCommand   CR4, CR5
#   usershare/logo.jpeg                                     OCFS's boot picture (optional)
# OPENCREATOR is OpenCreator's tree (default /usr/data/opencreator): its firmware/driver.sh and
# firmware/firmwareExe go where OpenCreator's installer puts them.
#
# Not done here (other first-boot steps): /usr/prog/etc (CR1 makes it at boot), Moonraker,
# nginx, the camera streamer. OCFS_ROOT (empty on the printer) prefixes every path.
set -u

R=${OCFS_ROOT:-}
PROG=$R/usr/prog
SEED=${1:?usage: usershare-setup.sh SEED [OPENCREATOR]}
OC=${2:-$R/usr/data/opencreator}
CONTROL_VERSION=0.0.1

say() { echo "usershare-setup: $*"; }
die() { echo "usershare-setup: error: $*" >&2; exit 1; }

put() {  # SRC DEST MODE: copy through a temporary file, then rename
    [ -f "$1" ] || die "missing $1"
    mkdir -p "$(dirname "$2")"
    cp "$1" "$2.tmp.$$" && chmod "$3" "$2.tmp.$$" && mv "$2.tmp.$$" "$2" || die "cannot write $2"
}

# the modules CR1 and driver.sh load
for m in soc_mcu.ko 8821cu.ko gt9xx_touch.ko; do
    put "$SEED/usershare/modules/$m" "$PROG/modules/$m" 0644
done

# the board flashers, in a folder named as a version (callers glob [0-9]*)
for t in IAPCommand ISPCommand; do
    put "$SEED/usershare/PROGRAM/control/$CONTROL_VERSION/$t" "$PROG/PROGRAM/control/$CONTROL_VERSION/$t" 0755
done

# OpenCreator's early hook and start-up program
put "$OC/firmware/driver.sh" "$PROG/module/driver.sh" 0755
put "$OC/firmware/firmwareExe" "$PROG/PROGRAM/software/firmwareExe" 0755
FW=$PROG/PROGRAM/software/firmwareExe
[ "$(head -c 4 "$FW" | tail -c 3)" != ELF ] || die "firmwareExe is an ELF program"
grep -q opencreator.boot "$FW" || die "firmwareExe has no opencreator.boot lock"

# Wi-Fi: an empty configuration the first time; the user's networks are kept after that
WPA=$PROG/wifi/wpa_supplicant.conf
if [ ! -s "$WPA" ]; then
    mkdir -p "$PROG/wifi"
    printf 'ctrl_interface=/var/run/wpa_supplicant\nupdate_config=1\n' > "$WPA.tmp.$$" &&
        chmod 0644 "$WPA.tmp.$$" && mv "$WPA.tmp.$$" "$WPA" || die "cannot write $WPA"
fi

# the boot picture
[ -f "$SEED/usershare/logo.jpeg" ] && put "$SEED/usershare/logo.jpeg" "$PROG/logo.jpeg" 0644

# the start-up script with the printer's model (keeps an existing MACHINE= line)
sh "$SEED/install-app-startup.sh" "$SEED/app_startup.sh.in" || die "app_startup.sh not written"

# everything OCFS put here belongs to root (skipped when not run as root: the tests)
if [ "$(id -u)" = 0 ]; then
    chown -R 0:0 "$PROG/modules" "$PROG/PROGRAM" "$PROG/module" "$PROG/wifi" "$PROG/app_startup.sh"
    [ -f "$PROG/logo.jpeg" ] && chown 0:0 "$PROG/logo.jpeg"
fi
sync
say "done"
