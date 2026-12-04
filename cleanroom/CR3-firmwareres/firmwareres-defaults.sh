#!/bin/sh
# SPDX-License-Identifier: MIT
# OCFS first boot: default calibration files for Kalico's creator5_toolchanger (clean-room part
# CR3, cleanroom/CR3-firmwareres.md). A missing or empty file gets the defaults; an existing
# non-empty file is never touched (a warning if it does not look like a JSON object).
# The values are OpenCreator's printer.creator5.cfg defaults and Kalico's station_z default;
# the printer's own calibration replaces them. Key order and indent as Kalico writes them.
# OCFS_ROOT (empty on the printer) prefixes every path.
set -u

R=${OCFS_ROOT:-}
DIR=$R/usr/data/firmwareRes/config

say() { echo "firmwareres-defaults: $*"; }

extruder_json() {
    cat <<'EOF'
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
}

zoffset_json() {
    cat <<'EOF'
{
   "z_offset_t1": 0.0,
   "z_offset_t2": 0.0,
   "z_offset_t3": 0.0,
   "z_offset_t4": 0.0
}
EOF
}

test_json() {
    cat <<'EOF'
{
   "cylinder_x": 28.815,
   "cylinder_y": 215.097,
   "tempOffset": 0.0
}
EOF
}

looks_like_object() {  # FILE: a JSON object (Python when there is one, else its first character)
    for py in python3 /usr/data/bin/python3; do
        if command -v "$py" >/dev/null 2>&1; then
            "$py" -c 'import json,sys; sys.exit(0 if isinstance(json.load(open(sys.argv[1])), dict) else 1)' "$1" 2>/dev/null
            return
        fi
    done
    [ "$(tr -d ' \t\r\n' < "$1" | head -c 1)" = "{" ]
}

mkdir -p "$DIR" || { say "cannot create $DIR" >&2; exit 1; }
rc=0
for name in extruder zoffset test; do
    f=$DIR/$name.json
    if [ -s "$f" ]; then
        looks_like_object "$f" || say "warning: $f is not a valid JSON object; left as it is" >&2
        continue
    fi
    tmp=$f.tmp.$$
    if "${name}_json" > "$tmp" && chmod 0644 "$tmp" && sync && mv "$tmp" "$f"; then
        say "wrote default $name.json"
    else
        rm -f "$tmp"; say "cannot write $f" >&2; rc=1
    fi
done
sync
exit $rc
