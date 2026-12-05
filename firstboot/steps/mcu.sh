#!/bin/sh
# SPDX-License-Identifier: MIT
# OCFS: the printer's four controller chips run the Kalico that OCFS built
# (/usr/share/ocfs/seed/mcu: eBoard.hex, heaterBoard.hex, levelBoard.hex, mainBoardGD.hex,
# their SHA256SUMS, and VERSION, the version the chips then report). docs/chips.md.
#
#   mcu.sh early   every boot, as soon as usershare and userdata are there (S22ocfsmcu),
#                  and in the first boot right after usershare is set up, before the
#                  long install: the chips not yet flashed are flashed at once. This is
#                  the earliest OCFS can reach a board after power-on, in case a boot
#                  stage does not wait for ever (docs/chips.md, "How soon"). What it
#                  could not flash is left for the next two steps.
#   mcu.sh stage   every boot, before the printer's software starts (S96ocfsmcu): which
#                  chips were not yet flashed with this root file system's images
#                  (/usr/data/ocfs/mcu-flashed)? Those are left for this power-on in
#                  /usr/data/opencreator/mcu-flash-pending, the place OpenCreator's
#                  start-up looks in before anything wakes the boards.
#   mcu.sh flash   run from there by OpenCreator's startup.sh (through the folder's
#                  flash.sh): flashes the chips left, each up to three times, with the
#                  flashers on usershare (IAPCommand for the three Nations boards'
#                  boot stage, ISPCommand for the mainboard's ROM loader). A chip that
#                  took its image is noted; one that did not stays in the folder and
#                  is tried again at the next power-on. The boot goes on either way.
#   mcu.sh check   every boot, in the background: once Klipper is up, what the chips
#                  report. A chip Klipper cannot reach although it was flashed is
#                  flashed again at the next power-on (twice at most per image); a
#                  chip that reports another version is only reported.
#   mcu.sh status  what is noted, for a person.
#
# Two things this never does (docs/chips.md, "Never"): it hands the flashers no image with
# a byte outside the board's application area (so nothing below 0x08010000, or 0x08004000
# on the levelBoard, where FlashForge's boot stage lives, and nothing at the chips' option
# bytes), and it uses no flasher command but erase, write, read and start.
set -u

M=${OCFS_MCU_SEED:-/usr/share/ocfs/seed/mcu}
SEEDSHARE=${OCFS_SEED_USERSHARE:-/usr/share/ocfs/seed/usershare}
DATA=${OCFS_DATA:-/usr/data}
OC=$DATA/opencreator
PEND=$OC/mcu-flash-pending
REC=$DATA/ocfs/mcu-flashed
COUNT=$DATA/ocfs/mcu-reflashed
LOG=$DATA/ocfs/mcu-flash.log
LOCK=${OCFS_MCU_LOCK:-/tmp/ocfs-mcu.lock}
CONSOLE=${OCFS_CONSOLE:-/dev/console}
UDS=${OCFS_KLIPPY_UDS:-/tmp/uds}
PY=$DATA/python-hf/bin/python3
SELF=/usr/share/ocfs/firstboot/steps/mcu.sh
TRIES=3
TRY_SECONDS=${OCFS_MCU_TRY_SECONDS:-600}

say() {
    echo "$(date '+%F %T') $*" >> "$LOG" 2>/dev/null
    echo "ocfs chips: $*" > "$CONSOLE" 2>/dev/null
    return 0
}

# FILE: tty, the application area [LOW, HIGH), Klipper's name for the chip
board() {
    case $1 in
    eBoard.hex) echo "/dev/ttyS5 0x08010000 0x08040000 eboard" ;;
    heaterBoard.hex) echo "/dev/ttyS4 0x08010000 0x08080000 eheaterboard" ;;
    levelBoard.hex) echo "/dev/ttyS7 0x08004000 0x08010000 levelboard" ;;
    mainBoardGD.hex) echo "/dev/ttyS2 0x08000000 0x08100000 mcu" ;;
    *) return 1 ;;
    esac
}
BOARDS="eBoard.hex heaterBoard.hex levelBoard.hex mainBoardGD.hex"

sum_of() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
seed_sum() { sed -n "s/^\([0-9a-f]\{64\}\)  $1\$/\1/p" "$M/SHA256SUMS" 2>/dev/null | head -n 1; }
noted() { grep -qxF "$(seed_sum "$1")  $1" "$REC" 2>/dev/null; }
note() {  # FILE [SUM]: with a sum the chip is noted as flashed with it, without one the note goes
    { grep -v "  $1\$" "$REC" 2>/dev/null; [ -z "${2:-}" ] || echo "$2  $1"; } > "$REC.new"
    mv "$REC.new" "$REC"; sync
}

# The lowest and one past the highest address an Intel HEX file has data for ("LOW HIGH",
# decimal); fails for a file that is not Intel HEX or has no data.
hex_range() {
    tr -d '\r' < "$1" | awk '
    function h(s,  i, n, c) {
        n = 0
        for (i = 1; i <= length(s); i++) {
            c = index("0123456789ABCDEF", toupper(substr(s, i, 1)))
            if (!c) { bad = 1; return 0 }
            n = n * 16 + c - 1
        }
        return n
    }
    /^:/ {
        len = h(substr($0, 2, 2)); a = h(substr($0, 4, 4)); t = substr($0, 8, 2)
        if (length($0) != 11 + 2 * len) bad = 1
        if (t == "04") base = h(substr($0, 10, 4)) * 65536
        else if (t == "02") base = h(substr($0, 10, 4)) * 16
        else if (t == "00" && len > 0) {
            lo = base + a; hi = lo + len
            if (n == 0 || lo < min) min = lo
            if (hi > max) max = hi
            n++
        } else if (t != "00" && t != "01" && t != "03" && t != "05") bad = 1
        next
    }
    /./ { bad = 1 }
    END { if (bad || !n) exit 1; printf "%d %d\n", min, max }'
}

# An image may go to a flasher only when it is the seed's (by its checksum) and every byte
# of it lies in the board's application area.
image_ok() {  # FILE PATH
    set -- "$1" "$2" $(board "$1")
    [ "$(sum_of "$2")" = "$(seed_sum "$1")" ] || { say "$1: not the image this root file system came with: not flashed"; return 1; }
    r=$(hex_range "$2") || { say "$1: not a readable Intel HEX file: not flashed"; return 1; }
    lo=${r% *}; hi=${r#* }
    if [ "$lo" -lt $(($4)) ] || [ "$hi" -gt $(($5)) ]; then
        say "$1: REFUSED: it has bytes outside the board's application area ($(printf '0x%08x to 0x%08x' "$lo" "$hi"), allowed $4 to $5)"
        return 1
    fi
    return 0
}

# the flashers: usershare's, where OpenCreator looks for them; else this root file system's
# own copy of the same two (an empty printer's first boot has not set usershare up yet when
# the chips are first flashed; a usershare that lost them)
control() {
    for d in $(ls -d /usr/prog/PROGRAM/control/[0-9]* 2>/dev/null | sort -r) \
        $(ls -d "$SEEDSHARE"/PROGRAM/control/[0-9]* 2>/dev/null | sort -r); do
        [ -x "$d/IAPCommand" ] && [ -x "$d/ISPCommand" ] && { echo "$d"; return 0; }
    done
    return 1
}

# OpenCreator's updater keeps a note of its own (the checksum of the file in its checkout
# that each chip was last flashed with) and flashes a chip that has none. It skips a chip
# that reports its files' VERSION - but it asks soon after power-on, when Klipper has not
# reached the three Nations boards yet, and then flashes the modding group's build of the
# very same version over OCFS's. So, for the chips OCFS flashed, and only while the
# checkout's VERSION is the version of OCFS's images, OCFS writes that note: "this chip is
# on this version". A checkout with another version is the updater's business (plan Q35).
tell_updater() {
    U=$OC/opencreator-fs/mcu-firmware
    S=$OC/klipper/config/.opencreator-updater
    [ -f "$U/VERSION" ] && [ -f "$U/SHA256SUMS" ] && [ -d "$OC/klipper/config" ] && [ -x "$PY" ] || return 0
    [ "$(tr -d ' \r\n' < "$U/VERSION")" = "$(cat "$M/VERSION" 2>/dev/null)" ] || return 0
    names=
    for f in $BOARDS; do noted "$f" && names="$names $f"; done
    [ -n "$names" ] || return 0
    mkdir -p "$S" && "$PY" - "$U/SHA256SUMS" "$S/mcu-flashed.json" $names <<'EOF2'
import json, os, sys
sums = {}
for line in open(sys.argv[1]):
    p = line.split()
    if len(p) == 2:
        sums[p[1].lstrip("*")] = p[0].lower()
try:
    rec = json.load(open(sys.argv[2]))
except (OSError, ValueError):
    rec = {}
new = dict(rec)
for n in sys.argv[3:]:
    if n in sums:
        new[n] = sums[n]
if new != rec:
    with open(sys.argv[2] + ".ocfs-new", "w") as f:
        json.dump(new, f, indent=1, sort_keys=True)
    os.replace(sys.argv[2] + ".ocfs-new", sys.argv[2])
EOF2
}

stage() {
    [ -f "$M/SHA256SUMS" ] || { echo "ocfs chips: this root file system has no chip images (seed/mcu)"; return 0; }
    if [ -z "${EARLY:-}" ]; then
        [ -f "$OC/startup/startup.sh" ] || { echo "ocfs chips: no OpenCreator on userdata yet: nothing staged"; return 0; }
        rm -rf "$DATA/ocfs/mcu-early"
    fi
    mkdir -p "$DATA/ocfs"
    need=
    for f in $BOARDS; do
        [ -n "$(seed_sum "$f")" ] || continue
        noted "$f" || need="$need $f"
    done
    if [ -z "$need" ]; then
        [ ! -f "$PEND/.ocfs" ] || rm -rf "$PEND"
        tell_updater
        return 0
    fi
    if [ -z "${EARLY:-}" ] && [ -e "$PEND" ] && [ ! -f "$PEND/.ocfs" ]; then
        # a flash somebody else left for this power-on (OpenCreator's installer or updater):
        # OCFS's images come first; the folder is kept, out of the way
        n=1; while [ -e "$DATA/ocfs/backup/mcu-flash-pending.$n" ]; do n=$((n + 1)); done
        mkdir -p "$DATA/ocfs/backup" && mv "$PEND" "$DATA/ocfs/backup/mcu-flash-pending.$n" &&
            say "a chip flash left by other software is set aside (/usr/data/ocfs/backup/mcu-flash-pending.$n)"
    fi
    rm -rf "$PEND.ocfs-new"; mkdir -p "$PEND.ocfs-new" || return 1
    for f in $need; do cp "$M/$f" "$PEND.ocfs-new/$f" || return 1; done
    cp "$M/VERSION" "$PEND.ocfs-new/VERSION" 2>/dev/null
    : > "$PEND.ocfs-new/.ocfs"
    printf '#!/bin/sh\n# Written by OCFS (firstboot/steps/mcu.sh stage): the chips OCFS has not flashed yet.\nexec /bin/sh %s flash\n' "$SELF" > "$PEND.ocfs-new/flash.sh"
    chmod 755 "$PEND.ocfs-new/flash.sh"
    rm -rf "$PEND"; mv "$PEND.ocfs-new" "$PEND"; sync
    say "to flash at this power-on (Kalico $(cat "$M/VERSION" 2>/dev/null)):$need${EARLY:+ (now, $(cut -d. -f1 /proc/uptime) s after the start)}"
}

# The same two steps at once, from OCFS's own folder: no OpenCreator is needed for it.
early() {
    EARLY=1
    PEND=$DATA/ocfs/mcu-early
    C=$(control)
    [ -x "$C/IAPCommand" ] && [ -x "$C/ISPCommand" ] || return 0
    grep -q " $DATA " /proc/mounts || return 0
    stage && flash
}

flash() {
    [ -f "$PEND/.ocfs" ] || return 0
    mkdir "$LOCK" 2>/dev/null || { echo "ocfs chips: a flash is running already"; return 0; }
    trap 'rmdir "$LOCK" 2>/dev/null' EXIT
    C=$(control)
    if [ ! -x "$C/IAPCommand" ] || [ ! -x "$C/ISPCommand" ]; then
        say "no flashers on usershare (/usr/prog/PROGRAM/control) or in this root file system: nothing flashed, tried again at the next power-on"
        return 0
    fi
    left=; done_now=
    for f in $BOARDS; do
        [ -f "$PEND/$f" ] || continue
        # shellcheck disable=SC2046
        set -- $(board "$f"); tty=$1; name=$4
        image_ok "$f" "$PEND/$f" || { left="$left $name"; continue; }
        ok=; try=1
        saved=$(stty -g -F "$tty" 2>/dev/null)
        while [ "$try" -le "$TRIES" ]; do
            say "$name: flashing $f (try $try of $TRIES)"
            out=/tmp/ocfs-mcu-$name.log
            if [ "$f" = mainBoardGD.hex ]; then
                timeout "$TRY_SECONDS" "$C/ISPCommand" "$PEND/$f" "$tty" 115200 > "$out" 2>&1; rc=$?
            else
                timeout "$TRY_SECONDS" "$C/IAPCommand" "$PEND/$f" "$tty" > "$out" 2>&1; rc=$?
            fi
            { echo "--- $name, try $try, exit $rc"; tail -n 40 "$out"; } >> "$LOG" 2>/dev/null
            # only a reported success counts (the same words OpenCreator's own flash looks for)
            if [ "$rc" = 0 ] && grep -qE 'sendFileSuccessful|finished successfully' "$out"; then ok=1; break; fi
            try=$((try + 1))
        done
        [ -z "$saved" ] || stty -F "$tty" "$saved" 2>/dev/null
        if [ -n "$ok" ]; then
            note "$f" "$(seed_sum "$f")"
            rm -f "$PEND/$f"; sync
            say "$name: flashed"
            done_now="$done_now $name"
        else
            say "$name: FAILED after $TRIES tries ($(tail -n 1 "$out" 2>/dev/null))"
            left="$left $name"
        fi
    done
    [ -z "$done_now" ] || echo "$done_now" > /tmp/ocfs-mcu-flashed-now
    tell_updater
    if [ -z "$left" ]; then
        rm -rf "$PEND"; sync
        say "all chips are on OCFS's Kalico $(cat "$M/VERSION" 2>/dev/null)"
    else
        echo "$left" > /tmp/ocfs-mcu-failed-now
        say "NOT flashed:$left. Switch the printer off, wait ten seconds and switch it on: the flash is tried again at every power-on (log: $LOG; docs/chips.md)"
    fi
    return 0
}

# Klipper's own API socket (no Moonraker needed): "state" and the chips' versions, or a
# message onto the screen and the web interface's console
klippy() {  # info | say TEXT | restart
    [ -x "$PY" ] && [ -S "$UDS" ] || return 1
    "$PY" - "$UDS" "$@" <<'EOF'
import json, socket, sys
s = socket.socket(socket.AF_UNIX)
s.settimeout(8)
s.connect(sys.argv[1])
def call(method, params):
    s.sendall(json.dumps({"id": 1, "method": method, "params": params}).encode() + b"\x03")
    buf = b""
    while b"\x03" not in buf:
        d = s.recv(65536)
        if not d:
            break
        buf += d
    return json.loads(buf.split(b"\x03")[0].decode()).get("result", {})
if sys.argv[2] == "restart":
    # Klipper's FIRMWARE_RESTART: the chips are reset and Klipper starts again
    s.sendall(json.dumps({"id": 1, "method": "gcode/firmware_restart", "params": {}}).encode() + b"\x03")
    sys.exit(0)
if sys.argv[2] == "say":
    call("gcode/script", {"script": 'RESPOND MSG="%s"' % sys.argv[3].replace('"', "'")})
    sys.exit(0)
info = call("info", {})
print("state %s" % info.get("state", "unknown"))
print("message %s" % " ".join(str(info.get("state_message", "")).split()))
# (the chips' versions are known once Klipper has connected to them, also when it has
# stopped afterwards, as it does while the printer has no Moonraker yet)
names = ["mcu", "mcu eboard", "mcu eheaterboard", "mcu levelboard"]
try:
    st = call("objects/query", {"objects": {n: ["mcu_version"] for n in names}}).get("status", {})
except Exception:
    st = {}
for n in names:
    v = (st.get(n) or {}).get("mcu_version")
    if v:
        print("version %s %s" % (n.split()[-1], v))
EOF
}

check() {
    [ -f "$M/VERSION" ] && [ -f "$OC/startup/startup.sh" ] || return 0
    want=$(cat "$M/VERSION")
    # (by the time since boot: the clock jumps from 1970 to today when the network comes)
    end=$(($(cut -d. -f1 /proc/uptime) + ${OCFS_MCU_CHECK_SECONDS:-1800}))
    state=; out=
    while [ "$(cut -d. -f1 /proc/uptime)" -lt "$end" ]; do
        sleep 10
        out=$(klippy info 2>/dev/null) || continue
        state=$(echo "$out" | sed -n 's/^state //p')
        case $state in ready|error|shutdown) break ;; esac
    done
    flashed_now=$(cat /tmp/ocfs-mcu-flashed-now 2>/dev/null)
    failed_now=$(cat /tmp/ocfs-mcu-failed-now 2>/dev/null)
    # what the chips report (Klipper has connected to them: ready, or stopped afterwards)
    other=; known=0
    for f in $BOARDS; do
        # shellcheck disable=SC2046
        set -- $(board "$f"); name=$4
        v=$(echo "$out" | sed -n "s/^version $name //p")
        [ -n "$v" ] || continue
        known=$((known + 1))
        [ "$v" = "$want" ] || other="$other $name=$v"
    done
    if [ "$known" = 4 ]; then
        if [ -z "$other" ]; then
            rm -f "$COUNT"
            if [ -n "$flashed_now" ]; then
                say "Klipper connected to the four chips (its state: $state); all report $want"
                klippy say "OCFS: flashed the controller chips ($flashed_now ) with Kalico $want" 2>/dev/null
            fi
        else
            # flashed since by something else (OpenCreator's updater, the user): not OCFS's to undo
            say "chips reporting another version than OCFS's $want:$other (left as they are)"
        fi
        [ -z "$failed_now" ] || klippy say "OCFS: these controller chips could not be flashed:$failed_now. Switch the printer off and on to try again" 2>/dev/null
        return 0
    fi
    msg=$(echo "$out" | sed -n 's/^message //p')
    [ -z "$flashed_now" ] || say "after the flash Klipper's state is '${state:-not answering}' (${msg:-no message}); the chips' versions could not all be read ($known of 4)"
    [ -z "$failed_now" ] || klippy say "OCFS: these controller chips could not be flashed:$failed_now. Switch the printer off and on to try again" 2>/dev/null
    # a chip Klipper cannot reach although OCFS's image was noted as flashed: flash it again
    for f in $BOARDS; do
        # shellcheck disable=SC2046
        set -- $(board "$f"); name=$4
        case $msg in *"mcu '$name': Unable to connect"*) ;; *) continue ;; esac
        noted "$f" || continue
        n=$(grep -c "^$(seed_sum "$f")  $f\$" "$COUNT" 2>/dev/null)
        if [ "${n:-0}" -ge 2 ]; then
            say "$name: Klipper cannot reach it, and it was flashed again twice already: left alone (docs/chips.md, recovery)"
            continue
        fi
        echo "$(seed_sum "$f")  $f" >> "$COUNT"
        note "$f"
        say "$name: Klipper cannot reach it (${msg:-no message}): it is flashed again at the next power-on - switch the printer off, wait ten seconds, switch it on"
        klippy say "OCFS: the $name board does not answer. Switch the printer off, wait ten seconds and switch it on: it is flashed again then" 2>/dev/null
    done
    return 0
}

status() {
    echo "OCFS's chip images: Kalico $(cat "$M/VERSION" 2>/dev/null || echo '(none in this root file system)')"
    for f in $BOARDS; do
        if noted "$f"; then echo "  $f: flashed by OCFS"; else echo "  $f: not flashed by OCFS yet"; fi
    done
    [ ! -f "$PEND/.ocfs" ] || echo "  waiting for the next power-on: $(cd "$PEND" && ls ./*.hex 2>/dev/null | tr '\n' ' ')"
    klippy info 2>/dev/null | sed 's/^/  Klipper: /'
    return 0
}

case ${1:-} in
klippy-restart) klippy restart ;;
early) early ;;
stage) stage ;;
flash) flash ;;
check) check ;;
status) status ;;
range) hex_range "$2" ;;
*) echo "usage: mcu.sh early|stage|flash|check|status" >&2; exit 2 ;;
esac
