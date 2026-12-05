# Provenance: CR8 cmd_pwm and cmd_jpeg_display

Implementer: the OCFS clean-room agent (an AI model working for the project), 2026-12-04.

I never saw the originals. That means no Ingenic or FlashForge `cmd_pwm` or `cmd_jpeg_display`
binary, no FlashForge root file system, and none of the dirty room's notes. I ran no such
program. I worked only from the material below.

## Specification

- `cleanroom/CR8-cmd-tools.md` at OCFS commit af2ab17, amended at 99d9404 (A1), and `cleanroom/README.md` at f4033db.
- `cleanroom/QUESTIONS.md`: Q2 (`enable_channels`/`disable_channels`, the 384 MHz / prescale
  clock, UNVERIFIED) and Q3 (libjpeg comes from the rootfs build).

## Other material read

- Kalico (GPL-3.0), `FlashForge-C5-Modding-Group/kalico` at d949eb53,
  `klippy/extras/creator5_beeper.py`. I read the commands it runs and its tone arithmetic,
  which the host tests restate to check pitches. No Kalico code is in `cmd_pwm.c`.
- OpenCreator (MIT), opencreator-fs at 9e4954a3: `firmware/bootlogo.sh` (how
  `cmd_jpeg_display` is called) and `firmware/bootlogo/stage-0.jpg` (the test picture; its
  hashes are in `tests/run.sh`).
- Ingenic's X2600 SDK v5.0 kernel (GPL-2.0), the PWM driver `drivers/pwm/pwm-ingenic-v3.c` and
  `dts/x2600-pinctrl.dtsi` / `x2600.dtsi`. They give the PWM pins and channels (PB12-PB19 ->
  0-7, PC7-PC14 -> 8-15, PE2 -> 10) and show that the driver takes the standard PWM class.
- The OCFS board device tree `boot/kernel/dts/ocfs-creator5.dts` (PC12 = channel 13).
- The libjpeg API (its public documentation and `jpeglib.h`), and the Linux frame buffer and
  PWM-class sysfs documentation.
- `tests/cr8-test.jpg` is a picture I generated (gradients and colour squares).

## Tests

- `host-tests/`: the specification's vectors run on the build host, with simulators, sandboxes
  and fakes that I wrote from the specification and public documents.
- `tests/run.sh`: the same behaviour checked on the target (BusyBox ash, the OCFS test
  contract main relayed from the rootfs job). The dirty room compares the results with the
  originals; I get only pass or fail.

## Amendment A1 (2026-12-04)

- `cleanroom/CR8-cmd-tools.md` amendment A1 at OCFS commit 99d9404. It verifies the tick
  clock, and sets `config`'s period choice, `set_level`, `set_prescale` clipping, `set_wc`
  limits, when `config` is refused, `get_level`'s formula, and vectors 5-9 (in `host-tests/`
  and `tests/run.sh`). I read nothing else for it.

## Amendment A2 (2026-12-04)

- `cleanroom/CR8-cmd-tools.md` amendment A2 at OCFS commit cde5ed0 (the dirty room's
  differential results and vectors 10-13 and J1-J8), with `cleanroom/README.md`,
  `cleanroom/QUESTIONS.md`, `docs/test-plan.md` (the on-target test contract) and
  `rootfs/README.md` (the tests' read-only `devmem`) at the same commit. I did not read
  `docs/flashforge-modules.md`, which A1 and the commit message mention: it is the dirty
  room's analysis.
- Ingenic's X2600 SDK v5.0 kernel (GPL-2.0, public; the tree `build.sh` unpacks):
  `module_drivers/drivers/pwm/pwm-ingenic-v3.c` (`ingenic_pwm_config`, `ingenic_pwm_enable`,
  `ingenic_pwm_disable`, `ingenic_pwm_free`, `ingenic_pwm_set_polarity`, the probe's defaults
  and limits, the `finish_level` attribute), `module_drivers/include/pwm-ingenic-v3.h` (two
  register offsets), and Linux 5.10's `drivers/pwm/core.c` (`pwm_apply_state`). From them:
  the driver stops the channel for a duty of 0 % or 100 % and sets the hold level, which then
  stays; the class refuses a duty or an enable while the period is 0; the driver takes the
  period as an `int` of nanoseconds. `host-tests/test_cr8.py`'s `SdkDriver` is my model of
  that, in my own words; no SDK code is in `cmd_pwm.c` or the tests.
- What changed in `cmd_pwm`: while the channel is off the kernel's duty is the idle one, so
  the hold level is the idle level (vector 10); a period beyond the kernel's longest is
  clipped (vector 11); `active_level=0` is made from swapped counts and a 100 % idle duty,
  without the kernel's polarity (vector 12); the pin name is taken in either case
  (vector 13). `cmd_jpeg_display` centres the picture (J3-J5).
- `tests/cr8-j3.jpg`, `cr8-j4.jpg` and `cr8-j5.jpg` are pictures I generated (stripes, a
  frame, two diagonals, a square), and the hashes in `tests/run.sh` are of Pillow's (libjpeg's)
  decoding of them laid over `cr8-test.jpg`.
- Not copied from stock, as A2 lists them and calls them unimportant: the exit status 255,
  and what the six commands do after `disable`.

## The fourth byte (2026-12-04, after the on-target run)

- Main relayed the on-target result (public test names only): the pictures' blue, green and
  red bytes and their placement were exact, the fourth byte of each pixel was 0x00, and
  OCFS's kernel reports the frame buffer as `rgba 8/16,8/8,8/0,0/0` (no alpha field).
- I read the specification again (`cleanroom/CR8-cmd-tools.md` at cde5ed0: "32 bpp B,G,R,A",
  "alpha 0xFF", A2 item 2) and nothing else. `cmd_jpeg_display` now sets every bit of a
  32-bit pixel that is not red, green or blue, with or without an alpha field; a host test
  uses a stand-in frame buffer that reports none (`QUESTIONS.md` Q14).
