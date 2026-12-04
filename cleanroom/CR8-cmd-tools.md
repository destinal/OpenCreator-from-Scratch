# CR8: `cmd_pwm` and `cmd_jpeg_display`

These two programs are in FlashForge's root file system (`/usr/bin`) as Ingenic prebuilt tools
(Ingenic's "libhardware2" utilities). They are not FlashForge's own, but no source has been
found yet in Ingenic's public X2600 SDK v5.0 (the v2.0 SDK is being checked, docs/plan.md
Q5). If no source turns up, OCFS writes its own from this specification. Both are called by
open-source code, which fixes the interface.

## `cmd_pwm`

Called by Kalico's `klippy/extras/creator5_beeper.py` (GPL-3.0; the Creator 5's buzzer on
PC12) as separate processes; it checks the exit status and shows stderr on failure.

    cmd_pwm config <pin> freq=<hz> max_level=<n> [active_level=0|1] [accuracy_priority=freq|levels]
    cmd_pwm set_level <pin> <level>
    cmd_pwm get_level <pin>
    cmd_pwm set_wc <pin> <high> <low>
    cmd_pwm set_prescale <pin> <prescale>
    cmd_pwm disable <pin>
    cmd_pwm -h | --help

- `<pin>`: Ingenic pin name, lower case (`pc12`): port letter a-e, number 0-31.
- `config` claims the pin's PWM channel and sets its input clock `freq` and the number of
  levels `max_level`; `set_level` sets the duty as level/max_level; `set_wc` sets the high and
  low counts of the waveform directly (in input-clock ticks after the prescaler);
  `set_prescale` sets the prescaler; `disable` stops the output and releases the channel.
- Kalico's sequence (read its source for the exact arguments): `disable pc12`, `config pc12
  freq=50000000 ...`, `set_level pc12 100`, `set_prescale pc12 6`, then `set_wc` per note. It
  notes that the kernel refuses to configure a channel that is already working (EPERM), and that
  the clock measures 8 MHz at its settings: a replacement must reproduce the tone frequencies
  Kalico computes (test below).
- Exit 0 on success, 1 on a usage error, another non-zero value on a driver error, with a
  message on stderr.
- Implementation on OCFS's kernel: the PWM framework (`/sys/class/pwm/pwmchipN/`, export the
  channel PC12 maps to, `period`/`duty_cycle` in ns, `enable`), translating ticks with the
  clock and prescaler above; keep the claimed state in a small file under `/run` so separate
  invocations agree.

Test vectors: `C5_BUZZER FREQUENCY=2500 DURATION=200` on a printer gives a 2.5 kHz tone (measure
with a phone spectrum app or a scope on PC12: period 400 us, about 50 % duty at LEVEL=100);
a second `config` without `disable` fails with a non-zero exit; `disable` then `config` succeeds.

## `cmd_jpeg_display`

Called by OpenCreator's `firmware/bootlogo.sh` (MIT) with one argument, a JPEG file, about 20
times a second during boot, and by the root file system's S10 with `/usr/prog/logo.jpeg`.

    cmd_jpeg_display FILE.jpg

- Decodes the baseline JPEG and draws it on `/dev/fb0` at the top-left of the visible area
  (the framebuffer is 480x800 portrait, 32 bpp B,G,R,A; OpenCreator's frames are 480x800),
  clipping what does not fit; then exits 0. No double buffering needed; must not blank the
  screen first (frames replace each other without flicker).
- Exit non-zero with a message if the file is missing or not a JPEG; the screen is then left
  as it was.
- Must finish a 480x800 frame in well under 50 ms on the X2600 (libjpeg-turbo or libjpeg 9;
  the hardware JPEG decoder is not needed).

Test vectors: draw OpenCreator's `firmware/bootlogo/stage-0.jpg` and compare `/dev/fb0`'s first
480x800x4 bytes with the decoded image (identical pixels, alpha 0xFF); a missing file exits 1
and leaves the framebuffer unchanged.

(The rootfs's S10 also runs `cmd_fb enable /dev/fb0`; OCFS's own init script unblanks the
framebuffer with the standard `FBIOBLANK` ioctl instead.)
