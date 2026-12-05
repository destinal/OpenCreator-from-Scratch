#!/bin/sh
# SPDX-License-Identifier: MIT
# CR2 on the target (BusyBox ash): /usr/prog as OpenCreator's own scripts look for it.
# One line a vector; exit 0 only when all pass. Reads only, except that a module not loaded
# yet is loaded with CR1's parameters (what the boot does anyway).
#
#   v1-not-elf      firmwareExe's bytes 2-4 are not ELF (driver.sh's check)
#   v2-boot-lock    firmwareExe contains opencreator.boot (driver.sh's check)
#   v3-control      oc-mcu-flash's lookup (ls -d control/[0-9]* | sort | tail -n 1) and
#                   CR2's (sort -V) find a folder with executable IAPCommand and ISPCommand,
#                   and both programs are OCFS's (they print their usage on -h)
#   v4-modules      each of soc_mcu, 8821cu, gt9xx_touch is loaded, or insmod with CR1's
#                   parameters succeeds
#   v5-etc          /etc is a bind mount of /usr/prog/etc
#   oc-machine      OpenCreator's MACHINE= readers (10-klipper.sh's sed, the updater's regex as
#                   an equivalent grep) agree on Creator5 or Creator5Pro
#   oc-driver       driver.sh is in /usr/prog/module and executable (rootfs S11 runs it)
#   oc-wifi         wifi/wpa_supplicant.conf exists with ctrl_interface (firmwareExe's file)
#   modes           OCFS's files are root-owned; scripts and programs 0755, data 0644.
#                   wifi/wpa_supplicant.conf is the user's once it is kept (GrumpyScreen's
#                   Wi-Fi page rewrites it): it keeps the mode it has, 0644 as the set-up
#                   makes it or 0600 as a file with a Wi-Fi password should be (main's ruling,
#                   2026-12-04; QUESTIONS.md Q13)

P=/usr/prog
FW=$P/PROGRAM/software/firmwareExe
fails=0
result() { if [ "$2" = 0 ]; then echo "PASS $1${3:+: $3}"; else echo "FAIL $1${3:+: $3}"; fails=$((fails + 1)); fi; }

[ -f "$FW" ] && [ "$(head -c 4 "$FW" | tail -c 3)" != ELF ]; result v1-not-elf $?
grep -q opencreator.boot "$FW" 2>/dev/null; result v2-boot-lock $?

c1=$(ls -d $P/PROGRAM/control/[0-9]* 2>/dev/null | sort | tail -n 1)
c2=$(ls -d $P/PROGRAM/control/[0-9]* 2>/dev/null | sort -V 2>/dev/null | tail -n 1)
ok=1
if [ -n "$c1" ] && [ "$c1" = "$c2" ] && [ -x "$c1/IAPCommand" ] && [ -x "$c1/ISPCommand" ]; then
    "$c1/IAPCommand" -h 2>&1 | grep -q "usage: IAPCommand" &&
        "$c1/ISPCommand" -h 2>&1 | grep -q "usage: ISPCommand" && ok=0
fi
result v3-control $ok "$c1"

detail=
ok=0
for spec in "soc_mcu soc_mcu.ko enable_jtag_debug=1" "8821cu 8821cu.ko power_on=PB07" \
    "gt9xx_touch gt9xx_touch.ko gtp_i2c_bus_num=0 gtp_x_coords_min=0 gtp_y_coords_min=0 gtp_x_coords_max=800 gtp_y_coords_max=480 gtp_x_coords_flip=0 gtp_y_coords_flip=0 gtp_x_y_coords_exchange=0 gtp_version=0x4 gtp_regulator_name=-1 gtp_power_on_gpio=-1 gtp_reset_gpio=PC08 gtp_irq_gpio=PC07 gtp_max_touch_number=2"; do
    set -- $spec; name=$1; ko=$2; shift 2
    if [ -d /sys/module/$name ]; then detail="$detail $name:loaded"
    elif out=$(insmod $P/modules/$ko "$@" 2>&1); then detail="$detail $name:insmod-ok"
    else case $out in *"File exists"*) detail="$detail $name:exists" ;; *) detail="$detail $name:FAILED($out)"; ok=1 ;; esac
    fi
done
result v4-modules $ok "$detail"

i1=$(ls -di /etc | awk '{print $1}'); i2=$(ls -di $P/etc 2>/dev/null | awk '{print $1}')
[ "$(awk '$2 == "/etc"' /proc/mounts | wc -l)" = 1 ] && [ "$i1" = "$i2" ]; result v5-etc $?

m1=$(sed -n 's/^[[:space:]]*MACHINE=\([A-Za-z0-9]*\).*/\1/p' $P/app_startup.sh 2>/dev/null)
m2=$(grep -E '^[[:space:]]*MACHINE=[A-Za-z0-9]+' $P/app_startup.sh 2>/dev/null | head -n 1 | sed 's/.*MACHINE=\([A-Za-z0-9]*\).*/\1/')
case $m1 in Creator5|Creator5Pro) [ "$m1" = "$m2" ] ;; *) false ;; esac; result oc-machine $? "$m1"

[ -x $P/module/driver.sh ]; result oc-driver $?
grep -q '^ctrl_interface=' $P/wifi/wpa_supplicant.conf 2>/dev/null; result oc-wifi $?

bad=
check_mode() {  # MODE FILE...
    m=$1; shift
    for f; do
        [ -e "$f" ] || { bad="$bad $f:missing"; continue; }
        got=$(stat -c '%a %u' "$f" 2>/dev/null)
        [ "$got" = "$m 0" ] || bad="$bad $f:$got"
    done
}
check_mode 755 $P/app_startup.sh $P/module/driver.sh "$FW" "$c1/IAPCommand" "$c1/ISPCommand"
check_mode 644 $P/modules/soc_mcu.ko $P/modules/8821cu.ko $P/modules/gt9xx_touch.ko
W=$P/wifi/wpa_supplicant.conf
case $(stat -c '%a %u' "$W" 2>/dev/null) in "644 0"|"600 0") ;; *) bad="$bad $W:$(stat -c '%a %u' "$W" 2>&1)" ;; esac
[ -z "$bad" ]; result modes $? "${bad:-ok}"

echo "CR2: $fails failed"
[ $fails = 0 ]
