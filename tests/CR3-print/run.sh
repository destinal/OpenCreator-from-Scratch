#!/bin/sh
# SPDX-License-Identifier: MIT
# CR3, destructive (DESTRUCTIVE): the default calibration files in use by Kalico and
# OpenCreator. It homes, calibrates tool offsets (rewriting extruder.json, with Kalico's own
# backup) and prints. Speed-ups: none of its own; the emulator's (fast heating, a saved mesh)
# apply if the printer was started with them, and the result line says what was used.
#
# The build plate. The offset calibration wants the plate taken off, the print wants it on,
# and Kalico probes for it both times, so the test stops twice for the person (or the
# emulator's operator) to do it:
#
#   ACTION plate-off   take the plate off, then:  touch /tmp/ocfs-plate-off
#   ACTION plate-on    put it back, then:         touch /tmp/ocfs-plate-on
#
# In scribbler: `scribbler control ID plate=off` (then `plate=on`), and the touch through
# its adb. The test waits OCFS_PLATE_WAIT seconds (900) for each; without the answer that
# step's tests fail as "plate not confirmed". OCFS_PLATE=asis skips both stops (the printer
# is used as it stands: then either the calibrations or the print will refuse).
#
#   calibrate-t0   C5_TOOL_OFFSET_CALIBRATE T=0 BUILDPLATE_REMOVED=1 Z=1 gets a result
#   calibrate-t1   the same for T=1
#   save-json      C5_SAVE_OFFSETS_JSON gets a result; extruder.json is still a JSON object with
#                  every t<n>_offset_* key (Kalico wrote it from our defaults)
#   print          print.gcode (T0 then T1, uploaded through Moonraker) ends "complete"
#   no-errors      Klipper's log since the test began has no "Missing factory test config",
#                  "Missing calibrated", "Missing touchscreen" or "Invalid /usr/data/firmwareRes"

HERE=${OCFS_TESTS:-$(dirname "$0")}
MR=${OCFS_MOONRAKER:-http://127.0.0.1:7125}
LOG=${OCFS_KLIPPY_LOG:-/usr/data/opencreator/klipper/logs/printer.log}
fails=0
result() { if [ "$2" = 0 ]; then echo "PASS $1${3:+: $3}"; else echo "FAIL $1${3:+: $3}"; fails=$((fails + 1)); fi; }
gcode() {  # SCRIPT [TIMEOUT]: 0 when Moonraker returns a result
    r=$(curl -s -m "${2:-900}" -X POST -G --data-urlencode "script=$1" "$MR/printer/gcode/script")
    case $r in *'"result"'*) return 0 ;; *) echo "  $1: $r" | head -c 400; echo; return 1 ;; esac
}
state() { curl -s -m 5 "$MR/printer/objects/query?print_stats=state" | sed -n 's/.*"state": *"\([a-z]*\)".*/\1/p'; }

plate() {  # off|on: 0 once the operator has confirmed the plate is off (on)
    [ "${OCFS_PLATE:-ask}" = asis ] && return 0
    flag=/tmp/ocfs-plate-$1
    rm -f "$flag"
    echo "ACTION plate-$1: the build plate must be $1 now; then: touch $flag"
    w=0
    while [ ! -e "$flag" ] && [ $w -lt "${OCFS_PLATE_WAIT:-900}" ]; do sleep 2; w=$((w + 2)); done
    [ -e "$flag" ] || { echo "  plate $1 not confirmed after $w s"; return 1; }
    rm -f "$flag"; echo "  plate $1 confirmed after $w s"
}
home() {  # G28, again while the boards have not yet reported their docks after a start
    t=0
    while :; do
        out=$(gcode "G28") && return 0
        case $out in *"dock confirmation"*) ;; *) echo "$out"; return 1 ;; esac
        t=$((t + 1)); [ $t -lt 4 ] || { echo "$out"; return 1; }
        echo "  G28: the boards have not reported their docks yet, trying again in 20 s"; sleep 20
    done
}

curl -s -m 5 "$MR/printer/info" | grep -q '"state": *"ready"' || { echo "FAIL ready: Klipper is not ready"; echo "CR3-print: 1 failed"; exit 1; }
start=$(wc -l < "$LOG" 2>/dev/null || echo 0)

plate off; off=$?
[ $off = 0 ] && home && gcode "C5_TOOL_OFFSET_CALIBRATE T=0 BUILDPLATE_REMOVED=1 Z=1"; result calibrate-t0 $? "$([ $off = 0 ] || echo 'plate not confirmed')"
[ $off = 0 ] && gcode "C5_TOOL_OFFSET_CALIBRATE T=1 BUILDPLATE_REMOVED=1 Z=1"; result calibrate-t1 $? "$([ $off = 0 ] || echo 'plate not confirmed')"
gcode "C5_SAVE_OFFSETS_JSON"; rc=$?
E=/usr/data/firmwareRes/config/extruder.json; miss=
for t in 0 1 2 3; do for a in x y z; do grep -q "\"t${t}_offset_$a\"" $E || miss="$miss t${t}_offset_$a"; done; done
[ $rc = 0 ] && [ -z "$miss" ] && [ "$(tr -d ' \n' < $E | head -c 1)" = "{" ]; result save-json $? "${miss:-keys present}"

plate on || echo "  printing anyway: OpenCreator's own plate check decides"
up=$(curl -s -m 60 -F "file=@$HERE/print.gcode;filename=ocfs-cr3-test.gcode" "$MR/server/files/upload")
case $up in *ocfs-cr3-test.gcode*) ;; *) echo "  upload: $up" ;; esac
curl -s -m 10 -X POST "$MR/printer/print/start?filename=ocfs-cr3-test.gcode" > /dev/null
n=0; s=
while [ $n -lt 360 ]; do  # up to 30 min
    s=$(state)
    case $s in complete|error|cancelled) break ;; esac
    [ $n -gt 6 ] && [ "$s" = standby ] && break
    sleep 5; n=$((n + 1))
done
[ "$s" = complete ]; result print $? "state $s after $((n * 5)) s"

bad=$(tail -n +"$((start + 1))" "$LOG" 2>/dev/null | grep -E "Missing factory test config|Missing calibrated|Missing touchscreen|Invalid /usr/data/firmwareRes" | tail -n 3)
[ -z "$bad" ]; result no-errors $? "$bad"

echo "CR3-print: $fails failed"
[ $fails = 0 ]
