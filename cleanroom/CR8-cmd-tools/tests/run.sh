#!/bin/sh
# SPDX-License-Identifier: MIT
# CR8 on the target (BusyBox ash): cmd_jpeg_display draws on the real /dev/fb0 and cmd_pwm
# drives the real buzzer channel (PC12, PWM channel 13). One line a vector; exit 0 only when
# all pass. It shows pictures on the screen and beeps; it changes no files outside /tmp and
# /run/cmd_pwm. A buzzer channel Kalico had claimed is claimed again the way Kalico does.
#
# Frame buffer (needs 480x800, 32 bpp; the visible area found from the pan offset and stride):
#   jpeg-test      cr8-test.jpg (ours) drawn: the visible 480x800x4 bytes hash to the decoded
#                  picture's B,G,R,A (alpha 0xFF) hash, computed on the build host with libjpeg
#   jpeg-stage0    OpenCreator's firmware/bootlogo/stage-0.jpg (when installed and the same file
#                  as at the pinned commit): the same comparison (the CR8 specification's vector)
#   jpeg-missing   a missing file: exit 1, frame buffer unchanged
#   jpeg-broken    a file that is not a JPEG: exit 1, frame buffer unchanged
#   jpeg-speed     20 full frames: the average per frame (pass under 50 ms; in an emulator it is
#                  reported as INFO unless OCFS_TEST_STRICT_TIMING=1)
# Afterwards the test picture is left on screen for a screenshot (scribbler) to compare; a
# running touchscreen UI is paused (SIGSTOP) during the test and resumed at the end, so
# OCFS_TEST_HOLD=<seconds> keeps the picture up that long before resuming it.
# Buzzer (CR8's vectors and Kalico's C5_BUZZER sequence):
#   pwm-config     disable, config pc12 freq=50000000 max_level=300 active_level=1
#                  accuracy_priority=freq, set_level 100, set_prescale 6: all exit 0
#   pwm-2500hz     set_wc 12800 12800 + enable_channels: the kernel's pwm13 has period 400000 ns,
#                  duty 200000 ns, enabled; it sounds for 2 s (main measures 2.5 kHz through the
#                  emulator's sound); then set_wc 1 0 + disable_channels: output off
#   pwm-440hz      set_prescale 48, set_wc 9091 9091 (Kalico's counts for 440 Hz): period
#                  2272750 ns +- 1 %, sounds 1 s, then off and prescale 6 again
#   pwm-reconfig   a second config without disable fails (non-zero, not 1); disable then config works
#   pwm-usage      a bad command exits 1
#   pwm-kalico     C5_BUZZER FREQUENCY=2500 DURATION=500 through Moonraker gets a result (skipped
#                  when Moonraker does not answer)

T=/tmp/ocfs-test-cr8.$$
mkdir -p "$T"
# the touchscreen UI would draw over the test pictures: pause it while testing
UI=$(pidof grumpyscreen helix-screen 2>/dev/null)
[ -n "$UI" ] && kill -STOP $UI
trap '[ -n "$UI" ] && kill -CONT $UI; rm -rf "$T"' EXIT INT TERM
HERE=${OCFS_TESTS:-$(dirname "$0")}
MR=${OCFS_MOONRAKER:-http://127.0.0.1:7125}
fails=0
result() { if [ "$2" = 0 ]; then echo "PASS $1${3:+: $3}"; else echo "FAIL $1${3:+: $3}"; fails=$((fails + 1)); fi; }
skip() { echo "SKIP $1${2:+: $2}"; }

TEST_JPG_FB_MD5=a9e05d8f45ce4f402d425f3fd013e053
STAGE0=/usr/data/opencreator/firmware/bootlogo/stage-0.jpg
STAGE0_FILE_MD5=6f260a9ff83449f04b8e44c3dc63653e
STAGE0_FB_MD5=1ba7c066bcedda40d32884e0a7161211

uptime_cs() { awk '{ split($1, a, "."); print a[1] * 100 + a[2] }' /proc/uptime; }

# ---- frame buffer ----
G=/sys/class/graphics/fb0
size=$(cat $G/virtual_size 2>/dev/null); stride=$(cat $G/stride 2>/dev/null)
bpp=$(cat $G/bits_per_pixel 2>/dev/null); pan=$(cat $G/pan 2>/dev/null)
yoff=${pan#*,}; xoff=${pan%,*}
fb_md5() {  # the visible 480x800 area, row by row when the stride is wider than a row
    if [ "$stride" = 1920 ] && [ "${xoff:-0}" = 0 ]; then
        dd if=/dev/fb0 bs=1920 skip="${yoff:-0}" count=800 2>/dev/null | md5sum | cut -d' ' -f1
    else
        y=0
        while [ $y -lt 800 ]; do
            dd if=/dev/fb0 bs=1 skip=$(( (y + ${yoff:-0}) * stride + ${xoff:-0} * 4 )) count=1920 2>/dev/null
            y=$((y + 1))
        done | md5sum | cut -d' ' -f1
    fi
}

if [ ! -e /dev/fb0 ] || [ "$bpp" != 32 ] || [ "${size%,*}" -lt 480 ] 2>/dev/null; then
    for v in jpeg-test jpeg-stage0 jpeg-missing jpeg-broken jpeg-speed; do result $v 1 "no usable /dev/fb0 ($size, $bpp bpp)"; done
else
    cmd_jpeg_display "$HERE/cr8-test.jpg"; rc=$?; got=$(fb_md5)
    [ $rc = 0 ] && [ "$got" = $TEST_JPG_FB_MD5 ]; result jpeg-test $? "exit $rc, hash $got"

    if [ -f $STAGE0 ] && [ "$(md5sum < $STAGE0 | cut -d' ' -f1)" = $STAGE0_FILE_MD5 ]; then
        cmd_jpeg_display $STAGE0; rc=$?; got=$(fb_md5)
        [ $rc = 0 ] && [ "$got" = $STAGE0_FB_MD5 ]; result jpeg-stage0 $? "exit $rc, hash $got"
    else
        skip jpeg-stage0 "OpenCreator's stage-0.jpg not installed or a different version"
    fi

    cmd_jpeg_display "$HERE/cr8-test.jpg"; before=$(fb_md5)
    cmd_jpeg_display "$T/missing.jpg" 2>/dev/null; rc=$?
    [ $rc = 1 ] && [ "$(fb_md5)" = "$before" ]; result jpeg-missing $? "exit $rc"
    echo "this is not a jpeg" > "$T/broken.jpg"
    cmd_jpeg_display "$T/broken.jpg" 2>/dev/null; rc=$?
    [ $rc = 1 ] && [ "$(fb_md5)" = "$before" ]; result jpeg-broken $? "exit $rc"

    s=$(uptime_cs); n=0
    while [ $n -lt 20 ]; do cmd_jpeg_display "$HERE/cr8-test.jpg"; n=$((n + 1)); done
    ms=$(( ($(uptime_cs) - s) * 10 / 20 ))
    if [ $ms -lt 50 ]; then result jpeg-speed 0 "${ms} ms a frame"
    elif [ "${OCFS_TEST_STRICT_TIMING:-0}" = 1 ]; then result jpeg-speed 1 "${ms} ms a frame"
    else echo "INFO jpeg-speed: ${ms} ms a frame (emulated; the 50 ms limit is for the printer)"; fi
fi

# ---- buzzer ----
P=pc12
CH=/sys/class/pwm
chan_dir() { for c in $CH/pwmchip*; do [ -d "$c/pwm13" ] && { echo "$c/pwm13"; return; }; done; }
kalico_had=0; [ -f /run/cmd_pwm/$P ] && kalico_had=1

ok=0
for args in "disable $P" "config $P freq=50000000 max_level=300 active_level=1 accuracy_priority=freq" \
            "set_level $P 100" "set_prescale $P 6"; do
    cmd_pwm $args || { ok=1; echo "  cmd_pwm $args failed"; }
done
result pwm-config $ok

d=$(chan_dir)
cmd_pwm set_wc $P 12800 12800 && cmd_pwm enable_channels $P; rc=$?
per=$(cat "$d/period" 2>/dev/null); duty=$(cat "$d/duty_cycle" 2>/dev/null); en=$(cat "$d/enable" 2>/dev/null)
sleep 2
cmd_pwm set_wc $P 1 0 && cmd_pwm disable_channels $P; rc2=$?
off=$(cat "$d/enable" 2>/dev/null)
[ $rc = 0 ] && [ $rc2 = 0 ] && [ "$per" = 400000 ] && [ "$duty" = 200000 ] && [ "$en" = 1 ] && [ "$off" = 0 ]
result pwm-2500hz $? "period $per ns, duty $duty ns, enable $en then $off"

cmd_pwm set_prescale $P 48 && cmd_pwm set_wc $P 9091 9091 && cmd_pwm enable_channels $P; rc=$?
per=$(cat "$d/period" 2>/dev/null)
sleep 1
cmd_pwm set_wc $P 1 0; cmd_pwm disable_channels $P; cmd_pwm set_prescale $P 6
[ $rc = 0 ] && [ "${per:-0}" -ge 2250000 ] && [ "${per:-0}" -le 2295000 ]; result pwm-440hz $? "period $per ns"

cmd_pwm config $P freq=50000000 max_level=300 2> "$T/err"; rc=$?
cmd_pwm disable $P && cmd_pwm config $P freq=50000000 max_level=300; rc2=$?
[ $rc != 0 ] && [ $rc != 1 ] && [ $rc2 = 0 ]; result pwm-reconfig $? "second config exit $rc ($(cat "$T/err")), after disable exit $rc2"
cmd_pwm disable $P

cmd_pwm no_such_command $P 2>/dev/null; rc=$?
[ $rc = 1 ]; result pwm-usage $? "exit $rc"

if [ $kalico_had = 1 ]; then  # leave the channel as Kalico configured it
    cmd_pwm config $P freq=50000000 max_level=300 active_level=1 accuracy_priority=freq &&
        cmd_pwm set_level $P 100 && cmd_pwm set_prescale $P 6
fi

if curl -s -m 5 "$MR/printer/info" | grep -q '"state": *"ready"'; then
    r=$(curl -s -m 20 -X POST -G --data-urlencode "script=C5_BUZZER FREQUENCY=2500 DURATION=500" "$MR/printer/gcode/script")
    case $r in *'"result"'*) result pwm-kalico 0 ;; *) result pwm-kalico 1 "$r" ;; esac
else
    skip pwm-kalico "Klipper not ready"
fi

cmd_jpeg_display "$HERE/cr8-test.jpg" 2>/dev/null   # leave the picture for a screenshot
[ "${OCFS_TEST_HOLD:-0}" -gt 0 ] && sleep "$OCFS_TEST_HOLD"
echo "CR8: $fails failed"
[ $fails = 0 ]
