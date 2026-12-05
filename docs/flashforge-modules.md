# FlashForge's kernel modules and what OCFS does instead

FlashForge's Creator 5 firmware leaves much of the X2600's hardware to out-of-tree kernel
modules. This page says what each of them does, how it differs from the driver in Ingenic's
public X2600 SDK for the same hardware, and what OCFS does in its place. It is written from
a dirty-room study (static analysis of the modules, with the emulated printer as a check).
It contains facts only: names, parameters, pins, registers and behaviour, in our words. No
FlashForge code or text is reproduced.

**In short:** OCFS loads none of FlashForge's modules. Its kernel has Ingenic's SDK v5.0
drivers for the same hardware built in. FlashForge's modules must never be loaded on OCFS's
kernel: several register devices under the same names as the built-in drivers, and the first
of them takes the kernel down (below). A few pin states that FlashForge's modules set on a
stock printer are copied into OCFS's device tree.

## Where they are

| Place | Modules | Loaded by |
|---|---|---|
| root file system `/module_driver/` (from FlashForge's kernel package) | 25: `soc_*`, `utils`, `rmem_manager`, `gpio_backlight`, `gpio_regulator`, `keyboard_gpio_add`, `lcd_*`, `gt9xx_touch`, `tsc2007_touch`, `rtl8188fu`, `x2600_510_icodec_sound_card` | `S10jpeg_display_shell` (`utils`, `gpio_backlight`), `S11module_driver_default` -> `driver_default_init_script.sh` and one `.sh` per module with its parameters |
| usershare `/usr/prog/module/` (kernel package `module/`) | `lcd.sh`, `lcd_kx070_u1.ko`, `lcd_st7701s.ko` | `driver_default_init_script.sh` runs `lcd.sh` in place of `lcd_kx070.sh` when it exists |
| usershare `/usr/prog/modules/` (software package) | `soc_mcu.ko`, `8821cu.ko`, `gt9xx_touch.ko`, sometimes `cst8xx_touch.ko` | `app_startup.sh`, and under OpenCreator its `driver.sh` |

Loading order in the root file system: `rmem_manager`, `soc_gpio`, `soc_pwm`,
`soc_fb_layer_mixer`, `soc_fb`, `gpio_regulator`, `soc_dtrng`, the panel, `soc_i2c`,
`keyboard_gpio_add`, `soc_aic`, `soc_icodec`, `soc_adc`, `soc_watchdog`,
`x2600_510_icodec_sound_card`. `lcd_fw050`, `lcd_st7789v_4line_spi`, `tsc2007_touch`,
`rtl8188fu`, `soc_mac_driver` and the root file system's own `soc_mcu` and `gt9xx_touch` are
shipped but not loaded.

**Versions.** In FlashForge's public kernel packages 2.0.1 to 2.0.8 the loader scripts and
every module parameter are the same. The modules changed in 2.0.6 (`gt9xx_touch`), 2.0.7
(`gt9xx_touch`, `lcd_kx070`, `rmem_manager`, `soc_aic`, `soc_fb`, `soc_fb_layer_mixer`,
`soc_gpio`, `soc_mac_driver`, `soc_mcu`, `soc_pwm`, `tsc2007_touch`, `utils`) and 2.0.8
(`gt9xx_touch` only). The usershare `module/` folder is the same in all of them. The
root file system's `rtl8188fu.ko` is a real RTL8188FU driver in 2.0.1, 2.0.7 and 2.0.8. In
2.0.6 it is a copy of the 8821cu driver. No script loads it.

**Source.** The `soc_*`, `utils`, `rmem_manager`, `lcd_*`, `gpio_*` and `keyboard_gpio_add`
modules come from Ingenic's separate "module_driver" tree for the X2600 (the paths built into
the modules say `module_driver/soc/x2600_510/...`). That tree is in neither public SDK
(v2.0 of 2023-09-06, v5.0 of 2025-11-15): both have only its `md_export` helper. So there is
no SDK source to diff these against line by line. The comparison below is with the SDK's
in-tree driver for the same hardware, which is what OCFS builds. `gt9xx_touch`,
`keyboard_gpio_add`, `tsc2007_touch` and `soc_mac_driver` are adaptations of well-known open
drivers (Goodix's reference driver, the kernel's gpio-keys, tsc2007 and stmmac) with module
parameters in place of a device tree. `8821cu` is Realtek's vendor driver.

## Why loading them on OCFS's kernel locks it up

Seen on OCFS's kernel in the emulator (boot/kernel/README.md, "Proof"), and explained by the
modules' start-up code:

1. `soc_pwm` registers a platform device named `ingenic-pwm` itself, with no device-tree
   node and no resources, and then a driver of the same name. OCFS's kernel has the SDK's
   PWM driver built in, and that driver is also called `ingenic-pwm`. The platform bus pairs
   them by name, so the built-in driver probes FlashForge's device. It looks up a
   device-tree node that does not exist and faults on a NULL pointer, while the device is
   being added. `insmod` dies and the module is left half-loaded.
2. `soc_fb` does the same with `ingenic-fb`, the name of the SDK's display driver. The
   built-in driver refuses the device. Then FlashForge's driver cannot register because the
   name is taken, and the module's start-up fails. But it does not unregister the device it
   added first. That device lives in the module's memory, which the kernel then frees.
3. The next device added to the platform bus (`gpio_regulator`'s) walks over the freed one
   and faults while holding the bus's lock. From then on, every device registration in the
   kernel waits for that lock forever: `soc_dtrng`'s, then the Wi-Fi driver's network
   device. The kernel reports soft lock-ups and Wi-Fi never comes up.

The modules also have other habits that are safe only on FlashForge's own kernel. They
write the hardware's registers through fixed addresses, with no `ioremap` and no resource
claim (`soc_pwm` 0x13610000, `soc_fb` 0x13070000 and the clock unit, `soc_dtrng`
0x10072000, `soc_adc` 0x13650000, `soc_aic` 0x10020000, `soc_i2c` its controllers). Some
also ask for fixed interrupt numbers (`soc_dtrng` 29, `soc_fb` 37, `soc_adc` 19, `soc_mcu`
26), and those numbers depend on the kernel's configuration. On OCFS's kernel they would fight
the built-in drivers for the same registers, or take another device's interrupt.

**So OCFS must never load them.** OCFS's root file system has no `/module_driver`. Its
`/usr/prog/modules` holds OCFS's own builds only. When a printer keeps its user data (Q12),
first boot must replace FlashForge's `/usr/prog/modules` and remove `/usr/prog/module/lcd.sh`
before anything loads them. FlashForge's `soc_mcu.ko` and `gt9xx_touch.ko` need `utils.ko`'s
symbols and fail harmlessly without it. FlashForge's `8821cu.ko` has no such dependency and
would load.

## Module by module

"Stock" is a printer running FlashForge's kernel and modules. "Real hardware needs it" says
whether the board depends on what the module does, as far as the modules show.

### Display: `soc_fb`, `soc_fb_layer_mixer`, `rmem_manager`, `lcd_kx070_u1` (`lcd_kx070`), `lcd_st7701s`

- **What stock does.** `rmem_manager` hands out the reserved memory from the command line
  (`rmem=16M@0xec00000`) through `/dev/rmem_manager`. `soc_fb` takes its frame buffers from
  there. The parameters set the plain read-DMA path with two frames
  (`srdma_enable=1 srdma_frames=2`). `/dev/fb0` has the id `jzfb`: 480 x 800 visible,
  480 x 1600 virtual, 32 bits per pixel with an 8-bit alpha field at bit 24 (red 16, green 8,
  blue 0), and pans between the two frames. It also has a `rotator_angle` attribute and
  `/dev/fb_layer_mixer`.
- **The panel module.** Real printers load `lcd_kx070_u1` (usershare `lcd.sh`): 480 x 800
  over LVDS at 60 Hz. Horizontal back porch 40, front porch 40, sync 20; vertical back porch
  17, front porch 70, sync 8: about 31.1 MHz. These are the same as OCFS's
  `panel-ocfs-kx070`. The root file system's fallback `lcd_kx070` has an older timing
  (45 Hz, 50/30/10 and 20/20/6). Its parameters give no power, backlight or reset pins
  except `gpio_lcd_rst=PC10`. The module only reserves PC10 and never drives it. The
  power-on and power-off hooks do nothing on this board.
- **`lcd_st7701s`** (a second 480 x 800 panel set up over SPI) is shipped in every package
  but `lcd.sh` never loads it: no firmware chooses between panels (plan Q19).
- **Differences from the SDK driver.** FlashForge's frame-buffer operations have no drawing
  functions (no fill, copy or image blit, no colour register). The kernel's frame-buffer
  console would call a NULL function on it, which is why c5-kernel-test needs its patch
  0005. The SDK's `ingenicfb` has them. Its id is `ingenicfb`, and it allocates its frames
  itself instead of from `rmem`.
- **OCFS:** the SDK's `ingenicfb` built in with OCFS's panel (`CONFIG_STAGE_OCFS_KX070`), two
  frames. Nothing in OpenCreator reads the id or `rotator_angle`. **Real hardware needs** the
  panel timing, which OCFS has. PC10 can be left alone, as stock leaves it.

### PWM: `soc_pwm`

- **What stock does.** It registers `/dev/jz_pwm`, which Ingenic's `cmd_pwm` (Kalico's buzzer)
  drives with ioctls: claim a channel by its pin name, configure it, set the level, high and
  low counts, prescaler, and switch channels on and off. Pins map to channels as follows.
  Channels 0-7 are PB12-PB19 (function 2). Channels 8-15 are PC07-PC14 (function 0), so the
  buzzer's PC12 is channel 13. Channel 10 can also be PE02 (function 2).
- **Clock.** At load it sets the PWM clock (`div_pwm`) to at most 500 MHz, unless it is
  already running within range. From the board's 1152 MHz PLL that gives 384 MHz. The SDK's
  driver asks for 400 MHz and gets the same 384 MHz. Details for `cmd_pwm` are in CR8.
- **Differences from the SDK driver.** It is a different driver with a character device, not
  the kernel's PWM class. It writes the registers directly, and at level 0 or full scale it
  switches the pin to a plain GPIO output instead of PWM. It refuses to reconfigure a channel
  whose output is on, which is the "EPERM" Kalico's beeper works around.
- **Levels when a channel is not running.** The PWM block has two level bits per channel
  besides the counts: the level a period starts with (register + 0x24, `PWM_INL` in the
  SDK's driver) and the level the pin holds while the channel is off (+ 0x28, `PWM_IDL`).
  Stock keeps the buzzer's channel at "start high, hold low" (`active_level=1`) through
  every call Kalico makes, also after its closing `set_wc pc12 1 0` and
  `disable_channels`: **the buzzer pin is low between tones.** With `active_level=0` it is
  the other way round (start low, hold high) and the counts swap places.
- **What the SDK driver does differently with the same requests** (it matters to CR8's
  `cmd_pwm`, which drives it through `/sys/class/pwm`):
  - It picks its own prescaler for a period, so the divider and counts differ from stock's
    while the waveform is the same (2.5 kHz: stock 64 MHz ticks, 12800 + 12800; SDK 128 MHz
    ticks, 25600 + 25600).
  - A duty of 0 % or 100 % is not sent to the counter. The driver switches the channel off
    and sets the hold level instead: low for 0 %, **high for 100 %**. The hold level then
    stays until the next duty is set. So "100 % duty, then switch off" leaves the pin
    **high**, where stock leaves it low.
  - Its polarity call writes channel 0's setting whatever channel was asked for
    (`ingenic_pwm_set_polarity` in `pwm-ingenic-v3.c`), and the kernel's PWM class refuses a
    polarity before a period is set. Inverted output therefore has to be made from the
    counts.
- **OCFS:** the SDK's `PWM_INGENIC_V3` built in (`/sys/class/pwm`), with PC12 muxed to channel
  13 by the device tree. CR8's `cmd_pwm` translates, and must end every tone with the pin
  low (CR8 amendment A2). **Never load `soc_pwm`:** it is the module that faults first
  (above).

### GPIO: `soc_gpio`, `utils`

- **What stock does.** `utils.ko` is the support library the other modules need. It parses
  pin names such as `PC08` for the module parameters, sets pin functions, and provides ring
  buffers and a `/dev/log_manager`. `soc_gpio` registers `/dev/gpio` for Ingenic's `cmd_gpio`:
  set a pin's function (0-3, output low or high, input, interrupt modes), its pull (none, up,
  down), drive strength, slew rate and Schmitt trigger.
- **Differences.** `soc_gpio` needs the kernel functions `jzgpio_set/get_strength`,
  `jzgpio_set/get_slew_rate` and `jzgpio_set/get_schmitt`. SDK v2.0's
  `arch/mips/xburst2/soc-x2600/gpio.c` exports only `jzgpio_set_func`. FlashForge's kernel and
  SDK v5.0 export all seven (OCFS's kernel has them).
- **How the modules set a pin's function.** The kernel registers a platform device
  `ingenic-utils-gpiodev` that hands `utils.ko` two functions, for one pin and for a mask of
  pins (SDK v5.0 has the same device and functions in `soc-x2600/gpio.c`). They use the
  port's quick-configuration registers (`PXSPCFG` at port + 0x200, `PXSPSEL0` + 0x204,
  `PXMPCFG0` + 0x208), not the shadow group that `jzgpio_set_func` and the pin controller
  use. The result on the pin is the same. scribbler does not model those three registers
  yet, so on the emulated stock printer the modules' pin functions and `cmd_gpio set_func`
  do nothing (reported to scribbler).
- **OCFS:** the SDK's pinctrl and the kernel's GPIO interfaces. Nothing in OpenCreator uses
  `/dev/gpio` or `cmd_gpio`, and no stock start-up script sets a drive strength. **Real
  hardware:** nothing needed.

### I2C: `soc_i2c`

- **What stock does.** It enables I2C0 only (400 kHz, PC00/PC01) and registers it as bus 0.
  Reads after a write set the controller's RESTART bit on the first read command.
- **Differences from the SDK driver.** The SDK's `i2c-ingenic` relies on the controller
  restarting by itself when the direction changes. On real hardware that holds (the
  controller's restart-enable is set). scribbler's emulated controller does not do it yet,
  which is why touch does not work in OCFS's emulator test (reported to scribbler).
- **OCFS:** `I2C_INGENIC` built in, I2C0 in the device tree with the same pins and speed.

### Touch: `gt9xx_touch` (usershare copy)

- **What stock does.** It adds the I2C device itself (address 0x14 on bus `gtp_i2c_bus_num`).
  It resets the chip through `gtp_reset_gpio=PC08` with the interrupt line `PC07` held high
  during reset, which selects address 0x14. It never sends the chip a configuration. It
  reads the chip's trigger type from the chip's own configuration (rising on the emulated
  chip). The input device is `goodix-ts`. It reports X 0-800 and Y 0-480, as the parameters
  say, raw from the chip. It uses the **type A** protocol (unnumbered contacts with
  `BTN_TOUCH`) and also declares `KEY_POWER`. There is a `/proc/gt9xx_config`.
  `gtp_version` is not one of its parameters (the kernel warns on stock too).
- **Differences from the SDK driver.** The SDK's GT9xx driver is set up from the device tree
  and defaults to the slot (type B) protocol.
- **OCFS:** the SDK driver as `gt9xx_touch.ko`, configured in the device tree: 0x14, reset
  PC08, interrupt PC07 rising, 800 x 480, two contacts, no configuration sent, and now the
  **type A protocol, as stock** (fix below). The `gtp_*` parameters OpenCreator passes are
  ignored with a warning.

### Key: `keyboard_gpio_add`

- **What stock does.** It is a copy of the kernel's gpio-keys with a parameter interface. Its
  script sets one key: PB11, low when pressed, `KEY_POWER2`, not a wake-up source. The input
  device is called `md-gpio-keys` and debounces for **20 ms**.
- **OCFS:** the kernel's `gpio-keys` from the device tree, now named `md-gpio-keys` with a
  20 ms debounce (fix below). It is the first input device, as on stock.

### Backlight: `gpio_backlight`

- **What stock does.** A backlight called `backlight_gpio0` on PC14, high for on, maximum
  brightness 1. It is off when the module loads (`backlight_enabled=0`), and S10 switches it
  on after the boot logo.
- **OCFS:** the kernel's `gpio-backlight`, the same name, pin, level and start state. No
  difference.

### Regulator: `gpio_regulator` (PC11)

- **What stock does.** It registers one regulator, `GPIO-POWER0`, on PC11, active low. Its
  script does not switch it on, and nothing uses it. The module only reserves the pin. The
  kernel's regulator core then turns off unused regulators 30 s after boot, and does so for
  this one if PC11 reads low at that moment, driving PC11 high. In the emulated stock printer
  it does ("GPIO-POWER0: disabling" at 30.8 s), because the emulator's undriven inputs read
  low. On a real board it depends on PC11's level then (its pull or what is connected), which
  is not known.
- **OCFS:** nothing yet (PC11 stays as the SoC leaves it). **To check on a real stock
  printer:** whether its kernel log has "GPIO-POWER0: disabling". If it does, OCFS should
  hold PC11 high (a device-tree GPIO hog, `output-high`). If not, nothing is needed.

### Audio: `soc_aic`, `soc_icodec`, `x2600_510_icodec_sound_card`

- **What stock does.** The SoC's internal codec as an ALSA card (`icodec-sound-card`). The
  speaker amplifier's enable is **PE17**, active high. When the codec driver starts, it
  drives PE17 low (amplifier off) and keeps it there until something plays.
- **Real hardware:** OpenCreator plays nothing through it (the buzzer is the PWM). Stock's
  lasting pin state is PE17 output low.
- **OCFS:** no audio driver, so PE17 stays as the SoC leaves it. Proposed: hold it low as
  stock does (below).

### ADC, watchdog, random numbers, Ethernet, the other touch and panel drivers

- `soc_adc` (`/dev/jz_adc_seq`, reference 1.8 V): unused by OpenCreator. OCFS leaves the SAR
  ADC out.
- `soc_watchdog`: both watchdogs off by its parameters. OCFS's built-in `INGENIC_WDT` starts
  only when user space opens it. Equivalent.
- `soc_dtrng` (`/dev/jz_dtrng`): OCFS has `HW_RANDOM_INGENIC` (`/dev/hwrng`). Nothing uses
  `/dev/jz_dtrng`.
- `soc_mac_driver` (an old stmmac), `tsc2007_touch`, `lcd_fw050`, `lcd_st7789v_4line_spi`,
  `rtl8188fu`, and usershare `cst8xx_touch`: never loaded. Not needed.

### MCU / RISC-V: `soc_mcu` (usershare copy)

- **What stock does.** It registers `/dev/mcu` for Ingenic's `cmd_mcu`, which loads, starts and
  talks to the RISC-V core. It takes interrupt 26. With `enable_jtag_debug=1` (what every
  caller passes), it switches PB00-PB03 to function 2 and clears bit 31 of the clock unit's
  register at 0x12200FE0. The SDK's remoteproc driver reads bit 31 of that register as the
  RISC-V core's state.
- **The virtual UART (`ttyM`).** The module contains a tty driver called `ttyM` for the
  `atk,virtual_uart` device-tree node. Its start-up never registers it, in either the
  usershare or the root file system build. **A stock printer has no `ttyM`.**
- **Seen on the emulated stock printer:** loading it gives `/dev/mcu` (a misc device),
  interrupt 26 named `mcu`, no `ttyM` and no new tty driver, and a second `insmod` fails
  with "File exists". The pin change cannot be seen there (the emulator gap in the GPIO
  section), and the clock unit's register reads 0 before and after.
- **OCFS:** CR6, a clean-room module (amended: no virtual UART needed; the pin and register
  settings above as stock). On OCFS's kernel its eight test vectors pass in the emulator:
  PB00-PB03 change to function 2 and nothing else in port B changes. A plugin that wants the
  RISC-V core uses the SDK's remoteproc.

### Wi-Fi: `8821cu` (usershare copy)

- **What stock does.** It is Realtek's driver v5.15.9.5 (2025), module name `r8821cu`. Its
  platform power hooks are empty and **it has no `power_on` parameter**. The stock start-up
  (and OpenCreator's `driver.sh`) pass `power_on=PB07`. The kernel ignores it
  ("unknown parameter 'power_on' ignored", seen on the emulated stock printer). FlashForge's
  device tree does not name PB07 either. On a stock printer Linux never drives PB07: the
  Wi-Fi module is powered without it. Every FlashForge software package from 1.9.2 to 2.0.0
  has the same behaviour.
- **OCFS:** morrownr's 8821cu-20210916 with OCFS's own `platform_ops.c`. It used to drive PB07
  high (an assumption from opencreator-os). It now **accepts `power_on` and leaves the pin
  alone, as stock** (fix below). `power_on_level=1|0` drives it, for another board.

## Fixes OCFS has made (from this study)

All are in OCFS's own files (device tree and `platform_ops.c`), written from the facts above.

| Fix | File | Matches stock / hardware |
|---|---|---|
| Wi-Fi: `power_on=PB07` accepted, pin not driven unless `power_on_level` is given | `boot/modules/8821cu/platform_ops.c` | stock never drives PB07; driving it with a guessed level could switch the module off on a real board |
| Key: input device named `md-gpio-keys`, 20 ms debounce | `boot/kernel/dts/ocfs-creator5.dts` | stock's key device |
| Touch: type A protocol (`goodix,type-a-report = <1>`) | `boot/kernel/dts/ocfs-creator5.dts` | stock's reports, which GrumpyScreen and OpenCreator are used with |

**Checked in the emulator (2026-12-04, no speed-ups):** OCFS's kernel with these changes,
written into a test printer, boots without faults. The key is `md-gpio-keys`. The Wi-Fi
driver notes `power_on=PB07` and leaves the pin alone, and `wlan0` comes up. The touch driver
reports "type-a-report enabled". Wi-Fi joining and touch input were not checked again in that
run. Touch input still waits for the emulator's I2C fix.

## Proposed, not done

- **PE17 (speaker amplifier enable) low**, as stock keeps it once its codec driver has
  started. A device-tree `gpio-hog` cannot do it on the SDK's kernel. The SDK's Ingenic GPIO
  driver registers its ports before its pin control is ready, so the hog fails with "probe
  deferred". The half-registered port then makes the next GPIO lookup fault (the backlight's,
  at boot; seen in the emulator). The way that fits the SDK is a pin-control state with
  function "output low" on PE17 (`PINCTL_FUNCLOLVL`, as the touch pins use), referenced from a
  node that always probes. To do and test.

- **PC11 (`GPIO-POWER0`):** decide after one look at a real stock printer's kernel log
  (above).
- **A guard against FlashForge's modules** on kept user data: first boot replaces
  `/usr/prog/modules` and removes `/usr/prog/module/` before OCFS's S11 runs OpenCreator's
  `driver.sh`. A stronger guard is signed modules only (`CONFIG_MODULE_SIG_FORCE` with the
  build's key). FlashForge's would then be refused outright, but so would any module a user
  builds. That is the owner's choice.
- **PC12** is muxed to PWM by the device tree from boot. Stock leaves it as the SoC starts
  until the buzzer is first configured. Either way the output is idle, so this is not changed.

## What OCFS needs to behave as stock, in one table

"Hardware" says whether a real printer could behave differently if OCFS got it wrong.

| Stock behaviour | OCFS today | Hardware | State |
|---|---|---|---|
| None of FlashForge's modules on OCFS's kernel | no `/module_driver`; a guard for kept user data is proposed | lock-up at boot | guard to do (phase 4) |
| Panel: 480 x 800 at 60 Hz, the `lcd_kx070_u1` timing; PC10 reserved, never driven | `panel-ocfs-kx070`, same timing | picture | done |
| Frame buffer: 32 bpp, alpha at bit 24, two frames, `/dev/fb0` | SDK `ingenicfb`, same layout | none | done |
| Backlight `backlight_gpio0` on PC14, off until the logo is drawn | `gpio-backlight`, same | none | done |
| Key: `md-gpio-keys`, PB11 active low, `KEY_POWER2`, 20 ms | same | none | done |
| Touch: GT9xx at 0x14, reset PC08, interrupt PC07, no configuration sent, type A reports, X 0-800 and Y 0-480 | SDK driver from the device tree, same | touch works | done; input not yet seen in the emulator (I2C gap) |
| Wi-Fi: Realtek 8821cu; PB07 never driven | morrownr's driver; `power_on=PB07` accepted and not driven | Wi-Fi power | done |
| Buzzer: PWM channel 13 on PC12, 384 MHz clock, pin low between tones | SDK PWM driver; CR8 `cmd_pwm` | **pin level between tones** | pitch right; the pin level fails the differential test (CR8 A2) |
| `soc_mcu`: PB00-PB03 to function 2, bit 31 of 0x12200FE0 cleared, `/dev/mcu`, no `ttyM` | CR6: the pins and the bit; no `/dev/mcu` | none known | done |
| Speaker amplifier enable PE17 held low | not driven | amplifier may be on | proposed (below) |
| `GPIO-POWER0` on PC11: reserved; driven high after 30 s only if it reads low then | not driven | unknown | needs one look at a real printer's kernel log |
| I2C0 at 400 kHz on PC00/PC01 | SDK driver, same | none | done |
| Watchdogs off, ADC and random-number devices unused | off or absent | none | done |

## Emulator notes (reported to scribbler)

- The emulated I2C controller does not restart by itself on a direction change, which the
  SDK's I2C driver needs. Touch on OCFS waits for that fix.
- Undriven inputs read low in the emulator (no pull-ups), which is why stock's `GPIO-POWER0`
  is switched off there at 30 s.
- The emulator test image lacks the usershare `module/lcd.sh`, so the emulated stock printer
  loads the older panel timing. Real printers have it.
- The emulated PWM clock (384 MHz) matches what the stock driver gets on real hardware.
- The GPIO ports' quick-configuration registers (`PXSPCFG`, `PXSPSEL0`, `PXMPCFG0`) are not
  modelled: pin functions set by FlashForge's modules do nothing on the emulated stock
  printer.
- A PWM pin's level is not shown in the port's PIN register, and the level a channel holds
  while it is off is not shown anywhere. The buzzer-pin difference above cannot be seen in
  the emulator except in the PWM block's own registers.
- The register at 0x12200FE0 reads 0 before and after `soc_mcu` loads, on both kernels.
