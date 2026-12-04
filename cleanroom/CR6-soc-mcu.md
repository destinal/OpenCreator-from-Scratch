# CR6: kernel module `soc_mcu.ko`

## What OpenCreator needs

OpenCreator's `firmware/driver.sh` and CR1 run
`insmod /usr/prog/modules/soc_mcu.ko enable_jtag_debug=1` and ignore a failure. Nothing in
OpenCreator, Kalico or the OpenCreator installer uses what the module provides: the
RISC-V core's program loader lines in OpenCreator's `firmwareExe` are commented out. The only
known user is the optional plugin printer-buddy-lite (it runs a program on the X2600's RISC-V
core).

So the minimum is: **a module of that file name that loads on OCFS's kernel and accepts an
integer parameter `enable_jtag_debug`.**

## What FlashForge's module provides (facts, for a fuller replacement)

- Licence GPL (its modinfo says so); built from Ingenic's MCU/RISC-V driver
  (`module_driver/soc/x2600_510/mcu_riscv/` in an Ingenic SDK tree) plus a virtual serial
  port. Being GPL, its source can be requested from FlashForge (open question in
  docs/plan.md).
- Parameter `enable_jtag_debug` (int).
- A misc character device for the X2600's small "MCU" (the PDMA MCU, `ingenic,x2600-mcu` at
  0x13420000, 8 KiB TCSM) and the RISC-V core (`ingenic,x2600-riscv-rproc` at 0x12a00000):
  load a program, start it, exchange messages through shared ring memory. Ingenic's tool
  `cmd_mcu` (`write_firmware FILE`, `bootup`) drives it.
- A tty driver named `ttyM` ("virtual UART"), bound to a device-tree node with compatible
  `atk,virtual_uart`, carrying bytes to and from the program on the RISC-V core.

## Recommended OCFS replacement

Build Ingenic's own drivers from the X2600 SDK v5.0 (GPL-2.0): `module_drivers/drivers/remoteproc/`
(`riscv_remoteproc`, `mcu_remoteproc`, `ingenic_ipc`) give the RISC-V core through the kernel's
standard remoteproc/rpmsg interface. Ship a `soc_mcu.ko` that is a small module of our own
(GPL-2.0): it declares `enable_jtag_debug`, loads, and does nothing else (or loads Ingenic's
driver as a dependency). The virtual UART is dropped (class (d) in docs/inventory.md); a plugin
that wants the RISC-V core uses remoteproc.

## Test vectors

| # | Command on OCFS | Expected |
|---|---|---|
| 1 | `insmod /usr/prog/modules/soc_mcu.ko enable_jtag_debug=1` | exit 0 |
| 2 | the same again | fails with "File exists" (harmless; callers ignore it) |
| 3 | `cat /sys/module/soc_mcu/parameters/enable_jtag_debug` (if the parameter is readable) | `1` |
| 4 | `modinfo` | vermagic of OCFS's kernel, licence GPL |
