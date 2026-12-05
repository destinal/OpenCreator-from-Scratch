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


## Amendment A2 (dirty room, 2026-12-04): differential test results; the buzzer pin between tones; pictures are centred

From running the stock tools (on FlashForge's kernel) and the replacements of commit 96fa982
(on OCFS's kernel; `cmd_jpeg_display` also on FlashForge's) in the emulated Creator 5, with
the same commands, and comparing the PWM block's registers and `/dev/fb0`. Facts only.

### `cmd_pwm`

1. **The pin is low whenever the channel is off (`active_level=1`).** This repeats A1's
   "when off, the pin sits at the idle level", and it holds on stock after **any** counts,
   in particular after the pair Kalico's beeper ends every tone with: `set_wc pc12 1 0`,
   then `disable_channels pc12`. On stock the channel's hold level (the PWM block's
   register + 0x28, one bit per channel; the SDK driver calls it the finish level) is 0
   from `config` on and never changes, and its start level (+ 0x24) is 1.
2. **Why the replacement fails this on the SDK's PWM driver** (public:
   `module_drivers/drivers/pwm/pwm-ingenic-v3.c`, `ingenic_pwm_config`). That driver does
   not program a duty of 0 % or 100 %. It switches the channel off and sets the hold level
   to the level asked for: low for 0 %, **high for 100 %**. The hold level stays until the
   next duty is written. `set_wc pc12 1 0` is a 100 % duty, so the buzzer pin is left
   **high** until the next tone, through `disable_channels`. On a printer that is a steady
   voltage on the buzzer between tones.
   The replacement must make sure the hold level is the idle level before it reports
   `disable_channels` or `disable` done, and after a `set_wc` whose result is not a real
   waveform while the channel is meant to be off. Ways with that driver: write a duty of 0
   before switching the channel off; or use its `finish_level` attribute. A `set_wc H 0`
   (and `set_wc 0 L`) while the channel is on may hold the pin steady at that level, as
   stock does through the pin; what matters is the level once the channel is off.
3. **`set_prescale` above the largest divider is clipped and succeeds** (A1 said so; seen:
   70000 puts 65535 in the divider register, which holds the prescale minus 1, and exits 0). The replacement fails instead, because the period it
   then asks the kernel for is too long. If the kernel cannot give the period, clip to the
   longest it can.
4. **`active_level=0`.** Stock: start level 0, hold level 1, and the two counts change
   places, so the pin idles high. The replacement cannot do it on OCFS's kernel: the kernel
   refuses a polarity before a period is set, and the SDK driver's polarity call stores the
   setting for channel 0 whichever channel was asked (`ingenic_pwm_set_polarity`). Make the
   inverted output from the counts and the hold level instead. Nothing in OpenCreator uses
   `active_level=0`: optional.
5. **Smaller differences** (none matters to a caller in OpenCreator):
   - Stock takes the pin name in either case (`PC12`). The replacement takes lower case only.
   - Stock exits 255 on every error and 0 for `-h`; no arguments at all is an error.
   - After `disable`, stock's `set_level`, `set_wc` and `set_prescale` fail, but
     `enable_channels` and `disable_channels` still succeed (and `enable_channels` switches
     the output on with whatever counts are there), and `get_level` prints a number without
     meaning. The replacement refuses all six, which is the safer reading.
   - `config` with `max_level=65535`, a pin without PWM (`pa01`), and `set_level` above
     `max_level` fail on both. `config pb12` works on both.
   - The replacement goes through nanoseconds, so its divider and counts differ from stock's
     for the same waveform, and a count can differ by one tick (seen: 1 in 51 199).

New vectors (PWM block at 0x13610000: the channel's enable bit in + 0x08, hold level in
+ 0x28, bit 13 for `pc12`):

| # | Commands | Expected |
|---|---|---|
| 10 | vector 5 and 6, then `set_wc pc12 1 0`, `disable_channels pc12` | channel off **and** hold level 0 (PC12 low); it stays so after a following `set_wc pc12 6400 19200` until `enable_channels` |
| 11 | after a `config`: `set_prescale pc12 70000` | exit 0; the slowest tick the divider gives (stock: register value 65535) |
| 12 | `config pc12 freq=100 max_level=255 active_level=0`, `set_level pc12 64` (optional) | exit 0; 100 Hz, low for a quarter of the period; pin high when off |
| 13 | `config PC12 freq=1000 max_level=10`, `disable PC12` (optional) | exit 0 |

### `cmd_jpeg_display`

1. **The picture is centred, not put at the top-left.** Stock draws a picture of W x H
   with its top-left corner at ((480 - W) / 2, (800 - H) / 2), each division rounded toward
   zero. A larger picture is cropped evenly on both sides (a 481 x 801 picture starts at
   0, 0). Pixels outside the picture are left as they were. For OpenCreator's 480 x 800
   frames this is the same as top-left. The main section's "at the top-left" is corrected
   by this.
2. **Only the first 480 x 800 of `/dev/fb0` is written;** the second frame of the
   buffer, the pan position and the blank state are not touched. Alpha is 0xFF. (Both tools.)
3. **Pixel values.** For a picture without chroma subsampling (4:4:4) stock's pixels equal
   libjpeg's to within 1 in one channel, in under 0.1 % of the pixels. For a 4:2:0
   picture (OpenCreator's logo frames are 4:2:0) stock interpolates the colour planes in a
   way that is neither libjpeg's default ("fancy") nor its plain doubling. On
   `stage-0.jpg` the two tools differ in 4.8 % of the pixels by at most 9 in a channel; on
   a test picture with hard colour edges by much more, at the edges only. What stock does
   exactly was not worked out, and the replacement need not copy it: **the main section's
   vector "identical pixels" is against libjpeg's decoding, not against stock.**
4. **Other inputs.** A progressive JPEG is drawn by both. A truncated file: both draw the
   rows that decode and exit 0. A grey-scale JPEG: stock draws wrong colours, the
   replacement draws it correctly (keep that). Missing file: stock exits 255; not a JPEG:
   1; no argument: 255; both leave the screen as it was. With two file arguments stock
   draws the first and exits 0 (the replacement refuses; either is fine).
5. **Speed** in the emulator: 65 ms a frame for stock, 71 ms for the replacement (not a
   measure of the real chip).

New vectors (before each, draw a plain 480 x 800 picture so that untouched pixels show):

| # | Picture | Expected |
|---|---|---|
| J1 | 480 x 800, 4:4:4 | `/dev/fb0`'s first frame equals libjpeg's decoding (stock: within 1) |
| J2 | 480 x 800, 4:2:0 | the same against libjpeg (stock differs, see 3) |
| J3 | 200 x 100 | picture at x 140-339, y 350-449; all other pixels unchanged |
| J4 | 640 x 900 | the picture's x 80-559, y 50-849 shown |
| J5 | 800 x 480 | the picture's x 160-639 shown at y 160-639; rows above and below unchanged |
| J6 | 481 x 801 | the picture's top-left 480 x 800 shown |
| J7 | missing file; a file that is not a JPEG | non-zero exit, screen unchanged |
| J8 | a JPEG cut off in the middle | exit 0, the decoded rows drawn |

### Differential results (stock tool against the replacement of 96fa982)

| Test | Result |
|---|---|
| `cmd_pwm` vectors 5, 6, 7 (waveforms), 8 (refused while on), 9 | pass |
| `cmd_pwm` steady level at `set_level` 0 and `max_level` | pass |
| `cmd_pwm` vector 10 (pin low between Kalico's tones) | **FAIL**: hold level left 1 after `set_wc pc12 1 0` |
| `cmd_pwm` vector 11 (`set_prescale` clipped) | **FAIL**: non-zero exit |
| `cmd_pwm` vector 12 (`active_level=0`, optional) | **FAIL**: `config` refused |
| `cmd_pwm` vector 13 (upper-case pin, optional) | **FAIL**: refused |
| `cmd_jpeg_display` J1, J7, J8 | pass |
| `cmd_jpeg_display` J2 | pass against libjpeg; differs from stock as item 3 says |
| `cmd_jpeg_display` J3, J4, J5 (centring) | **FAIL**: drawn at the top-left |
| `cmd_jpeg_display` J6 | pass |

The emulator shows the PWM block's registers but not the pin: vector 10 was read from the
hold-level bit. A scope on PC12 of a real printer is the final check.
