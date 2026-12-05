#!/bin/sh
# SPDX-License-Identifier: MIT
# CR5 on the target (BusyBox ash), destructive (DESTRUCTIVE): flashes the mainboard (emulated
# GD32H737 in scribbler) through OpenCreator's own oc-mcu-flash, which runs our ISPCommand.
#
#   refuse-bad-hex   ISPCommand with a HEX file whose checksum is wrong: non-zero exit within
#                    2 s, "refused", none of the success strings (the chip is not touched,
#                    and no GPIO is exported by the run)
#   oc-mcu-flash     oc-mcu-flash DIR (DIR holding only mainBoardGD.hex, Kalico's build) exits 0
#                    and its log says "mainboard: flashed"; ISPCommand's output says
#                    "finished successfully"
#   gpios-released   amendment A1's vector 11: after the flash /sys/class/gpio/gpio49 and gpio50
#                    do not exist; BOOT0 (PB18) is low and reset (PB17) high, read from port
#                    B's output register (0x13602040) when the tests' devmem is on the PATH
#   klipper-ready    Klipper becomes ready afterwards (polled for up to 120 s: it restarts
#                    after the flash) and reports the mainboard's mcu_version
# The firmware comes from OCFS_MCU_HEX_DIR, else the first mcu-firmware/ folder with a
# mainBoardGD.hex under /usr/data (OpenCreator's checkout).

MR=${OCFS_MOONRAKER:-http://127.0.0.1:7125}
FLASH=${OCFS_OC_MCU_FLASH:-/usr/data/opencreator/mcu-flash/oc-mcu-flash}
T=/tmp/ocfs-test-cr5.$$
mkdir -p "$T"; trap 'rm -rf "$T"' EXIT INT TERM
fails=0
result() { if [ "$2" = 0 ]; then echo "PASS $1${3:+: $3}"; else echo "FAIL $1${3:+: $3}"; fails=$((fails + 1)); fi; }
CONTROL=$(ls -d /usr/prog/PROGRAM/control/[0-9]* 2>/dev/null | sort | tail -n 1)
ISP=$CONTROL/ISPCommand

# Klipper restarts after a flash: wait for it to report ready, up to OCFS_KLIPPER_WAIT s (120)
wait_ready() {
    n=0
    while [ $n -lt "${OCFS_KLIPPER_WAIT:-120}" ]; do
        curl -s -m 5 "$MR/printer/info" | grep -q '"state": *"ready"' && return 0
        sleep 2; n=$((n + 2))
    done
    return 1
}
G=/sys/class/gpio
exported() { e=; [ -e $G/gpio49 ] && e="$e 49"; [ -e $G/gpio50 ] && e="$e 50"; echo "${e:- none}"; }
printf ':10000000000102030405060708090A0B0C0D0E0F00\n:00000001FF\n' > "$T/bad.hex"
gp=$(exported)
s=$(cut -d. -f1 /proc/uptime)
out=$("$ISP" "$T/bad.hex" /dev/ttyS2 115200 2>&1); rc=$?
took=$(( $(cut -d. -f1 /proc/uptime) - s ))
case $out in *"finished successfully"*|*"STM32Write: success"*|*sendFileSuccessful*) ok=1 ;; *refused*) ok=0 ;; *) ok=1 ;; esac
[ $rc != 0 ] && [ $ok = 0 ] && [ $took -le 2 ] && [ "$(exported)" = "$gp" ]
result refuse-bad-hex $? "exit $rc in ${took}s: $out; GPIOs exported before:$gp, after:$(exported)"

HEXDIR=${OCFS_MCU_HEX_DIR:-$(dirname "$(find /usr/data -maxdepth 4 -path '*mcu-firmware/mainBoardGD.hex' 2>/dev/null | head -n 1)")}
if [ ! -f "$HEXDIR/mainBoardGD.hex" ]; then
    result oc-mcu-flash 1 "no mainBoardGD.hex (set OCFS_MCU_HEX_DIR)"
    result gpios-released 1 "not flashed"
    result klipper-ready 1 "not flashed"
else
    mkdir -p "$T/fw"; cp "$HEXDIR/mainBoardGD.hex" "$T/fw/"
    out=$(OC_MCU_LOG=$T/flash.log OC_MCU_WORK=$T/work sh "$FLASH" "$T/fw" 2>&1); rc=$?
    grep -q "mainboard: flashed" "$T/flash.log" && grep -q "finished successfully" "$T/flash.log" && [ $rc = 0 ]
    result oc-mcu-flash $? "exit $rc; $(grep -E 'mainboard|ISPCommand: (failed|no answer|erase|write|verify)' "$T/flash.log" | tail -n 3 | tr '\n' ' ')"
    pins=
    if command -v devmem > /dev/null 2>&1; then
        pat0=$(($(devmem 0x13602040 32)))
        pins="; BOOT0 (PB18) $(( (pat0 >> 18) & 1 )), reset (PB17) $(( (pat0 >> 17) & 1 ))"
        [ $(( (pat0 >> 18) & 1 )) = 0 ] && [ $(( (pat0 >> 17) & 1 )) = 1 ]
    fi && [ "$(exported)" = " none" ]
    result gpios-released $? "exported:$(exported)$pins"
    wait_ready; ready=$?
    v=$(curl -s -m 5 "$MR/printer/objects/query?mcu=mcu_version" | sed -n 's/.*"mcu_version": *"\([^"]*\)".*/\1/p')
    [ $ready = 0 ] && [ -n "$v" ]
    result klipper-ready $? "mcu_version '$v'; ready after ${n}s (exit $ready)"
fi
echo "CR5: $fails failed"
[ $fails = 0 ]
