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
#   jpeg-j3        amendment A2: cr8-j3.jpg (ours, 200x100) over the test picture: centred at
#                  x 140-339, y 350-449, every other pixel unchanged (hash of the whole area)
#   jpeg-j4        cr8-j4.jpg (ours, 640x900): the picture's x 80-559, y 50-849 shown
#   jpeg-j5        cr8-j5.jpg (ours, 800x480) over the test picture: the picture's x 160-639 at
#                  y 160-639, the rows above and below unchanged
#   jpeg-missing   a missing file: exit 1, frame buffer unchanged
#   jpeg-broken    a file that is not a JPEG: exit 1, frame buffer unchanged
#   jpeg-speed     20 full frames: the average per frame (pass under 50 ms; in an emulator it is
#                  reported as INFO unless OCFS_TEST_STRICT_TIMING=1)
# Afterwards the test picture is left on screen for a screenshot (scribbler) to compare; a
# running touchscreen UI is paused (SIGSTOP) during the test and resumed at the end, so
# OCFS_TEST_HOLD=<seconds> keeps the picture up that long before resuming it.
# Buzzer (amendment A1's vectors 5-9 and Kalico's C5_BUZZER; periods read back from the
# kernel's pwm13 in ns, ticks of 384 MHz / prescale):
#   pwm-v5         disable; config pc12 freq=50000000 max_level=300 active_level=1
#                  accuracy_priority=freq; set_level 100: output on, period 7 ticks (19 ns), high 2
#   pwm-v6         set_prescale 6, set_wc 12800 12800, enable_channels: 2.5 kHz 50 % (400000 /
#                  200000 ns); it sounds 2 s (main measures 2.5 kHz through the emulator's sound)
#   pwm-v7         set_prescale 48, set_wc 16000 16000: 250 Hz 50 % (4000000 / 2000000 ns), 1 s
#   pwm-v8         config pc12 freq=1000 max_level=100 without disable: non-zero exit
#   pwm-v9         disable_channels: output off; get_level prints 685714 (stock's formula)
#   pwm-v10        amendment A2: after vectors 5 and 6, set_wc 1 0 and disable_channels: the
#                  channel is off and holds the pin low, and stays so after set_wc 6400 19200
#                  until enable_channels. Read from the PWM block (0x13610000: enable bits at
#                  +0x08, hold levels at +0x28, bit 13) when the tests' devmem reader is on the
#                  PATH, and from the kernel's pwm13 (enable 0, duty 0) in any case
#   pwm-v11        set_prescale 70000 after a config: exit 0 (clipped), also with counts whose
#                  period is then longer than the kernel takes (clipped to 2147483647 ns)
#   pwm-v12        config freq=100 max_level=255 active_level=0, set_level 64: exit 0, 100 Hz,
#                  the pin low for a quarter (65084 ticks of 384 MHz / 59, 48750 of them high: 7490235
#                  of 9999886 ns); off: hold level high
#   pwm-v13        config PC12 freq=1000 max_level=10, disable PC12: exit 0
#   pwm-reconfig   claimed but off: config works; disable then config works
#   pwm-usage      a bad command exits 1
#   pwm-kalico     C5_BUZZER FREQUENCY=2500 DURATION=500 through Moonraker gets a result (skipped
#                  when Klipper is not ready)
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
J3_FB_MD5=e5b1bc577b221d8441223b72ad779c8a   # cr8-j3.jpg drawn over cr8-test.jpg
J4_FB_MD5=10ce67fd63e1fbd31591844487caf851   # cr8-j4.jpg (covers the screen)
J5_FB_MD5=344310df545592dfac0e919d97fdad14   # cr8-j5.jpg drawn over cr8-test.jpg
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
    for v in jpeg-test jpeg-stage0 jpeg-j3 jpeg-j4 jpeg-j5 jpeg-missing jpeg-broken jpeg-speed; do result $v 1 "no usable /dev/fb0 ($size, $bpp bpp)"; done
else
    cmd_jpeg_display "$HERE/cr8-test.jpg"; rc=$?; got=$(fb_md5)
    [ $rc = 0 ] && [ "$got" = $TEST_JPG_FB_MD5 ]; result jpeg-test $? "exit $rc, hash $got"

    if [ -f $STAGE0 ] && [ "$(md5sum < $STAGE0 | cut -d' ' -f1)" = $STAGE0_FILE_MD5 ]; then
        cmd_jpeg_display $STAGE0; rc=$?; got=$(fb_md5)
        [ $rc = 0 ] && [ "$got" = $STAGE0_FB_MD5 ]; result jpeg-stage0 $? "exit $rc, hash $got"
    else
        skip jpeg-stage0 "OpenCreator's stage-0.jpg not installed or a different version"
    fi

    # amendment A2: pictures are centred; what they do not cover stays
    cmd_jpeg_display "$HERE/cr8-test.jpg"; cmd_jpeg_display "$HERE/cr8-j3.jpg"; rc=$?; got=$(fb_md5)
    [ $rc = 0 ] && [ "$got" = $J3_FB_MD5 ]; result jpeg-j3 $? "exit $rc, hash $got"
    cmd_jpeg_display "$HERE/cr8-j4.jpg"; rc=$?; got=$(fb_md5)
    [ $rc = 0 ] && [ "$got" = $J4_FB_MD5 ]; result jpeg-j4 $? "exit $rc, hash $got"
    cmd_jpeg_display "$HERE/cr8-test.jpg"; cmd_jpeg_display "$HERE/cr8-j5.jpg"; rc=$?; got=$(fb_md5)
    [ $rc = 0 ] && [ "$got" = $J5_FB_MD5 ]; result jpeg-j5 $? "exit $rc, hash $got"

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

attr() { cat "$d/$1" 2>/dev/null; }
cmd_pwm disable $P
cmd_pwm config $P freq=50000000 max_level=300 active_level=1 accuracy_priority=freq &&
    cmd_pwm set_level $P 100; rc=$?
d=$(chan_dir)
[ $rc = 0 ] && [ "$(attr period)" = 19 ] && [ "$(attr duty_cycle)" = 6 ] && [ "$(attr enable)" = 1 ]
result pwm-v5 $? "exit $rc; period $(attr period) ns, duty $(attr duty_cycle) ns, enable $(attr enable)"

cmd_pwm set_prescale $P 6 && cmd_pwm set_wc $P 12800 12800 && cmd_pwm enable_channels $P; rc=$?
per=$(attr period); duty=$(attr duty_cycle); en=$(attr enable)
sleep 2
[ $rc = 0 ] && [ "$per" = 400000 ] && [ "$duty" = 200000 ] && [ "$en" = 1 ]
result pwm-v6 $? "period $per ns, duty $duty ns, enable $en"

cmd_pwm set_prescale $P 48 && cmd_pwm set_wc $P 16000 16000; rc=$?
per=$(attr period); duty=$(attr duty_cycle)
sleep 1
[ $rc = 0 ] && [ "$per" = 4000000 ] && [ "$duty" = 2000000 ]; result pwm-v7 $? "period $per ns, duty $duty ns"

cmd_pwm config $P freq=1000 max_level=100 2> "$T/err"; rc=$?
[ $rc != 0 ]; result pwm-v8 $? "exit $rc: $(cat "$T/err")"

cmd_pwm disable_channels $P; rc=$?; lvl=$(cmd_pwm get_level $P)
[ $rc = 0 ] && [ "$(attr enable)" = 0 ] && [ "$lvl" = 685714 ]; result pwm-v9 $? "enable $(attr enable), get_level $lvl"

# amendment A2. The PWM block's registers, when the tests' read-only devmem is there.
PWM=0x13610000
have_devmem=0; command -v devmem > /dev/null 2>&1 && have_devmem=1
bit13() { echo $(( ($(devmem $((PWM + $1)) 32) >> 13) & 1 )); }
# "off-low" / "off-high" / "on": from the registers, else from the kernel's pwm13
pin_state() {
    if [ $have_devmem = 1 ]; then
        if [ "$(bit13 0x08)" = 1 ]; then echo on
        elif [ "$(bit13 0x28)" = 1 ]; then echo off-high; else echo off-low; fi
    elif [ "$(attr enable)" = 1 ] && [ "$(attr duty_cycle)" != 0 ] && [ "$(attr duty_cycle)" != "$(attr period)" ]; then echo on
    elif [ "$(attr duty_cycle)" = 0 ]; then echo off-low; else echo off-high; fi
}
how="kernel's pwm13 only"; [ $have_devmem = 1 ] && how="PWM block registers"

cmd_pwm disable $P
cmd_pwm config $P freq=50000000 max_level=300 active_level=1 accuracy_priority=freq; rc=$?
d=$(chan_dir); s0=$(pin_state)
cmd_pwm set_level $P 100 && cmd_pwm set_prescale $P 6 && cmd_pwm set_wc $P 12800 12800 &&
    cmd_pwm enable_channels $P || rc=1
s1=$(pin_state)
cmd_pwm set_wc $P 1 0 && cmd_pwm disable_channels $P || rc=1
s2=$(pin_state); en2=$(attr enable); duty2=$(attr duty_cycle)
cmd_pwm set_wc $P 6400 19200 || rc=1
s3=$(pin_state)
cmd_pwm enable_channels $P || rc=1
s4=$(pin_state); per4=$(attr period); duty4=$(attr duty_cycle)
cmd_pwm disable_channels $P || rc=1
s5=$(pin_state)
[ $rc = 0 ] && [ "$s0" = off-low ] && [ "$s1" = on ] && [ "$s2" = off-low ] && [ "$en2" = 0 ] &&
    [ "$duty2" = 0 ] && [ "$s3" = off-low ] && [ "$s4" = on ] && [ "$per4" = 400000 ] &&
    [ "$duty4" = 100000 ] && [ "$s5" = off-low ]
result pwm-v10 $? "($how) after config $s0; tone $s1; set_wc 1 0 + disable_channels $s2 (enable $en2, duty $duty2); set_wc 6400 19200 $s3; enable_channels $s4 ($per4/$duty4 ns); disable_channels $s5"

cmd_pwm set_prescale $P 70000; rc=$?
cmd_pwm set_wc $P 16000 48000 && cmd_pwm enable_channels $P; rc2=$?
per=$(attr period); duty=$(attr duty_cycle)
cmd_pwm disable_channels $P; cmd_pwm set_prescale $P 6
[ $rc = 0 ] && [ $rc2 = 0 ] && [ "$per" = 2147483647 ] && [ "$duty" -ge 536000000 ] && [ "$duty" -le 537000000 ]
result pwm-v11 $? "set_prescale 70000 exit $rc; 64000 ticks at prescale 65535: exit $rc2, period $per ns, duty $duty ns; then $(pin_state)"

cmd_pwm disable $P
cmd_pwm config $P freq=100 max_level=255 active_level=0; rc=$?
d=$(chan_dir); s0=$(pin_state)
cmd_pwm set_level $P 64; rc2=$?
s1=$(pin_state); per=$(attr period); duty=$(attr duty_cycle)
cmd_pwm disable_channels $P; s2=$(pin_state)
cmd_pwm disable $P; s3=$(pin_state)
cmd_pwm config $P freq=1000 max_level=10; d=$(chan_dir); s4=$(pin_state)   # the usual way round again: low
cmd_pwm disable $P
[ $rc = 0 ] && [ $rc2 = 0 ] && [ "$s0" = off-high ] && [ "$s1" = on ] && [ "$per" = 9999886 ] &&
    [ "$duty" = 7490235 ] && [ "$s2" = off-high ] && [ "$s4" = off-low ]
result pwm-v12 $? "($how) config exit $rc: $s0; set_level 64 exit $rc2: $s1, period $per ns, high $duty ns; disable_channels $s2; disable $s3; config active_level=1 $s4"

cmd_pwm config PC12 freq=1000 max_level=10; rc=$?
cmd_pwm disable PC12; rc2=$?
[ $rc = 0 ] && [ $rc2 = 0 ] && [ ! -f /run/cmd_pwm/PC12 ]; result pwm-v13 $? "config PC12 exit $rc, disable PC12 exit $rc2"

cmd_pwm config $P freq=1000 max_level=100; rc=$?
cmd_pwm disable $P && cmd_pwm config $P freq=50000000 max_level=300; rc2=$?
[ $rc = 0 ] && [ $rc2 = 0 ]; result pwm-reconfig $? "config while off exit $rc, after disable exit $rc2"
cmd_pwm disable $P

cmd_pwm no_such_command $P 2>/dev/null; rc=$?
[ $rc = 1 ]; result pwm-usage $? "exit $rc"

if [ $kalico_had = 1 ]; then  # leave the channel as Kalico configured it
    cmd_pwm config $P freq=50000000 max_level=300 active_level=1 accuracy_priority=freq &&
        cmd_pwm set_level $P 100 && cmd_pwm set_prescale $P 6 && cmd_pwm set_wc $P 1 0 &&
        cmd_pwm disable_channels $P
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
