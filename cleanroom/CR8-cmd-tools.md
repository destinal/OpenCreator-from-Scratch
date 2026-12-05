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

## Amendment A1 (dirty room, 2026-12-04): `cmd_pwm`'s channel as the stock PWM driver keeps it

From a study of FlashForge's PWM module (`soc_pwm.ko`, which `cmd_pwm` drives on a stock
printer). Facts only; see also `docs/flashforge-modules.md`.

- **Tick clock: 384 MHz / prescale. VERIFIED** (QUESTIONS.md Q2 said unverified). The stock
  driver sets the PWM block's clock to at most 500 MHz, which from the board's 1152 MHz PLL is
  384 MHz. Kalico's measurements (64 MHz at prescale 6, 8 MHz at prescale 48) and scribbler's
  emulated clock tree give the same. OCFS's kernel (the SDK's PWM driver, which asks for
  400 MHz) gets the same 384 MHz too. The replacement should still convert through
  nanoseconds and not assume the kernel's clock.
- **Pins and channels:** `pb12`-`pb19` are channels 0-7, `pc07`-`pc14` channels 8-15, and
  `pe02` is also channel 10. `pc12` (the buzzer) is channel 13. Any other pin is an error.
- **`config`:** claims the pin, sets the prescale to 1, and chooses the period count for the
  requested `freq`, which is the **output** frequency, not an input clock:
  `period = floor(384 MHz / freq)` ticks. Only if that does not fit in 16 bits does it use a
  prescale `p = floor(period / 65535) + 1` and `period = floor(384 MHz / p / freq)`. With
  `accuracy_priority=levels`, the period is then rounded down to a multiple of `max_level`
  (when it is at least `max_level`). `max_level` must be below 65535. `active_level`
  (default 1) sets the polarity: the output idles at the other level. **`config` fails when
  the channel's output is on** (the error Kalico's beeper sees as EPERM). A channel that is
  claimed but off can be configured again.
- **`set_level L`:** 0 <= L <= `max_level`, else an error. The high time is
  `floor(L x period / max_level)` ticks, at least 1 for L > 0, and the rest of the period is
  low (for `active_level=1`). L = 0 holds the pin steadily at the idle level and L =
  `max_level` steadily at the active level: no edges. The output is switched on.
- **`set_prescale P`:** 1 <= P <= 65535 (larger is clipped). The tick becomes 384 MHz / P.
  Only the clock changes, not the counts. The channel must have been configured.
- **`set_wc H L`:** H ticks at the active level, then L ticks at the idle level (16 bits each),
  from the next period. The channel must have been configured.
- **`enable_channels` / `disable_channels <pin>`:** switch that channel's output on or off
  without releasing it. When off, the pin sits at the idle level.
- **`disable`:** switches the output off and releases the pin. `config` can then claim it
  again.

Test vectors added. They were checked against the stock tool on the emulated printer by
reading the PWM registers. On a printer, put a scope on PC12.

| # | Commands | Expected waveform on PC12 |
|---|---|---|
| 5 | `config pc12 freq=50000000 max_level=300 active_level=1 accuracy_priority=freq`, `set_level pc12 100` | period 7 ticks of 384 MHz (54.86 MHz), high 2 ticks |
| 6 | then `set_prescale pc12 6`, `set_wc pc12 12800 12800`, `enable_channels pc12` | 2.5 kHz, 50 % (25 600 ticks of 64 MHz) |
| 7 | then `set_prescale pc12 48`, `set_wc pc12 16000 16000` | 250 Hz, 50 % (8 MHz ticks) |
| 8 | then `config pc12 freq=1000 max_level=100` without `disable` | non-zero exit (the output is on) |
| 9 | `disable_channels pc12`, then `get_level pc12` | no output on PC12; exit 0; the level printed is high count x `max_level` / the period `config` chose, here 16000 x 300 / 7 = 685714 (stock computes it that way even after `set_wc`; nothing calls `get_level`, so matching it is optional) |

