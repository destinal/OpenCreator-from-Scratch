# Clean-room parts

OCFS ships nothing of FlashForge's. Where OpenCreator (or Kalico, which OpenCreator runs)
relies on something that exists only as a FlashForge program, script or data file, OCFS
replaces it in two steps:

1. **Dirty room.** Someone who has read the FlashForge original writes a behavioural
   specification: what goes in, what comes out, what a caller can observe, with test vectors.
   Specifications state facts in our own words. They contain no FlashForge code, no
   decompiled or disassembled text and no quoted text from the originals. The dirty room's own
   notes (what was read, and from where) stay private.
2. **Clean room.** A separate implementer who has never seen the originals writes the
   replacement from the specification alone, and keeps a short record of what they consulted.

The specifications below are the dirty room's output. Where a fact comes from an open source
(OpenCreator, MIT; Kalico, GPL-3.0; Ingenic's SDK and U-Boot, GPL-2.0; a vendor datasheet),
the specification names that source: those facts can be checked without the dirty room.

## Status

| Id | Part | Replaces | Who needs it | Spec | Implementation |
|---|---|---|---|---|---|
| CR1 | Start-up script `/usr/prog/app_startup.sh` | FlashForge's start-up script (rootfs S99 runs it) | OpenCreator's `driver.sh`, `10-klipper.sh`, updater (`MACHINE=`); `/etc` bind mount; module loading; starting `firmwareExe` | [CR1-startup.md](CR1-startup.md) (amendment A1: the model question; Q1) | [CR1-startup/](CR1-startup/): `app_startup.sh.in`, `install-app-startup.sh`, `ocfs-ask-model` (the model prompt); `ocfs-ask-model` implemented to A1 (the models offered in turn, no touch positions; Q15 open); host vectors pass (M1-M17 too), on-target test written |
| CR2 | The `/usr/prog` (usershare) layout and `/usr/prog/etc` | FlashForge's program partition contents | OpenCreator's scripts, updater and installer steps | [CR2-usershare.md](CR2-usershare.md) | [CR2-usershare/](CR2-usershare/): `usershare-setup.sh`; host vectors pass, on-target test written |
| CR3 | Default calibration files `firmwareRes/config/{extruder,zoffset,test}.json` | FlashForge's per-printer factory data | Kalico's `creator5_toolchanger` | [CR3-firmwareres.md](CR3-firmwareres.md) | [CR3-firmwareres/](CR3-firmwareres/): `firmwareres-defaults.sh`; host vectors pass, on-target tests written (and `tests/CR3-print/`) |
| CR4 | Board flasher `IAPCommand` (eBoard, heaterBoard, levelBoard) | FlashForge's `IAPCommand` | OpenCreator's `oc-mcu-flash` and updater (MCU updates) | [CR4-iap.md](CR4-iap.md) (amendments A1, A2) | [CR4-iap/](CR4-iap/): `IAPCommand`, implemented to A2 (1030-byte frames, 8N1; a gap in the HEX file sent as 0xFF), host tests pass (A1's frame vectors and exchanges A-E, A2's F-I, against a stand-in board); on-target pending |
| CR5 | Mainboard flasher `ISPCommand` | FlashForge's `ISPCommand` | the same | [CR5-isp.md](CR5-isp.md) (amendment A1; Q7) | [CR5-isp/](CR5-isp/): `ISPCommand` (AN3155), implemented to A1 with the owner's decision of 2026-12-04 (the original's pin steps and 500 ms holds, BOOT0 low and a reset after a failure too, GPIOs unexported), host tests pass (vectors 2-11 against a simulated bootloader); on-target pending |
| CR6 | Kernel module `soc_mcu.ko` | FlashForge's build of Ingenic's MCU/RISC-V driver with a virtual UART added | OpenCreator's `driver.sh` loads it (and ignores a failure) | [CR6-soc-mcu.md](CR6-soc-mcu.md) | [CR6-soc-mcu/](CR6-soc-mcu/): with `enable_jtag_debug` set, PB00-PB03 to function 2 and bit 31 of 0x12200FE0 cleared (amendment A1); no interrupt, no device (`build.sh modules` builds it); on-target test written |
| CR7 | The Creator 5 board description (device tree) | FlashForge's built-in device tree | the kernel | [CR7-board.md](CR7-board.md) (way C decided) | written from facts, not clean-room: `boot/kernel/dts/ocfs-creator5.dts` |
| CR8 | `cmd_pwm` and `cmd_jpeg_display` | Ingenic prebuilt tools in FlashForge's rootfs (no source found yet) | Kalico's `creator5_beeper` (buzzer), OpenCreator's `bootlogo.sh` | [CR8-cmd-tools.md](CR8-cmd-tools.md) (amendments A1, A2) | [CR8-cmd-tools/](CR8-cmd-tools/): `cmd_pwm` (with Kalico's `enable_channels`/`disable_channels`) and `cmd_jpeg_display` (libjpeg), implemented to A2 (the pin idle whenever the channel is off, `set_prescale` clipped, `active_level=0`, pin names in either case; pictures centred), host tests pass (vectors 5-13 against a model of the SDK's PWM driver, J1-J8); on-target pending |
| CR9 | Four small files of the boot stage (SPL): `spl_gpt_partition.c`, `spl_auto_args_mem.c`, `pllsetting.c`, `check_socid.c` | Four files of Ingenic's U-Boot SPL (X2600 SDK v5.0) that carry no licence header | the SPL OCFS builds | [CR9-spl.md](CR9-spl.md) (CR-SPL-1 to CR-SPL-4) | [CR9-spl/](CR9-spl/): the four files, GPL-2.0-or-later; host tests pass (each lookup; both worked examples, kilobyte mode, high memory; the exact register sequences against recording models of the clock unit and the EFUSE block, a PLL that never locks); questions CR9-0 to CR9-4 answered in [CR9-answers.md](CR9-answers.md) and applied (the DDR id fix, the EFUSE start bit by read-modify-write, 65 535 lock polls; the four PLL console lines of today's SPL left out); the emulator test (the SPL reaches the kernel with today's clock rates and DDR path) pending |
| CR10 | The boot stage's kernel-slot choice and kernel load (`spl_ota_slot.c`), on U-Boot's own GPL MMC driver | The slot logic of Ingenic's eMMC file in the SPL (no licence header); the rest of that file is replaced by U-Boot's GPL `sdhci.c`/`jz_sdhci.c`/`mmc_spl.c`/`spl_mmc.c` with OCFS's patches (`boot/spl/patches/`, GPL) | the SPL OCFS builds | [CR10-spl.md](CR10-spl.md) | [CR10-spl/](CR10-spl/): `spl_ota_slot.c`, GPL-2.0-or-later, 364 bytes of code in the real build (the whole SPL 22 240 of 22 528 bytes); host tests pass (both slots, the flag's prefix rule, a failed flag read, a missing partition, the exact reads, no fall-back); questions CR10-1 to CR10-4 answered in [CR10-answers.md](CR10-answers.md); a read error of the kernel now stops the boot (today it goes on); the emulator test pending |

Not clean-room work, but also new in OCFS (our own, written from scratch or open sources):
the boot logo (`/usr/prog/logo.jpeg`), nginx's main configuration, the first-boot scripts,
and the `.ingenic` packer.

## Dropped (FlashForge-only, not needed under OpenCreator)

FlashForge's screen program `firmwareExe` and its libraries, `klipperDaemon`, `checkEboard`,
`moonrakerDaemon`, FlashForge's Klipper fork, the RISC-V core's program `libmcu-bare.bin`,
the camera firmware updater and camera firmware, FlashForge's USB-stick update path
(`unTar`, `runFirmwareExe.sh`), `sys_start.sh`, `freecach.sh`, `wakeup_level`, the factory
test script, FlashForge's MCU firmware (`*.hex`, replaced by OpenCreator's Kalico builds), the
3MF sample models, fonts and pictures. See [../docs/inventory.md](../docs/inventory.md), class (d).

## Rules for the clean room

- Read only this folder, the open sources each specification names, and vendor documents.
- Do not read FlashForge's firmware archives, OTA packages, a printer's eMMC, or the dirty
  room's notes.
- Keep `PROVENANCE.md` beside the implementation: what you read, and when.
- Questions to the dirty room and their answers: [QUESTIONS.md](QUESTIONS.md).
- Each part has `host-tests/` (Python, on the build host: `make test` in its folder) and
  `tests/run.sh` (BusyBox, on the printer or in scribbler; a `DESTRUCTIVE` file marks the ones
  that flash, rewrite calibration or print). Builds: each folder's Makefile (`make`,
  `make install` with the rootfs stage's variables); CR6 is a Kbuild built by `build.sh modules`.
- Licence of the implementations: MIT, except a kernel module (GPL-2.0, as the kernel) and
  the SPL files of CR9 (GPL-2.0-or-later, as the U-Boot tree they are compiled into).
