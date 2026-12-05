#!/bin/sh
# SPDX-License-Identifier: MIT
# OCFS first boot, the network steps: what OpenCreator's installer fetches from the
# network, on a printer that got OpenCreator from OCFS's seed (install.sh). Started in the
# background by S98ocfsnetwork at every boot while /usr/data/ocfs/network-steps.pending
# exists. It waits for the printer to have a network (Wi-Fi joined on the screen, or a USB
# Ethernet adapter), then runs OpenCreator's own steps, each once:
#
#   dryer      detect-dryer.sh       (no network needed; before Klipper is started again)
#   moonraker  install-moonraker.sh  Moonraker and its Python packages (pip; Pillow and
#                                    streaming-form-data are OCFS's builds in the seed)
#   web        install-web.sh        Mainsail and Fluidd, nginx serving Fluidd
#   entware    install-entware.sh    Entware on /opt with git, gcc, curl ... (the kernel
#                                    patch it would apply never runs: shims/busybox)
#   timelapse  install-timelapse.sh  (its ffmpeg is Entware's)
#   sftp       enable-sftp.sh
#
# A finished step is noted in network-steps.done and not run again; a step that fails is
# tried again after a pause, and at the next boot. Log: /usr/data/ocfs/network-steps.log.
set -u

STEPS=$(cd "$(dirname "$0")" && pwd)
SHARE=${OCFS_SHARE:-/usr/share/ocfs}
I=$SHARE/seed/installer
DATA=/usr/data
OC=$DATA/opencreator
PENDING=$DATA/ocfs/network-steps.pending
DONE=$DATA/ocfs/network-steps.done
LOG=$DATA/ocfs/network-steps.log
LOCK=/tmp/ocfs-network-steps.lock
MR=/usr/prog/moonraker

say() {
    echo "$(date '+%F %T') $*" >> "$LOG"
    echo "ocfs network steps: $*" > /dev/console 2>/dev/null
    return 0
}

[ -f "$PENDING" ] || exit 0
mkdir "$LOCK" 2>/dev/null || exit 0     # one at a time
trap 'rmdir "$LOCK" 2>/dev/null' EXIT
mkdir -p "$DATA/ocfs/tmp" "$DATA/ocfs/backup" "$OC/home"

export OC_PAYLOAD=$I OC_BACKUP=$DATA/ocfs/backup OC_MODE=soc OC_TOUCHSCREEN=yes OC_WEB_UI=fluidd
export OC_UPDATE=0 OC_NAN_ADDR=0
export HOME=$OC/home TMPDIR=$DATA/ocfs/tmp
# the system's tools first (its git and curl know HTTPS); Entware's compiler is called by path
export PATH=$STEPS/shims:$PATH:/opt/bin:/opt/sbin
unset OC_DEMO_ROOT LD_LIBRARY_PATH

# ---- wait: the boot has finished (/etc is bound by app_startup.sh), and the Python package
# index answers over HTTPS (so the clock is right too: Moonraker's packages come from there).
# A question for one page's headers: nothing is downloaded for the test.
online() {
    grep -q ' /etc ' /proc/mounts || return 1
    ip route 2>/dev/null | grep -q '^default' || return 1
    curl -fsSI -m 15 -o /dev/null https://pypi.org/simple/pip/ 2>/dev/null
}
said=
until online; do
    [ -n "$said" ] || { say "waiting for a network (join Wi-Fi on the screen, or plug in a USB Ethernet adapter). Until these steps have run the printer has no Moonraker: the screen says it is waiting for Moonraker, and Klipper stops in its start-up (it is started again when they finish)"; said=1; }
    sleep 15
done
say "the network is up"

# LoopScript's Moonraker loop (startup/scripts/20-msmr.sh) starts Moonraker as soon as its
# environment's python exists, every three seconds: it is paused while Moonraker is installed
msmr_pids() { pgrep -f '20-msmr\.sh' 2>/dev/null; }
pause_moonraker() { for p in $(msmr_pids); do kill -STOP "$p" 2>/dev/null; done; }
resume_moonraker() { for p in $(msmr_pids); do kill -CONT "$p" 2>/dev/null; done; }

after_moonraker() {
    # what 20-msmr.sh does before each start, for the Moonraker it could not find at boot
    for c in opencreator_3mf opencreator_machine opencreator_cancel; do
        ln -sf "$OC/moonraker/$c.py" "$MR/moonraker/moonraker/components/$c.py"
    done
}
after_web() {
    N="/usr/prog/nginx/sbin/nginx -p /usr/prog/nginx -c /usr/prog/nginx/conf/nginx.conf"
    if pidof nginx >/dev/null 2>&1; then $N -s reload; else $N; fi
}

step() {  # NAME COMMAND...
    name=$1; shift
    grep -qx "$name" "$DONE" 2>/dev/null && return 0
    try=1
    while :; do
        say "step $name"
        if "$@" > "$DATA/ocfs/tmp/net-step.out" 2>&1; then rc=0; else rc=$?; fi
        cat "$DATA/ocfs/tmp/net-step.out" >> "$LOG"
        rm -f "$DATA/ocfs/tmp/net-step.out"
        if [ "$rc" = 0 ]; then
            echo "$name" >> "$DONE"; sync
            return 0
        fi
        say "FAILED: step $name (exit $rc, try $try), see $LOG"
        [ "$try" -lt 3 ] || return 1
        try=$((try + 1))
        sleep 120
    done
}

# Klipper is started again (OpenCreator's 10-klipper.sh does it when Klippy ends): after
# Moonraker is there, because without Moonraker Klipper's start-up stopped (the filament
# changer's start-up macro needs Moonraker's database); and for the timelapse macros, when
# nothing is printing.
# Klipper started again so that it finds Moonraker (and later the timelapse macros). Through
# Klipper itself where it answers (FIRMWARE_RESTART: a Klipper that was ready and is simply
# stopped leaves the mainboard's chip shut down, and the next start then ends in "Can not
# update MCU 'mcu' config as it is shutdown"); else OpenCreator's own restart.
restart_klipper() {
    sh "$(dirname "$0")/mcu.sh" klippy-restart >/dev/null 2>&1 ||
        sh "$OC/startup/commands/restart-klipper.sh" >/dev/null 2>&1 || true
}
printing() {
    case $(curl -s -m 5 "http://127.0.0.1:7125/printer/objects/query?print_stats=state" 2>/dev/null |
        sed -n 's/.*"state": *"\([a-z]*\)".*/\1/p') in
    printing|paused) return 0 ;;
    esac
    return 1
}

# Moonraker and the web interface first: they need nothing of Entware's (git and curl are
# the system's, the two compiled packages are in the seed), and with them the printer can
# be used. Then Entware and what needs it (the timelapse's ffmpeg, the SFTP server).
ok=1
step dryer /bin/sh "$I/soc/detect-dryer.sh" || ok=
if ! grep -qx moonraker "$DONE" 2>/dev/null; then
    pause_moonraker
    if step moonraker /bin/sh "$I/soc/install-moonraker.sh"; then
        after_moonraker; resume_moonraker
        say "Moonraker is installed; Klipper is starting again"
        restart_klipper
    else
        resume_moonraker; ok=
    fi
fi
[ -z "$ok" ] || { step web /bin/sh "$I/soc/install-web.sh" fluidd && after_web; } || ok=
# (unpacking Entware's compiler keeps the printer's small computer busy for minutes: not
# while a print runs - the steps themselves run at the lowest priority, S98ocfsnetwork)
while printing; do sleep 60; done
if step entware /bin/sh "$I/common/install-entware.sh"; then
    if [ -n "$ok" ] && ! grep -qx timelapse "$DONE" 2>/dev/null; then
        if step timelapse /bin/sh "$I/soc/install-timelapse.sh"; then
            if printing; then say "the timelapse macros are loaded when Klipper is next started"; else restart_klipper; fi
        else
            ok=
        fi
    fi
    step sftp /bin/sh "$I/common/enable-sftp.sh" || ok=
else
    ok=
fi

rmdir "$DATA/ocfs/tmp" 2>/dev/null
if [ -n "$ok" ]; then
    rm -f "$PENDING"; sync
    say "done: Moonraker, the web interface, the timelapse and Entware are installed"
else
    say "not finished: tried again at the next boot"
fi
