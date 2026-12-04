# CR7: the Creator 5 board description (device tree)

**Decided (Q3): way C.** Written as `boot/kernel/dts/ocfs-creator5.dts`; its comparison with
FlashForge's tree is in `boot/kernel/README.md`. (The background below is kept.) FlashForge's kernel has its device tree
built in; Linux device trees are part of the kernel's GPL-2.0 source, so FlashForge's is GPL
too, but it is FlashForge-authored data that we only have in compiled form. Three ways:

| Way | What | Provenance | Licence |
|---|---|---|---|
| A | `dts/creator5_stock.dts` from [c5-kernel-test](https://github.com/FlashForge-C5-Modding-Group/c5-kernel-test): FlashForge's built-in DTB decompiled, byte-identical when rebuilt | FlashForge's data, decompiled | GPL-2.0 (as the kernel) |
| B | `kernel/dts/creator5pro.dts` from [opencreator-os](https://github.com/FlashForge-C5-Modding-Group/opencreator-os): written for Ingenic's 6.6 SDK "from the device tree the stock kernel runs on", on Ingenic's `x2600.dtsi`, every difference marked DEVIATION | rewritten from FlashForge's data | GPL-2.0 |
| C | OCFS's own, written from Ingenic's `module_drivers/dts/x2600/x2600_module_base_mmc0.dts` (SDK v5.0, GPL-2.0) and the fact table below | facts only | GPL-2.0 |

The dirty room recommends **C**, with A as the reference to diff against in the emulator and on
a printer: a device tree is mostly hardware facts, and the fact table is short. B is a good
second choice and is already proven on a printer (on kernel 6.6).

## Fact table (for way C)

Sources: opencreator-os `docs/printer-facts.md` (GPL-2.0, "Observed"), OpenCreator's configs and
scripts (MIT), and FlashForge's device tree (dirty room). Pin names are Ingenic's
(`PA`..`PE`, Linux GPIO number = 32 x port + pin).

| Function | Facts |
|---|---|
| CPU | X2600 (XBurst2, two cores), 800 MHz; console UART0 at 115200 on its PE pin group (`uart0_pe`) |
| Memory | given by the SPL's `mem=` arguments; no `/memory` node; 0x0EC00000-0x0FFFFFFF reserved (16 MiB `rmem` for the framebuffer, 4 MiB `rtos_size` for the RISC-V core) by the command line |
| Serial ports | ttyS2 = UART2 on `uart2_pd` (mainboard GD32H737, 460800); ttyS3 = UART3 on `uart3_pb` (VDS dryer, RS-485, transmit enable on PC3 active high); ttyS4 = UART4 on `uart4_pb` (heaterBoard, 230400); ttyS5 = UART5 on `uart5_pb` (eBoard, 460800); ttyS7 = UART7 on `uart7_pc` (levelBoard, 230400). UART1 and UART6 off. Aliases keep `serialN` = UARTN |
| eMMC | MSC0, 8-bit, HS200 at 1.8 V, non-removable, max 25 MHz (0x17D7840) as configured, no reset GPIO |
| USB | OTG controller 0x13500000 `dr_mode = "otg"` (nothing attached; the boot ROM's USB boot uses it); host controller 0x13540000 `dr_mode = "host"`: an internal hub (05e3:0610) with the RTL8821CU Wi-Fi (0bda:c811), the UVC camera (05a3:9230) and the front USB socket; both PHYs with external VBUS detection |
| Wi-Fi power | PB07, driven by the Wi-Fi driver's `power_on=PB07` parameter; active level high (assumed by opencreator-os, not confirmed) |
| Touch | Goodix GT9xx on I2C0, reset PC08, interrupt PC07, 800x480 coordinates, 2 points, version 0x4 (OpenCreator driver.sh parameters) |
| Display | 480x800 portrait framebuffer (virtual 480x1600, 32 bpp, B,G,R,A), panel "KX070" over the DPU, backlight GPIO PC14 (`backlight_gpio0`); pixel clock 31 MHz and porches per opencreator-os `kernel/patches/0004` |
| Buzzer | PWM on PC12 (OpenCreator `printer.base.cfg` `[creator5_beeper] channel: pc12`) |
| Heartbeat LED | PC11 (gpio 75) |
| PDMA | both controllers on; the second (0x13420000) is the MCU's, channels 0-1 reserved for it |
| RISC-V core | `ingenic,x2600-riscv-rproc` at 0x12A00000 (and 0x13640000), enabled |
| Ethernet MAC | present in the SoC, not used on the board (off) |
| Other | I2C3 on, no clients; audio codec and AIC on (unused); JPEG codec, rotator, efuse, DTRNG, CAN (off) |
| Boot contract | no `/chosen` bootargs: the SPL passes the command line; FlashForge's kernel built-in commandline appends nothing; OCFS adds `ieee754=relaxed` (kernel built-in extension) |

## Test vectors

Boot OCFS's kernel in scribbler's emulated Creator 5 and on a printer, then compare with the
same checks on FlashForge's kernel: `ls /dev/ttyS*` (0,2,3,4,5,7), Klipper connects all four
boards, `/sys/class/backlight/backlight_gpio0`, touch events on `/dev/input/event*`, `wlan0`
appears after the Wi-Fi module loads, `/dev/video0` from the camera, the buzzer sounds
(`C5_BUZZER`), the dryer answers on ttyS3.
