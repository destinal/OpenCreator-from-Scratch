#!/bin/sh
# SPDX-License-Identifier: MIT
# OCFS first boot, the stack: OpenCreator on a printer whose user data has none (a printer
# that ran FlashForge's firmware until now, or an erased one). Run by firstboot.sh's step
# `stack`, early in the boot, with no network: OpenCreator's file tree and its Kalico come
# from the two repositories fetch.sh put on userdata (/usr/data/ocfs/fetch: the pinned
# commits, fetched from their upstream; the package does not carry them, docs/plan.md Q55),
# everything else from the seed in the root file system (/usr/share/ocfs/seed, built by
# build.sh from pinned sources).
#
# OpenCreator's own installer steps do the work wherever they can (the seed's installer/,
# the pinned touchscreen-installer as it is), pointed at those instead of GitHub:
#
#   python      install-python.sh      python-hf from the seed's release zip
#   loopscript  install-loopscript.sh  OpenCreator's files, cloned from the fetched commit
#   kalico      install-stack.sh       Kalico cloned from the fetched commit, its environment,
#                                      the printer's configuration; c_helper.so is the one
#                                      built with python-hf (prebuilt-gcc), not compiled here
#   screen      GrumpyScreen, built by OCFS
#   camera      ustreamer, built by OCFS
#   web         the web interface's nginx site, where the printer has none
#
# What needs a network (Entware, Moonraker and its Python packages, the web interfaces,
# timelapse, SFTP) is left to network.sh, which S98ocfsnetwork starts at every boot until
# it has finished: this script leaves the note for it (network-steps.pending).
#
# Every step can run again. Exit 0 when all of them worked.
set -u

STEPS=$(cd "$(dirname "$0")" && pwd)
SHARE=${OCFS_SHARE:-/usr/share/ocfs}
SEED=$SHARE/seed
STACK=$SEED/stack
I=$SEED/installer
REPOS=${OCFS_FETCHED:-/usr/data/ocfs/fetch}
DATA=/usr/data
OC=$DATA/opencreator
LOG=$DATA/ocfs/install.log
FS_URL=https://github.com/FlashForge-C5-Modding-Group/opencreator-fs.git
KALICO_URL=https://github.com/FlashForge-C5-Modding-Group/kalico.git
failed=

say() { echo "ocfs install: $*"; echo "$(date '+%F %T') $*" >> "$LOG"; }

# OpenCreator's steps print "STAGE ..." for what they do and "ERROR ..." when they stop:
# those lines go to the console, everything goes to the log
oc_step() {  # NAME COMMAND...
    name=$1; shift
    say "step $name"
    if "$@" > "$DATA/ocfs/tmp/step.out" 2>&1; then rc=0; else rc=$?; fi
    cat "$DATA/ocfs/tmp/step.out" >> "$LOG"
    sed -n 's/^\(STAGE\|ERROR\|WARN\) /    /p' "$DATA/ocfs/tmp/step.out"
    rm -f "$DATA/ocfs/tmp/step.out"
    [ "$rc" = 0 ] || { say "FAILED: step $name (exit $rc), see $LOG"; failed="$failed $name"; }
    return "$rc"
}

put() {  # SRC DEST MODE: through a temporary file
    mkdir -p "$(dirname "$2")" && cp "$1" "$2.ocfs-new" && chmod "$3" "$2.ocfs-new" && mv "$2.ocfs-new" "$2"
}

mkdir -p "$DATA/ocfs/tmp" "$DATA/ocfs/backup" "$OC/home"
[ -d "$STACK" ] && [ -d "$I" ] || { say "FAILED: this root file system has no stack seed ($STACK)"; exit 1; }
[ -d "$REPOS/opencreator-fs.git" ] && [ -d "$REPOS/kalico.git" ] ||
    { say "FAILED: OpenCreator's files and Kalico are not fetched yet ($REPOS)"; exit 1; }

# what OpenCreator's steps read
export OC_PAYLOAD=$I OC_BACKUP=$DATA/ocfs/backup OC_MODE=soc OC_TOUCHSCREEN=yes OC_WEB_UI=fluidd
export OC_UPDATE=0 OC_NAN_ADDR=0
export HOME=$OC/home TMPDIR=$DATA/ocfs/tmp
unset OC_DEMO_ROOT

# ---- python-hf
oc_step python env OC_PYTHON_HF_URL="file://$STACK/python-hf-c5-release.zip" /bin/sh "$I/soc/install-python.sh"

# ---- OpenCreator's files (LoopScript, its checkout for the updater)
if oc_step loopscript env OC_FS_REPO="file://$REPOS/opencreator-fs.git" /bin/sh "$I/common/install-loopscript.sh"; then
    # the checkout is the one OpenCreator's updater and Moonraker pull from GitHub later
    git -C "$OC/opencreator-fs" remote set-url origin "$FS_URL" || failed="$failed loopscript-origin"
fi

# ---- Kalico, its environment, the configuration
# c_helper.so is not compiled here (the compiler comes with Entware, later): the one built
# with python-hf is handed out by prebuilt-gcc, when it was built from the same sources: the
# seed says which klippy/chelper folder (git's name for its content) python-hf's was built
# from, and the fetched Kalico must have that very folder.
PYHF=$DATA/python-hf
want=$(git --git-dir="$REPOS/kalico.git" rev-parse HEAD:klippy/chelper 2>/dev/null)
have=$(cat "$STACK/python-hf-chelper-tree" 2>/dev/null)
[ -f "$PYHF/chelper/c_helper.so" ] || have=
fresh_cfg=; [ -e "$OC/klipper/config/printer.cfg" ] || fresh_cfg=1
if [ -n "$want" ] && [ "$want" = "$have" ]; then
    if oc_step kalico env OC_KALICO_REPO="file://$REPOS/kalico.git" OC_KALICO_BRANCH=something \
        OC_FS_REPO="file://$REPOS/opencreator-fs.git" \
        ENTWARE_GCC="$STEPS/prebuilt-gcc" OCFS_PREBUILT_CHELPER="$PYHF/chelper/c_helper.so" \
        /bin/sh "$I/soc/install-stack.sh"; then
        git -C "$OC/klipper/klipper" remote set-url origin "$KALICO_URL" || failed="$failed kalico-origin"
        # OpenCreator's updater merges later configuration updates into printer.cfg from the
        # version the file came from. A printer.cfg this install just made came from the
        # checkout's template: that is noted for the updater now, where it keeps such notes.
        # (Without it the updater finds a printer.cfg that OpenCreator's plugin manager has
        # added a line to since, has nothing to compare with, and reports a conflict.)
        T=$OC/opencreator-fs/fs/usr/data/config/printer.cfg
        B=$OC/klipper/config/.opencreator-updater/base
        if [ -n "$fresh_cfg" ] && [ -f "$T" ] && [ ! -e "$B/printer.cfg" ]; then
            mkdir -p "$B" && cp "$T" "$B/printer.cfg" || failed="$failed updater-base"
        fi
    fi
else
    say "FAILED: python-hf's c_helper.so is built from klippy/chelper '${have:-none}', the fetched Kalico has '${want:-none}'"
    failed="$failed kalico"
fi

# ---- the screen and the camera streamer, OCFS's builds
if put "$STACK/grumpyscreen/grumpyscreen" "$DATA/grumpyscreen/grumpyscreen" 755 &&
    cp "$STACK/grumpyscreen/COMMIT" "$DATA/grumpyscreen/OCFS-BUILD"; then
    say "GrumpyScreen $(cut -c1-8 "$STACK/grumpyscreen/COMMIT") (built by OCFS)"
else
    say "FAILED: cannot install GrumpyScreen"; failed="$failed screen"
fi
if put "$STACK/ustreamer/ustreamer" "$OC/camera/ustreamer" 755; then
    say "ustreamer $(cut -c1-8 "$STACK/ustreamer/COMMIT") (built by OCFS)"
else
    say "FAILED: cannot install ustreamer"; failed="$failed camera"
fi

# ---- the web interface's site for nginx: a printer that ran FlashForge's firmware has
# one on userdata, which stays (as under OpenCreator's installer); an erased one gets OCFS's
SITE=$DATA/nginx/sites-available/mainsail
if [ ! -f "$SITE" ]; then
    put "$SEED/userdata/nginx/sites-available/mainsail" "$SITE" 644 && say "nginx: OCFS's site file" ||
        { say "FAILED: cannot write $SITE"; failed="$failed web"; }
fi
mkdir -p "$DATA/nginx/sites-enabled" "$DATA/nginx/conf.d"
ln -sf /usr/data/nginx/sites-available/mainsail "$DATA/nginx/sites-enabled/mainsail"

# ---- what OpenCreator's installer records about the install (the screen chosen)
if [ ! -f "$OC/install.json" ] && [ -d "$OC" ]; then
    printf '{\n  "mode": "soc",\n  "touchscreen": "yes",\n  "web_ui": "fluidd",\n  "installed_by": "OCFS %s"\n}\n' \
        "$(cat /etc/ocfs-version 2>/dev/null)" > "$OC/install.json"
fi

rmdir "$DATA/ocfs/tmp" 2>/dev/null
sync
if [ -n "$failed" ]; then
    say "not finished (failed:$failed)"
    exit 1
fi
: > "$DATA/ocfs/network-steps.pending"
# the fetched repositories have done their work: the checkouts now point at their upstream
[ -n "${OCFS_FETCHED:-}" ] || rm -rf "$REPOS"
sync
say "done; Moonraker, the web interface and Entware follow once the printer has a network"
exit 0
