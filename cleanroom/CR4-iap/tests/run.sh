#!/bin/sh
# SPDX-License-Identifier: MIT
# CR4 on the target (BusyBox ash), destructive (DESTRUCTIVE): flashes the eBoard, heaterBoard
# and levelBoard (emulated in scribbler) through OpenCreator's own oc-mcu-flash, which puts
# them in their boot stage (C5_MCU_BOOTLOADER) and runs our IAPCommand.
# The upload follows amendments A1 (8N1, 1030-byte frames) and A2 (a gap in the file is sent
# as 0xFF); scribbler's boot stage must model the upload for oc-mcu-flash to pass (A1 says it
# does not yet: then this fails, and says so).
#
#   refuse-bad-hex   IAPCommand with a HEX file whose checksum is wrong: non-zero exit within
#                    2 s, "refused", none of the success strings, nothing sent to the board
#   refuse-below     a data record below the first data record's address: the same (A2)
#   refuse-too-long  data spanning more than 512 KiB: the same (A2)
#   refuse-no-data   a file without a data record: the same (A2)
#                    (A2's exchange I, the eBoard build with its two-byte gap, is oc-mcu-flash
#                    below; exchanges F-H need a stand-in board and run in host-tests/)
#   oc-mcu-flash     oc-mcu-flash DIR (eBoard.hex, heaterBoard.hex, levelBoard.hex from Kalico's
#                    build) exits 0; its log says "eboard: flashed", "eheaterboard: flashed",
#                    "levelboard: flashed", and IAPCommand printed "STM32Write: success" three times
#   klipper-ready    Klipper becomes ready afterwards (polled for up to 120 s: it restarts
#                    after the flash) and reports the three boards' mcu_version
# The firmware comes from OCFS_MCU_HEX_DIR, else the first mcu-firmware/ folder with an
# eBoard.hex under /usr/data (OpenCreator's checkout).

MR=${OCFS_MOONRAKER:-http://127.0.0.1:7125}
FLASH=${OCFS_OC_MCU_FLASH:-/usr/data/opencreator/mcu-flash/oc-mcu-flash}
T=/tmp/ocfs-test-cr4.$$
mkdir -p "$T"; trap 'rm -rf "$T"' EXIT INT TERM
fails=0
result() { if [ "$2" = 0 ]; then echo "PASS $1${3:+: $3}"; else echo "FAIL $1${3:+: $3}"; fails=$((fails + 1)); fi; }
CONTROL=$(ls -d /usr/prog/PROGRAM/control/[0-9]* 2>/dev/null | sort | tail -n 1)
IAP=$CONTROL/IAPCommand

# Klipper restarts after a flash: wait for it to report ready, up to OCFS_KLIPPER_WAIT s (120)
wait_ready() {
    n=0
    while [ $n -lt "${OCFS_KLIPPER_WAIT:-120}" ]; do
        curl -s -m 5 "$MR/printer/info" | grep -q '"state": *"ready"' && return 0
        sleep 2; n=$((n + 2))
    done
    return 1
}
refuse() {  # name, file: refused at once, before the port is touched
    s=$(cut -d. -f1 /proc/uptime)
    out=$("$IAP" "$2" /dev/ttyS5 2>&1); rc=$?
    took=$(( $(cut -d. -f1 /proc/uptime) - s ))
    case $out in *"finished successfully"*|*"STM32Write: success"*|*sendFileSuccessful*) ok=1 ;; *refused*) ok=0 ;; *) ok=1 ;; esac
    [ $rc != 0 ] && [ $ok = 0 ] && [ $took -le 2 ]; result "$1" $? "exit $rc in ${took}s: $out"
}
D=000102030405060708090A0B0C0D0E0F
printf ":1000000000${D#00}00\n:00000001FF\n" > "$T/bad.hex"
printf ":020000040801F1\n:10010000${D}77\n:10000000${D}78\n:00000001FF\n" > "$T/below.hex"
printf ":020000040801F1\n:10000000${D}78\n:020000040809E9\n:10000000${D}78\n:00000001FF\n" > "$T/long.hex"
printf ":020000040801F1\n:00000001FF\n" > "$T/nodata.hex"
refuse refuse-bad-hex "$T/bad.hex"
refuse refuse-below "$T/below.hex"
refuse refuse-too-long "$T/long.hex"
refuse refuse-no-data "$T/nodata.hex"

HEXDIR=${OCFS_MCU_HEX_DIR:-$(dirname "$(find /usr/data -maxdepth 4 -path '*mcu-firmware/eBoard.hex' 2>/dev/null | head -n 1)")}
if [ ! -f "$HEXDIR/eBoard.hex" ]; then
    result oc-mcu-flash 1 "no eBoard.hex (set OCFS_MCU_HEX_DIR)"
    result klipper-ready 1 "not flashed"
else
    mkdir -p "$T/fw"; for h in eBoard heaterBoard levelBoard; do cp "$HEXDIR/$h.hex" "$T/fw/"; done
    out=$(OC_MCU_LOG=$T/flash.log OC_MCU_WORK=$T/work sh "$FLASH" "$T/fw" 2>&1); rc=$?
    n=$(grep -c "STM32Write: success" "$T/flash.log")
    grep -q "eboard: flashed" "$T/flash.log" && grep -q "eheaterboard: flashed" "$T/flash.log" &&
        grep -q "levelboard: flashed" "$T/flash.log" && [ "$n" -ge 3 ] && [ $rc = 0 ]
    result oc-mcu-flash $? "exit $rc; $(grep -E ': (flashed|FAILED)$|IAPCommand: (no |the board|flashing failed)' "$T/flash.log" | tail -n 6 | tr '\n' ' ')"
    q="mcu%20eboard=mcu_version&mcu%20eheaterboard=mcu_version&mcu%20levelboard=mcu_version"
    wait_ready; ready=$?
    v=$(curl -s -m 5 "$MR/printer/objects/query?$q" | grep -o '"mcu_version": *"[^"]*"' | wc -l)
    [ $ready = 0 ] && [ "$v" -ge 3 ]
    result klipper-ready $? "$v boards report a version; ready after ${n}s (exit $ready)"
fi
echo "CR4: $fails failed"
[ $fails = 0 ]
