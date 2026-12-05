# The OCFS kernel

`./build.sh kernel modules` builds Linux 5.10.186 for the Creator 5 / Creator 5 Pro from
Ingenic's X2600 SDK v5.0 (`kernel/kernel-5.10`, GPL-2.0) with Ingenic's r6.0.0 toolchain
(GCC 12.1). Output in `out/`: `xImage` (a U-Boot legacy uImage, load and entry 0x80F00000, the
format of FlashForge's kernel partition), `kernel.config`, `System.map`, and `modules/`.

Everything here is GPL-2.0, as the kernel. It is a separate component from OCFS's MIT code.

## How it is made

The approach is that of [c5-kernel-test](https://github.com/FlashForge-C5-Modding-Group/c5-kernel-test)
(GPL-2.0, pinned in `sources.lock`), which matched a kernel to FlashForge's 2.0.7 by symbol
table and booted it on a printer:

1. Ingenic's `x2600_module_base_linux_mmc0_defconfig`.
2. c5-kernel-test's `config/stock.fragment` (what FlashForge's kernel has built in beyond the
   defconfig: ext4, overlayfs, FUSE, exFAT, NTFS, code pages, EHCI/OHCI, CAN, the watchdog...),
   `usb-serial.fragment` and `usb-ethernet.fragment`, read from its pinned checkout.
3. `config/ocfs.fragment` (ours): the version string, `ieee754=relaxed`, `/proc/config.gz`,
   swap and zram, OCFS's device tree, and the SoC drivers built in (below).
4. `olddefconfig`, then a check that no fragment line was dropped (c5-kernel-test's check).

**Version string:** `5.10.186+ SMP preempt mod_unload MIPS32_R5 32BIT`, the same as
FlashForge's kernel, so what OpenCreator expects of the kernel holds. The build stops if the
release is not `5.10.186+`, or if `xImage` is larger than the 8 MiB kernel partition.

**`ieee754=relaxed`** is built into the command line (`CONFIG_CMDLINE`, appended to the SPL's):
Entware's legacy-NaN programs and python-hf's 2008-NaN ones both run. OpenCreator's `devmem`
patch is never needed, and its `01-fixnan.sh` leaves a kernel with `/proc/config.gz` alone.

### Drivers built in instead of FlashForge's modules

FlashForge's kernel leaves the SoC's display, GPIO, I2C, PWM, ADC, watchdog and random-number
drivers to 25 modules in its root file system (`/module_driver/soc_*.ko`, `lcd_*.ko`,
`gpio_backlight.ko`, ...), whose sources are in neither public SDK. OCFS ships none of them:
its kernel has the SDK v5.0's own drivers for the same hardware built in:

| Hardware | Driver (SDK v5.0 or mainline) |
|---|---|
| Display (DPU) and the 480 x 800 LVDS panel | `fb_stage` ingenicfb, with OCFS's panel `src/panel-ocfs-kx070.c` (timing below); two frames: 480 x 1600 virtual, 32 bpp, as stock |
| Backlight on/off, PC14 | mainline `gpio-backlight`, node `backlight_gpio0` (the name stock's scripts use) |
| I2C (touch on I2C0) | `I2C_INGENIC` |
| PWM (buzzer on PC12) | `PWM_INGENIC_V3` through the PWM class (`/sys/class/pwm`), for `cmd_pwm` (CR8) |
| GPIO | the SDK's pinctrl driver (in the defconfig) |
| Watchdog, random numbers | `INGENIC_WDT`, `HW_RANDOM_INGENIC` |
| RS-485 transmit enable (VDS dryer, ttyS3) | the SDK's `ingenic_uart` (`ingenic,rs485-tx-enable-gpios`) |

Not built (unused under OpenCreator): the audio codec, the SAR ADC, the RISC-V remoteproc
(OpenCreator does not start the RISC-V core; CR6 suggests the SDK's remoteproc for a later
plugin), the JPEG codec driver.

### Patches

| Patch | From | Why |
|---|---|---|
| c5-kernel-test `0004-dwc2-split-bulk-in-nak-delay.patch` | c5-kernel-test (pinned checkout) | fewer USB interrupts from full-speed devices behind the board's hub |
| `patches/ocfs-0001-creator5-panel.patch` + `src/panel-ocfs-kx070.c` | ours | the panel in the SDK's panel list |
| `patches/ocfs-0002-extract-cert-without-engine.patch` | ours | builds on hosts whose OpenSSL has no ENGINE API (OpenSSL 4) |

Left out from c5-kernel-test: `0001` and `0002` (SDK v5.0 has both changes; c5-kernel-test
skips them there too); `0003` (sets PC1/PC2 to pull-up inputs at the end of `console_init`
as FlashForge's kernel does, apparently by mistake for its console-mute pin: OCFS's board
needs neither); `0005` (drawing operations for FlashForge's `jzfb` module, which OCFS does
not use: the SDK's ingenicfb has its own).

### Panel timing

From opencreator-os `kernel/patches/0004` (GPL-2.0), read from a running stock printer: 31 MHz
pixel clock, horizontal sync/back/front porch 20/40/40, vertical 8/17/70, VESA 24-bit LVDS
mapping, signal polarities 0. The SDK's X2600 LVDS clock table has the 31 MHz entry.

## The device tree (`dts/ocfs-creator5.dts`, CR7 way C)

Written from documented facts (cleanroom/CR7-board.md's fact table and its sources) on
Ingenic's `x2600.dtsi` and in the form of the SDK's `x2600_module_base_mmc0.dts`. One tree for
both models.

### Compared with FlashForge's

After it was written, the dirty room compared the built tree with the one built into
FlashForge's kernel (2.0.7 and 2.0.8 carry the same), node by node and property by property,
with references resolved to node paths. The comparison's working files stay private; the
results, in our words:

**The same:** UART0 (console), UART2, 3, 4, 5 and 7 on with the same pin groups, UART1 and 6
off; the eMMC controller (8 bits, HS200 at 1.8 V, 25 MHz, soldered, no reset line); the OTG
controller in OTG mode and the second controller as host, both PHYs; both DMA controllers;
I2C3 on with no pins and no clients; the JPEG units, efuse, the RISC-V core and the PDMA's
core; the pin voltages; the RS-485 transmit-enable pin (PC03, high to send).

**Different because OCFS builds the drivers in:** FlashForge's tree has the display controller
off and no nodes for the panel, backlight, touch chip, I2C0, PWM pins or key: those are
FlashForge's out-of-tree modules, set up by module parameters. OCFS describes them:

| Node | OCFS | Checked against stock |
|---|---|---|
| display controller | on, the plain frame-buffer path, two frames | stock's display module is set to the same path and two frames |
| panel | `ocfs,creator5-kx070` | timing from opencreator-os (stock register dump) |
| backlight | `backlight_gpio0` on PC14, high = on, off at start | the same pin, level, name and start state as stock's module |
| I2C0 | PC00/PC01, 400 kHz | the same as stock's I2C module |
| touch | Goodix at 0x14, reset PC08, interrupt PC07, 800 x 480, type A reports | pins, axes, address (0x14, selected at reset) and report protocol as stock's module |
| PWM | PC12 muxed to channel 13 at boot | stock muxes it when the buzzer is configured |
| key | `gpio-keys`, PB11, low when pressed, KEY_POWER2, named `md-gpio-keys`, 20 ms debounce | added after the comparison: stock registers this key from a module; with it the input devices are numbered as on stock (event0 the key, event1 the touch chip); name and debounce as stock's module (docs/flashforge-modules.md) |
| random numbers | on | stock uses a module of its own |

**Different on purpose:** FlashForge's virtual-UART node (`atk,virtual_uart`, its `soc_mcu.ko`'s
`ttyM`) is not there (CR6). The Ethernet MAC and the SPI-flash controller are left enabled by
stock's tree but no driver is ever loaded; OCFS disables them (same effect).

**Taken over after the comparison:** the video decoder (`felix`) on, as stock; no bias on
the RS-485 enable pin, as stock; no `serialN` aliases (stock has none; the UART driver numbers
its ports by the `uartN` aliases of `x2600.dtsi`).

**From the SDK version only** (stock's tree is built on an older `x2600.dtsi`): the SPI nodes'
names, reserved-channel lists on both DMA controllers, the display controller's third
interrupt (MIPI DSI), the ADC's `#io-channel-cells`, the eMMC pin-group layout, two extra pin
groups, and the spelling of "disabled".

## Modules (`out/modules/`)

| File | Source | Notes |
|---|---|---|
| `8821cu.ko` | morrownr/8821cu-20210916 at the commit Ingenic's Buildroot package pins (GPL-2.0), built as that package does | `boot/modules/8821cu/platform_ops.c` (ours) replaces the driver's empty power hooks. It accepts `power_on=PB07` and, as on stock, leaves the pin alone: FlashForge's own 8821cu has no such parameter and nothing on a stock printer drives PB07 (docs/flashforge-modules.md). `power_on_level=1` or `0` drives it, for another board (wait `power_on_delay_ms`, default 50) |
| `gt9xx_touch.ko` | the SDK's `module_drivers/drivers/input/touchscreen/gt9xx_touch` (GPL-2.0) as one module (`boot/modules/gt9xx_touch/Kbuild`) | the chip is described in the device tree; the `gtp_*` parameters OpenCreator passes are FlashForge's driver's, and the kernel ignores them with a warning |
| `soc_mcu.ko` | **not built by this stage yet**: CR6 is clean-room work | `build.sh modules` builds `cleanroom/CR6-soc-mcu/` (a Kbuild and sources) once the clean room has written it; until then OpenCreator's `insmod` fails, which it ignores |

## Proof in the emulator (2026-12-04)

The kernel was written into the active kernel slot of a test printer in the scribbler
emulator (an emulated Creator 5 Pro made from an eMMC image with OpenCreator installed, using
FlashForge's root file system as a test only; OCFS's own root file system is phase 3), with
`8821cu.ko` and `gt9xx_touch.ko` from this build in `/usr/prog/modules`. For the test,
FlashForge's own module set (`/module_driver`, built for FlashForge's kernel) was kept from
loading: on this kernel they register devices under the built-in drivers' names, and the
first failures leave the kernel's device list locked (why: docs/flashforge-modules.md). OCFS's
root file system does not have them. No
speed-ups were used.

Seen: the SPL's command line with `ieee754=relaxed` appended; `/proc/config.gz`; version
`5.10.186+`; ttyS0, 2, 3, 4, 5 and 7; Klipper (Kalico d949eb53) ready with all four boards
(GD32H737, two N32G455, N32G430) through Moonraker; the frame buffer 480 x 1600 virtual, 32
bpp, with GrumpyScreen on the screen; `backlight_gpio0`; the PWM class (channel 13 driven);
`8821cu.ko power_on=PB07` (pin claimed, module powered), `wlan0` joined to the emulator's open
network by OpenCreator; the camera (ustreamer, a JPEG snapshot); Entware's legacy-NaN `git`,
`opkg`, `xz` and python-hf's 2008-NaN Python side by side, with OpenCreator's `01-fixnan.sh`
leaving the kernel alone (no `devmem`); input devices numbered as on stock.

Not yet: **touch.** `gt9xx_touch.ko` loads and claims its pins, but its I2C reads time out
in the emulator: Ingenic's SDK I2C driver reads a register by writing its address and then
issuing read commands, relying on the controller's automatic repeated start when the
direction changes; the emulator's DesignWare I2C model starts a repeated start only for a
command with the RESTART bit set (FlashForge's and Creality's drivers set it). This is an
emulator gap to fix there; the driver is Ingenic's, unchanged. The buzzer's tones need CR8's
`cmd_pwm`; the VDS dryer (RS-485) and USB sticks were not tried.

## What the emulator cannot prove

scribbler's emulated Creator 5 starts Linux in place of the SPL (it reads the `ota` flag and
the kernel partition and passes the SPL's command line): the SPL itself, DDR set-up, real
clock and PLL locking (the LVDS PHY and EPLL), pin multiplexing and electrical levels (which
pins a group really uses, pull-ups, drive strength), the Wi-Fi power pin (the emulated module is
there whatever PB07 does), the panel's picture on glass, and the touch chip's real I2C
address are not checked by a boot in the emulator. They need a printer (phase 7).

