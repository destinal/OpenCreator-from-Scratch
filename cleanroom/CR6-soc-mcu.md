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

## Amendment A1 (dirty room, 2026-12-04)

From a study of FlashForge's module (the usershare build that OpenCreator loads, and the root
file system's builds of kernel packages 2.0.1 to 2.0.8). Facts only. See also
`docs/flashforge-modules.md`.

1. **No virtual UART on a stock printer.** FlashForge's module contains the `ttyM` tty
   driver for the `atk,virtual_uart` node, but its start-up never registers it, in any build.
   A stock printer has no `/dev/ttyM`. The replacement has none either; this is now the
   faithful choice, not a dropped feature.
2. **What loading it does on stock** (in this order):
   - registers a misc character device named `mcu` (`/dev/mcu`, for Ingenic's `cmd_mcu`);
   - takes interrupt 26 for the RISC-V core's messages (a fixed number in FlashForge's
     build, valid only with FlashForge's kernel configuration; **a replacement must not take
     fixed interrupt numbers** - use the SDK's device-tree based drivers if it needs the
     core);
   - with `enable_jtag_debug` non-zero (every caller passes 1): switches pins **PB00, PB01,
     PB02 and PB03 to function 2** (the X2600's GPIO port B registers: interrupt 0, mask 0,
     pattern 1 = 1, pattern 0 = 0 for those four bits), and **clears bit 31 of the
     register at physical address 0x12200FE0**, in the X2600's clock unit for the cores. The
     SDK's RISC-V remoteproc driver reads bit 31 of that register as the RISC-V core's
     state. Nothing on the Creator 5 is connected to PB00-PB03 as far as the device trees
     show (UART1, SPI0, I2C1 and I2C2, which can use them, are off). Function 2 there is not
     one of the SDK's pin groups (it is taken to be the RISC-V core's debug port).
3. **Replacement:** do what item 2 does except the interrupt, through kernel interfaces.
   That means the pin-control or `jzgpio_set_func` interface of the SDK v5.0 kernel for the
   pins (`arch/mips/xburst2/soc-x2600/gpio.c`), and a mapped register for 0x12200FE0. Do it
   only when `enable_jtag_debug` is non-zero. Unloading need not undo it (stock's does not).
   `/dev/mcu` is optional: nothing in OpenCreator opens it.

### Test vectors (added)

| # | Command on OCFS | Expected |
|---|---|---|
| 5 | `insmod soc_mcu.ko enable_jtag_debug=1`, then read port B's function registers | PB00-PB03 in function 2; other port B pins unchanged |
| 6 | the same, then `devmem 0x12200FE0 32` | bit 31 clear |
| 7 | `insmod soc_mcu.ko enable_jtag_debug=0` on a fresh boot | PB00-PB03 and 0x12200FE0 unchanged |
| 8 | `ls /dev/ttyM*` after either | nothing |


### Differential test (dirty room, 2026-12-04)

In the emulated Creator 5. FlashForge's module on FlashForge's kernel, loaded with
`enable_jtag_debug=1`: `/dev/mcu` appears (a misc device), interrupt 26 is taken under the
name `mcu`, there is no `ttyM` and no new tty driver, and a second `insmod` fails with
"File exists". That confirms item 1 and the first two points of item 2. The pin change
and the register write of item 2 are from static study only: the emulator does not model
the registers FlashForge's kernel sets those pins through (reported to scribbler), and
0x12200FE0 reads 0 there before and after.

The replacement of commit 96fa982 on OCFS's kernel:

| Vector | Result |
|---|---|
| 1-4 (the main section's) | pass |
| 5 (PB00-PB03 to function 2, the rest of port B unchanged) | pass |
| 6 (bit 31 of 0x12200FE0 clear) | pass, but proves nothing in the emulator (reads 0 before too) |
| 7 (`enable_jtag_debug=0` changes nothing) | pass |
| 8 (no `ttyM`) | pass |
