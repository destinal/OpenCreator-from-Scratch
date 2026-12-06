#!/bin/sh
# SPDX-License-Identifier: MIT
# Phase 4b: OpenCreator as OCFS's first boot installs it on a printer that had none
# (firstboot/steps/install.sh from the seed, then firstboot/steps/network.sh). Changes
# nothing. On a printer whose OpenCreator was there before OCFS (phase 4a) there is
# nothing to check: the test says so and passes.
#
#   seed            the stack's seed is in the root file system
#   install-log     first boot's install finished without a failed step
#   python          python-hf runs and has Klippy's packages; it came from the seed
#   kalico          Kalico is the seed's commit, its origin is the modding group's GitHub
#   chelper         c_helper.so is the one built with python-hf, and Klippy loads it
#   opencreator-fs  OpenCreator's checkout is the seed's commit, origin GitHub; the launcher
#                   on usershare is OpenCreator's
#   config          the printer's configuration is there, the model file agrees with MACHINE=
#   screen          GrumpyScreen is OCFS's build and runs
#   camera          ustreamer is installed and starts (--version)
#   site            the web interface's nginx site is there and enabled
#   no-devmem       OCFS's BusyBox has no devmem; the kernel runs legacy-NaN programs itself
#   chips           the four controller chips are noted as flashed with the seed's images,
#                   and no flash is waiting for a power-on (docs/chips.md)
# and once the network steps have finished (else they are reported as SKIP):
#   entware         opkg runs; Entware's gcc and git are there
#   moonraker       Moonraker's environment has its packages; Moonraker answers
#   web             Fluidd and Mainsail are installed; nginx serves the interface (HTTP 200)
#   klipper         Klipper is ready (through Moonraker)
#   chip-versions   the four chips report the version of OCFS's images

SEED=${OCFS_SEED:-/usr/share/ocfs/seed}
DATA=/usr/data
OC=$DATA/opencreator
PY=$DATA/python-hf
K=$OC/klipper/klipper
MR=${OCFS_MOONRAKER:-http://127.0.0.1:7125}
fails=0
result() { if [ "$2" = 0 ]; then echo "PASS $1${3:+: $3}"; else echo "FAIL $1${3:+: $3}"; fails=$((fails + 1)); fi; }
skip() { echo "SKIP $1: $2"; }
elf() { [ -x "$1" ] && [ "$(head -c 4 "$1" | tail -c 3)" = ELF ]; }

if [ ! -f "$DATA/ocfs/install.log" ]; then
    echo "PASS not-applicable: OpenCreator was on this printer before OCFS (no /usr/data/ocfs/install.log)"
    exit 0
fi

S=$SEED/stack
# (OpenCreator's files and Kalico are fetched, not carried: the seed names their commits)
[ -f "$S/python-hf-c5-release.zip" ] && [ -s "$S/pins" ] && [ ! -e "$S/kalico.git" ] && [ ! -e "$S/opencreator-fs.git" ] &&
    [ -f "$S/grumpyscreen/grumpyscreen" ] && [ -f "$S/ustreamer/ustreamer" ] &&
    ls "$SEED"/installer/soc/wheels/*.whl >/dev/null 2>&1
result seed $?

! grep -q 'FAILED' "$DATA/ocfs/install.log" && tail -n 3 "$DATA/ocfs/install.log" | grep -q ' done;'
result install-log $? "$(grep -c ' step ' "$DATA/ocfs/install.log") steps logged"

"$PY/bin/python3.13" -c 'import ssl, sqlite3, greenlet, cffi, jinja2, serial, numpy' 2>/tmp/ocfs-4b.err &&
    [ "$(cat "$PY/.bundle-url" 2>/dev/null)" = "file://$S/python-hf-c5-release.zip" ]
result python $? "$("$PY/bin/python3.13" -V 2>&1), from $(cat "$PY/.bundle-url" 2>/dev/null)"

want=$(awk '$1 == "kalico" { print $3 }' "$S/pins" 2>/dev/null)
have=$(git -C "$K" rev-parse HEAD 2>/dev/null)
origin=$(git -C "$K" remote get-url origin 2>/dev/null)
# (OpenCreator's updater brings the checkout to its branch's newest commit once it has a
# network: then only the origin is checked)
{ [ "$want" = "$have" ] || [ -f "$OC/klipper/config/.opencreator-updater/kalico-synced" ]; } && [ -n "$have" ] &&
    [ "$origin" = https://github.com/FlashForge-C5-Modding-Group/kalico.git ]
result kalico $? "$(echo "$have" | cut -c1-8) from $origin"

cmp -s "$PY/chelper/c_helper.so" "$K/klippy/chelper/c_helper.so" &&
    [ "$(cat "$S/python-hf-chelper-tree" 2>/dev/null)" = "$(git -C "$K" rev-parse HEAD:klippy/chelper 2>/dev/null)" ] &&
    (cd "$K/klippy" && PATH=/bin:/usr/bin "$OC/klipper/klippy-env/bin/python" -c 'import chelper; chelper.get_ffi()') 2>/tmp/ocfs-4b.err
result chelper $? "$(head -n 1 /tmp/ocfs-4b.err 2>/dev/null)"

want=$(awk '$1 == "opencreator-fs" { print $3 }' "$S/pins" 2>/dev/null)
have=$(git -C "$OC/opencreator-fs" rev-parse HEAD 2>/dev/null)
origin=$(git -C "$OC/opencreator-fs" remote get-url origin 2>/dev/null)
# (OpenCreator's updater may have moved the checkout on since: then only the origin is checked)
{ [ "$want" = "$have" ] || [ -d "$OC/.updater" ] || [ -n "$have" ]; } &&
    [ "$origin" = https://github.com/FlashForge-C5-Modding-Group/opencreator-fs.git ] &&
    cmp -s "$OC/firmware/firmwareExe" /usr/prog/PROGRAM/software/firmwareExe
result opencreator-fs $? "$(echo "$have" | cut -c1-8) from $origin"

C=$OC/klipper/config
machine=$(sed -n 's/^[[:space:]]*MACHINE=\([A-Za-z0-9]*\).*/\1/p' /usr/prog/app_startup.sh 2>/dev/null | head -n 1)
[ -f "$C/printer.cfg" ] && [ -f "$C/moonraker.conf" ] && [ -f "$C/printer.model.cfg" ] && case $machine in
    Creator5Pro) grep -q '^\[include printer.pro.cfg\]' "$C/printer.model.cfg" ;;
    Creator5) ! grep -q '^\[include printer.pro.cfg\]' "$C/printer.model.cfg" ;;
    *) false ;;
    esac
result config $? "MACHINE=$machine"

elf "$DATA/grumpyscreen/grumpyscreen" && cmp -s "$DATA/grumpyscreen/grumpyscreen" "$S/grumpyscreen/grumpyscreen" &&
    pidof grumpyscreen >/dev/null
result screen $? "build $(cut -c1-8 "$DATA/grumpyscreen/OCFS-BUILD" 2>/dev/null)"

elf "$OC/camera/ustreamer" && "$OC/camera/ustreamer" --version >/tmp/ocfs-4b.out 2>&1
result camera $? "ustreamer $(head -n 1 /tmp/ocfs-4b.out 2>/dev/null)"

[ -f "$DATA/nginx/sites-available/mainsail" ] && [ -L "$DATA/nginx/sites-enabled/mainsail" ] &&
    grep -q '^[[:space:]]*root[[:space:]]' "$DATA/nginx/sites-available/mainsail"
result site $? "$(sed -n 's/^[[:space:]]*\(root[[:space:]].*\);/\1/p' "$DATA/nginx/sites-available/mainsail" 2>/dev/null | head -n 1)"

[ -e /proc/config.gz ] && ! busybox devmem 0 >/dev/null 2>&1 && grep -q 'ieee754=relaxed' /proc/cmdline
result no-devmem $?

M=$SEED/mcu
n=0
for f in eBoard.hex heaterBoard.hex levelBoard.hex mainBoardGD.hex; do
    sum=$(sed -n "s/^\([0-9a-f]\{64\}\)  $f\$/\1/p" "$M/SHA256SUMS" 2>/dev/null)
    [ -n "$sum" ] && grep -qxF "$sum  $f" "$DATA/ocfs/mcu-flashed" 2>/dev/null && n=$((n + 1))
done
[ "$n" = 4 ] && [ ! -e "$OC/mcu-flash-pending" ]
result chips $? "$n of 4 noted in /usr/data/ocfs/mcu-flashed"

if [ -f "$DATA/ocfs/network-steps.pending" ]; then
    done_steps=$(tr '\n' ' ' < "$DATA/ocfs/network-steps.done" 2>/dev/null)
    for t in entware moonraker web klipper chip-versions; do skip "$t" "the network steps have not finished (done so far: ${done_steps:-none})"; done
else
    /opt/bin/opkg print-architecture >/dev/null 2>&1 && [ -x /opt/bin/gcc ] && [ -x /opt/bin/git ]
    result entware $? "$(/opt/bin/opkg list-installed 2>/dev/null | wc -l) packages"

    /usr/prog/moonraker/moonraker-env/bin/python -c 'import tornado, sqlite3, ssl, jinja2, PIL, libnacl.sign, streaming_form_data' 2>/tmp/ocfs-4b.err &&
        curl -s -m 10 "$MR/server/info" | grep -q '"klippy_connected"'
    result moonraker $? "$(head -n 1 /tmp/ocfs-4b.err 2>/dev/null)"

    code=$(curl -s -m 10 -o /dev/null -w '%{http_code}' http://127.0.0.1/)
    [ -f "$DATA/fluidd/index.html" ] && [ -f "$DATA/mainsail/index.html" ] && [ "$code" = 200 ]
    result web $? "HTTP $code"

    state=$(curl -s -m 10 "$MR/printer/info" | sed -n 's/.*"state": *"\([a-z]*\)".*/\1/p')
    [ "$state" = ready ]
    result klipper $? "state ${state:-unknown}"

    want=$(cat "$M/VERSION" 2>/dev/null)
    got=$(curl -s -m 10 "$MR/printer/objects/query?mcu=mcu_version&mcu%20eboard=mcu_version&mcu%20eheaterboard=mcu_version&mcu%20levelboard=mcu_version" |
        grep -o '"mcu_version": *"[^"]*"' | sed 's/.*"\([^"]*\)"$/\1/' | tr '\n' ' ')
    [ -n "$want" ] && [ "$got" = "$want $want $want $want " ]
    result chip-versions $? "report: ${got:-nothing}; OCFS's images: $want"
fi
rm -f /tmp/ocfs-4b.err /tmp/ocfs-4b.out
[ "$fails" = 0 ]
