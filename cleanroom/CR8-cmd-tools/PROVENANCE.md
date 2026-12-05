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
