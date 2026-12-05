#!/bin/sh
# SPDX-License-Identifier: MIT
# CR3 on the target (BusyBox ash). One line a vector; exit 0 only when all pass. It changes
# nothing: the first-boot script runs in a sandbox under /tmp; Klipper is only asked a
# question. The calibration and print test that rewrites the files is tests/CR3-print
# (destructive).
#
# Sandbox (firmwareres-defaults.sh under OCFS_ROOT):
#   v1-defaults    folder absent: extruder.json, zoffset.json, test.json written, exactly the
#                  expected text (keys and values of the specification, Kalico's layout)
#   v2-kept        zoffset.json with z_offset_t1 0.12: unchanged; the other two written
#   v3-empty       an empty test.json is rewritten with the defaults
#   invalid-kept   a non-JSON extruder.json is left as it is, with a warning
# Live:
#   live-files     /usr/data/firmwareRes/config/ has the three files, each holding every key
#   v4-kalico      Klipper is ready and its log has no "Missing factory test config", "Missing
#                  calibrated", "Missing touchscreen" or "Invalid /usr/data/firmwareRes" line
#   v4-z-plan      C5_PRINT_Z_PLAN (reads test.json's tempOffset and the offsets) gets a result

SEED=${OCFS_SEED:-/usr/share/ocfs/seed}
SCRIPT=$SEED/firmwareres-defaults.sh
MR=${OCFS_MOONRAKER:-http://127.0.0.1:7125}
LOG=${OCFS_KLIPPY_LOG:-/usr/data/opencreator/klipper/logs/printer.log}
T=/tmp/ocfs-test-cr3.$$
mkdir -p "$T"; trap 'rm -rf "$T"' EXIT INT TERM
fails=0
result() { if [ "$2" = 0 ]; then echo "PASS $1${3:+: $3}"; else echo "FAIL $1${3:+: $3}"; fails=$((fails + 1)); fi; }
skip() { echo "SKIP $1${2:+: $2}"; }

cat > "$T/extruder.want" <<'EOF'
{
   "t0_offset_x": 15.8,
   "t0_offset_y": 215.28,
   "t0_offset_z": 1.46,
   "t1_offset_x": 15.82,
   "t1_offset_y": 215.28,
   "t1_offset_z": 1.467,
   "t2_offset_x": 15.55,
   "t2_offset_y": 216.085,
   "t2_offset_z": 1.406,
   "t3_offset_x": 15.864,
   "t3_offset_y": 215.34,
   "t3_offset_z": 1.437,
   "x_check_pos": 298.219,
   "x_check_pos1": 298.605,
   "x_check_pos2": 298.2,
   "x_check_pos3": 298.238,
   "x_station_pos": 28.815,
   "y_check_pos": 56.472,
   "y_check_pos1": 107.1,
   "y_check_pos2": 156.92,
   "y_check_pos3": 207.14,
   "y_station_pos": 215.097,
   "z_station_pos": -1.078
}
EOF
cat > "$T/zoffset.want" <<'EOF'
{
   "z_offset_t1": 0.0,
   "z_offset_t2": 0.0,
   "z_offset_t3": 0.0,
   "z_offset_t4": 0.0
}
EOF
cat > "$T/test.want" <<'EOF'
{
   "cylinder_x": 28.815,
   "cylinder_y": 215.097,
   "tempOffset": 0.0
}
EOF

run_sb() {  # N: a fresh sandbox root in $R
    R=$T/root$1; mkdir -p "$R/usr/data"
}
D() { echo "$R/usr/data/firmwareRes/config"; }
same() { cmp -s "$1" "$2"; }

run_sb 1; OCFS_ROOT=$R sh "$SCRIPT" > /dev/null 2>&1; rc=$?
same "$(D)/extruder.json" "$T/extruder.want" && same "$(D)/zoffset.json" "$T/zoffset.want" &&
    same "$(D)/test.json" "$T/test.want" && [ $rc = 0 ] &&
    [ "$(stat -c %a "$(D)/test.json")" = 644 ]
result v1-defaults $?

run_sb 2; mkdir -p "$(D)"; printf '{\n   "z_offset_t1": 0.12\n}\n' > "$(D)/zoffset.json"; cp "$(D)/zoffset.json" "$T/z.before"
OCFS_ROOT=$R sh "$SCRIPT" > /dev/null 2>&1
same "$(D)/zoffset.json" "$T/z.before" && same "$(D)/extruder.json" "$T/extruder.want" && same "$(D)/test.json" "$T/test.want"
result v2-kept $?

run_sb 3; mkdir -p "$(D)"; : > "$(D)/test.json"
OCFS_ROOT=$R sh "$SCRIPT" > /dev/null 2>&1
same "$(D)/test.json" "$T/test.want"; result v3-empty $?

run_sb 4; mkdir -p "$(D)"; echo garbage > "$(D)/extruder.json"
OCFS_ROOT=$R sh "$SCRIPT" > /dev/null 2> "$T/err"
[ "$(cat "$(D)/extruder.json")" = garbage ] && grep -q warning "$T/err"; result invalid-kept $?

# ---- live ----
L=/usr/data/firmwareRes/config
missing=
for f in extruder zoffset test; do
    [ -s "$L/$f.json" ] || { missing="$missing $f.json"; continue; }
    for key in $(sed -n 's/^ *"\([A-Za-z0-9_]*\)".*/\1/p' "$T/$f.want"); do
        grep -q "\"$key\"" "$L/$f.json" || missing="$missing $f.json:$key"
    done
done
[ -z "$missing" ]; result live-files $? "${missing:-all keys present}"

if curl -s -m 5 "$MR/printer/info" | grep -q '"state": *"ready"'; then
    bad=$(grep -E "Missing factory test config|Missing calibrated|Missing touchscreen|Invalid /usr/data/firmwareRes" "$LOG" 2>/dev/null | tail -n 3)
    [ -z "$bad" ]; result v4-kalico $? "${bad:-no missing-file or JSON errors in $LOG}"
    r=$(curl -s -m 30 -X POST -G --data-urlencode "script=C5_PRINT_Z_PLAN BED=60 HOTEND0=200 HOTEND1=200" "$MR/printer/gcode/script")
    case $r in *'"result"'*) result v4-z-plan 0 ;; *) result v4-z-plan 1 "$r" ;; esac
else
    result v4-kalico 1 "Klipper is not ready ($(curl -s -m 5 "$MR/printer/info" | head -c 200))"
    skip v4-z-plan "Klipper not ready"
fi

echo "CR3: $fails failed"
[ $fails = 0 ]
