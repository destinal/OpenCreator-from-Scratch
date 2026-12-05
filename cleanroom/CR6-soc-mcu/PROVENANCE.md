# Provenance: CR6 soc_mcu.ko

Implementer: the OCFS clean-room agent (an AI model working for the project), 2026-12-04.

I never saw FlashForge's original of this part: no FlashForge binary, script, firmware, OTA
package, printer image or dump, and none of the dirty room's notes. I did not run any
FlashForge program. I worked only from the material below.

## Specification

- `cleanroom/CR6-soc-mcu.md` at OCFS commit af2ab17, amended at 99d9404 (A1), and `cleanroom/README.md` at f4033db.
- Answers to my questions, recorded in `cleanroom/QUESTIONS.md` (none).

## Other material read

- The OCFS kernel tree (Ingenic X2600 SDK v5.0, Linux 5.10.186, GPL-2.0), used only to build
  the module against (`build.sh` kernel output). The module is a minimal module of my own.

## Tests

- On the build host: built against OCFS's kernel output; `modinfo` showed licence GPL,
  vermagic `5.10.186+ SMP preempt mod_unload MIPS32_R5 32BIT` (the same as the other OCFS
  modules), and the parameter `enable_jtag_debug` (int).
- `tests/run.sh`: the same behaviour checked on the target (BusyBox ash, the OCFS test
  contract main relayed from the rootfs job). The dirty room compares the results with the
  originals; I get only pass or fail.

## Amendment A1 (2026-12-04)

- `cleanroom/CR6-soc-mcu.md` amendment A1 at OCFS commit 99d9404 (what loading does; vectors 5-8).
- Ingenic's X2600 SDK v5.0 kernel (GPL-2.0), for the interfaces A1 names:
  `arch/mips/xburst2/soc-x2600/gpio.c` (`jzgpio_set_func`, the port register offsets),
  `arch/mips/xburst2/soc-x2600/include/soc/gpio.h` (`GPIO_PORT_B`, `GPIO_FUNC_2`),
  `include/soc/base.h` (`GPIO_IOBASE` 0x13601000, ports 0x1000 apart, used by the on-target
  test) and the pinctrl node in `module_drivers/dts/x2600.dtsi`.
- The module now sets PB00-PB03 to function 2 and clears bit 31 of 0x12200FE0 when
  `enable_jtag_debug` is non-zero. It takes no interrupt and registers no device.
