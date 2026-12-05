#!/bin/sh
# SPDX-License-Identifier: MIT
# CR1 on the target (BusyBox ash). Run by ocfs-run-tests from this folder; one line a vector;
# exit 0 only when all pass. It changes nothing on the system: the live checks only read,
# and the script and the model prompt run in a sandbox under /tmp.
#
# Live (the boot that just happened):
#   live-machine   /usr/prog/app_startup.sh read with OpenCreator's sed gives Creator5 or Creator5Pro
#   live-etc       /etc is a bind mount of /usr/prog/etc (listed in /proc/mounts, same inode)
#   live-modules   soc_mcu, 8821cu and gt9xx_touch are loaded; soc_mcu's enable_jtag_debug is 1
#   live-fwexe     a firmwareExe process runs (OpenCreator started)
# Sandbox (app_startup.sh under OCFS_ROOT with stub insmod/mount/reboot/killall/sleep):
#   sb-etc-copy    /usr/prog/etc absent: copied from /etc (links kept), then bound
#   sb-etc-once    /etc already mounted: no second mount
#   sb-restart     firmwareExe dies at once: started again ~5 s later (twice in all)
#   sb-keep        firmwareExe keeps running: started once
#   sb-no-fwexe    firmwareExe missing: modules still loaded, exit 0, under 10 s of sleeps
#   sb-update      control/2.0.1/Update + run.sh: run.sh runs once, log appended, reboot
#   sb-no-update   control/2.0.1 without Update: run.sh not run
# Model (install-app-startup.sh and ocfs-ask-model, sandboxed):
#   model-kept     an existing MACHINE= line is kept, no prompt
#   model-file     /usr/data/ocfs-machine is used, no prompt
#   model-prompt   no model known: ocfs-ask-model (amendment A1) answers from touch events (a
#                  tap while it offers Creator 5 Pro, a tap on the confirmation page; no
#                  positions) -> Creator5Pro, saved to /usr/data/ocfs-machine, and its stderr
#                  said "offering Creator5Pro", "confirm Creator5Pro", "chosen Creator5Pro"
# OCFS_TEST_SCREEN=1: model-prompt uses the real /dev/fb0 and touch screen instead of
# synthetic events and waits up to 300 s for someone to answer it.

SEED=${OCFS_SEED:-/usr/share/ocfs/seed}
TEMPLATE=$SEED/app_startup.sh.in
INSTALL=$SEED/install-app-startup.sh
ASK=$(command -v ocfs-ask-model || echo /usr/bin/ocfs-ask-model)
SED_OC='s/^[[:space:]]*MACHINE=\([A-Za-z0-9]*\).*/\1/p'
fails=0

result() {  # NAME OK(0/1) DETAIL
    if [ "$2" = 0 ]; then echo "PASS $1${3:+: $3}"; else echo "FAIL $1${3:+: $3}"; fails=$((fails + 1)); fi
}

# ---- live ----
m=$(sed -n "$SED_OC" /usr/prog/app_startup.sh 2>/dev/null)
case $m in Creator5|Creator5Pro) result live-machine 0 "$m" ;; *) result live-machine 1 "got '$m'" ;; esac

etc_mnt=$(awk '$2 == "/etc"' /proc/mounts | wc -l)
i1=$(ls -di /etc 2>/dev/null | awk '{print $1}'); i2=$(ls -di /usr/prog/etc 2>/dev/null | awk '{print $1}')
[ "$etc_mnt" = 1 ] && [ -n "$i1" ] && [ "$i1" = "$i2" ]
result live-etc $? "mounts=$etc_mnt inode /etc=$i1 /usr/prog/etc=$i2"

missing=
for mod in soc_mcu 8821cu gt9xx_touch; do [ -d /sys/module/$mod ] || missing="$missing $mod"; done
jtag=$(cat /sys/module/soc_mcu/parameters/enable_jtag_debug 2>/dev/null)
[ -z "$missing" ] && [ "$jtag" = 1 ]
result live-modules $? "missing:${missing:- none}; enable_jtag_debug=$jtag"

running=0
for c in /proc/[0-9]*/cmdline; do
    case $(tr '\0' ' ' 2>/dev/null < "$c") in *PROGRAM/software/firmwareExe*) running=1 ;; esac
done
[ $running = 1 ]; result live-fwexe $?

# ---- sandbox ----
T=/tmp/ocfs-test-cr1.$$
rm -rf "$T"; mkdir -p "$T"
trap 'rm -rf "$T"' EXIT INT TERM
SLEEP=$(command -v sleep)

new_root() {  # a fresh sandbox root in $R with stubs in $R/.stubs
    R=$T/root$1; mkdir -p "$R/.stubs" "$R/etc/init.d" "$R/proc/1" "$R/usr/prog/modules" "$R/usr/data" \
        "$R/usr/prog/PROGRAM/software"
    echo ocfs > "$R/etc/hostname"; ln -s hostname "$R/etc/hostlink"
    printf '/dev/root / squashfs ro 0 0\n' > "$R/proc/mounts"
    for s in insmod sync reboot killall; do
        printf '#!/bin/sh\necho "%s $*" >> "$OCFS_ROOT/log"\n' "$s" > "$R/.stubs/$s"
    done
    cat > "$R/.stubs/mount" <<'EOF'
#!/bin/sh
echo "mount $*" >> "$OCFS_ROOT/log"
for a; do dst=$a; done
echo "ocfs ${dst#$OCFS_ROOT} ext4 rw 0 0" >> "$OCFS_ROOT/proc/mounts"
EOF
    printf '#!/bin/sh\necho "sleep $1" >> "$OCFS_ROOT/log"\nexec %s 1\n' "$SLEEP" > "$R/.stubs/sleep"
    chmod 755 "$R/.stubs/"*
    sed 's/@MACHINE@/Creator5Pro/' "$TEMPLATE" > "$R/usr/prog/app_startup.sh"
}

fake_fwexe() {  # REGISTER(0/1): a firmwareExe that logs, and shows in the fake /proc if asked
    cat > "$R/usr/prog/PROGRAM/software/firmwareExe" <<EOF
#!/bin/sh
echo started >> "\$OCFS_ROOT/fwexe.log"
if [ $1 = 1 ]; then mkdir -p "\$OCFS_ROOT/proc/\$\$"; printf 'sh\\000/usr/prog/PROGRAM/software/firmwareExe\\000' > "\$OCFS_ROOT/proc/\$\$/cmdline"; fi
EOF
    chmod 755 "$R/usr/prog/PROGRAM/software/firmwareExe"
}

run_sb() {
    OCFS_ROOT=$R PATH=$R/.stubs:$PATH sh "$R/usr/prog/app_startup.sh" > "$R/out" 2>&1
    rc=$?
    $SLEEP 1   # background copies finish
    return $rc
}
count() { c=$(grep -c "$1" "$2" 2>/dev/null); echo "${c:-0}"; }

new_root 1; fake_fwexe 1; run_sb
[ "$(cat "$R/usr/prog/etc/hostname" 2>/dev/null)" = ocfs ] && [ -L "$R/usr/prog/etc/hostlink" ] &&
    grep -q "mount -o bind $R/usr/prog/etc $R/etc" "$R/log" && [ "$(awk '$2 == "/etc"' "$R/proc/mounts" | wc -l)" = 1 ]
result sb-etc-copy $?

new_root 2; mkdir -p "$R/usr/prog/etc"; echo "x /etc ext4 rw 0 0" >> "$R/proc/mounts"; run_sb
[ "$(count '^mount' "$R/log")" = 0 ] && [ "$(awk '$2 == "/etc"' "$R/proc/mounts" | wc -l)" = 1 ]
result sb-etc-once $?

new_root 3; fake_fwexe 0; run_sb
n=$(count started "$R/fwexe.log"); [ "$n" = 2 ]; result sb-restart $? "started $n times"

new_root 4; fake_fwexe 1; run_sb
n=$(count started "$R/fwexe.log"); [ "$n" = 1 ]; result sb-keep $? "started $n times"

new_root 5; start=$(cut -d. -f1 /proc/uptime); run_sb; rc=$?; end=$(cut -d. -f1 /proc/uptime)
slept=$(awk '/^sleep/ {s += $2} END {print s + 0}' "$R/log")
[ $rc = 0 ] && [ "$(count '^insmod' "$R/log")" = 3 ] && [ "$slept" -le 10 ]
result sb-no-fwexe $? "exit $rc, $(count '^insmod' "$R/log") insmod, sleeps ${slept}s, took $((end - start))s"

new_root 6; fake_fwexe 1; d=$R/usr/prog/PROGRAM/control/2.0.1; mkdir -p "$d" "$R/usr/data/logs"
printf 'echo ran >> "$OCFS_ROOT/ran"\necho out-of-run\n' > "$d/run.sh"; : > "$d/Update"; echo before > "$R/usr/data/logs/control_run.log"
run_sb
[ "$(count ran "$R/ran")" = 1 ] && [ "$(cat "$R/usr/data/logs/control_run.log")" = "before
out-of-run" ] && grep -q '^reboot' "$R/log" && [ ! -s "$R/fwexe.log" ]
result sb-update $?

new_root 7; d=$R/usr/prog/PROGRAM/control/2.0.1; mkdir -p "$d"; printf 'echo ran >> "$OCFS_ROOT/ran"\n' > "$d/run.sh"
run_sb
[ ! -f "$R/ran" ] && ! grep -q '^reboot' "$R/log"; result sb-no-update $?

# ---- model ----
install_model() {  # ASK-COMMAND
    OCFS_ROOT=$R sh "$INSTALL" "$TEMPLATE" "$1" > "$R/install.out" 2>&1
}
printf '#!/bin/sh\necho asked >> "%s/asked"\necho Creator5Pro\n' "$T" > "$T/ask-stub"; chmod 755 "$T/ask-stub"

new_root 8; printf '#!/bin/sh\n  MACHINE=Creator5\n' > "$R/usr/prog/app_startup.sh"; rm -f "$T/asked"
install_model "$T/ask-stub"
[ "$(sed -n "$SED_OC" "$R/usr/prog/app_startup.sh")" = Creator5 ] && [ ! -f "$T/asked" ] &&
    grep -q insmod "$R/usr/prog/app_startup.sh"
result model-kept $?

new_root 9; rm -f "$R/usr/prog/app_startup.sh" "$T/asked"; echo Creator5 > "$R/usr/data/ocfs-machine"
install_model "$T/ask-stub"
[ "$(sed -n "$SED_OC" "$R/usr/prog/app_startup.sh")" = Creator5 ] && [ ! -f "$T/asked" ]
result model-file $?

# touch events: struct input_event, little-endian; its time is two longs (4 bytes each on the
# 32-bit target, 8 on a 64-bit host)
case $(uname -m) in x86_64|aarch64|mips64*) TIMEBYTES=16 ;; *) TIMEBYTES=8 ;; esac
ev() {  # TYPE CODE VALUE
    v=$3; [ "$v" -lt 0 ] && v=$((v + 4294967296))
    head -c $TIMEBYTES /dev/zero
    printf "$(printf '\\%03o\\%03o' $(($1 & 255)) $(($1 >> 8)))"
    printf "$(printf '\\%03o\\%03o' $(($2 & 255)) $(($2 >> 8)))"
    printf "$(printf '\\%03o\\%03o\\%03o\\%03o' $((v & 255)) $((v >> 8 & 255)) $((v >> 16 & 255)) $((v >> 24 & 255)))"
}
tap() {  # a press and its release (A1: where does not matter)
    { ev 3 57 0; ev 1 330 1; ev 0 0 0; ev 3 57 -1; ev 1 330 0; ev 0 0 0; } >> "$T/touch"
}
said() {  # TEXT: wait up to 20 s for ocfs-ask-model's stderr line "ocfs-ask-model: TEXT"
    w=0; until grep -qx "ocfs-ask-model: $1" "$R/install.out" 2>/dev/null; do
        [ $w -ge 20 ] && return 1; $SLEEP 1; w=$((w + 1))
    done
}

new_root 10; rm -f "$R/usr/prog/app_startup.sh"
if [ "${OCFS_TEST_SCREEN:-0}" = 1 ]; then
    echo "INFO model-prompt: touch the screen while it asks CREATOR 5 PRO?, then again to confirm"
    install_model "$ASK" & pid=$!
    n=0; while kill -0 $pid 2>/dev/null && [ $n -lt 300 ]; do $SLEEP 1; n=$((n + 1)); done
    kill $pid 2>/dev/null
else
    dd if=/dev/zero of="$T/fb" bs=1920 count=800 2>/dev/null; : > "$T/touch"
    # the prompt's pid is kept, so a prompt left waiting (it has no timeout) is stopped below
    printf '#!/bin/sh\nOCFS_FB=%s OCFS_FB_GEOM=480x800 OCFS_TOUCH=%s %s &\necho $! > %s/ask.pid\nwait $!\n' \
        "$T/fb" "$T/touch" "$ASK" "$T" > "$T/ask-synthetic"
    chmod 755 "$T/ask-synthetic"
    install_model "$T/ask-synthetic" & pid=$!
    # each tap a second after its page appeared (past the 200 ms settle time)
    said "offering Creator5Pro" && $SLEEP 1 && tap && said "confirm Creator5Pro" && $SLEEP 1 && tap
    n=0; while kill -0 $pid 2>/dev/null && [ $n -lt 20 ]; do $SLEEP 1; n=$((n + 1)); done
    kill $pid "$(cat "$T/ask.pid" 2>/dev/null)" 2>/dev/null
fi
got=$(sed -n "$SED_OC" "$R/usr/prog/app_startup.sh" 2>/dev/null); saved=$(cat "$R/usr/data/ocfs-machine" 2>/dev/null)
if [ "${OCFS_TEST_SCREEN:-0}" = 1 ]; then
    case $got in Creator5|Creator5Pro) [ "$saved" = "$got" ] ;; *) false ;; esac
else
    [ "$got" = Creator5Pro ] && [ "$saved" = Creator5Pro ] && grep -qx "ocfs-ask-model: chosen Creator5Pro" "$R/install.out"
fi
result model-prompt $? "app_startup.sh says '$got', ocfs-machine says '$saved'"

echo "CR1: $fails failed"
[ $fails = 0 ]
