# OCFS test plan

Four layers, from the smallest piece to the real printer:

1. **On-target tests of each clean-room part** (CR1-CR8): the part's own scripted tests,
   run on OCFS's root file system inside an emulated printer.
2. **Differential tests** in the dirty room: the FlashForge or Ingenic original and OCFS's
   replacement given the same inputs, their observable results compared. Only pass or fail
   goes back to the clean side.
3. **The end-to-end boot test**: an OCFS image in an emulated Creator 5 (Pro), from an empty
   eMMC to Klipper ready and a print (docs/plan.md, "Test plan in scribbler").
4. **The real-hardware last mile**: what an emulator cannot show, checked on a printer
   flashed with Ingenic's cloner.

Rules for every layer: the installed scribbler CLI/GUI only; at most one test printer at a
time, named `test - ocfs ...` and visible in the launcher; vendor programs never run on the
build host; every result says which speed-ups were on.

## 1. On-target tests of the clean-room parts

**Where they live.** The clean room writes them next to each part, in `cleanroom/<part>/tests/`
(or in the top-level `tests/<part>/`). `./build.sh rootfs` copies them into the root file
system at `/usr/share/ocfs/tests/<part>/`, so every OCFS image carries them.

**What a part's tests folder holds:**

- `run.sh`: run with `/bin/sh` (BusyBox ash) from its own folder, with `OCFS_TESTS` set to
  that folder. It exits 0 when every test passes, non-zero otherwise, and says what it
  checked, one line per test vector. It can use only what is on the root file system:
  BusyBox, e2fsprogs, util-linux, curl, and the part's own installed programs. There is no
  Python there.
- Its inputs: small files only (a JPEG, an Intel HEX file, a template), all written for the
  test. Nothing of FlashForge's.
- An empty file `DESTRUCTIVE` if the tests change the system: mount `/etc`, write usershare,
  reboot, flash a chip. Such tests run only on a throwaway test printer, with
  `--destructive`.

**How they run.** On the emulated printer, through scribbler's adb:

    adb connect 127.0.0.1:<port from `scribbler status ID`>
    adb shell ocfs-run-tests                 # every part, the destructive ones skipped
    adb shell ocfs-run-tests --destructive CR1-startup

`ocfs-run-tests` prints `PASS`, `FAIL` or `SKIP` per part and keeps each part's output in
`/tmp/ocfs-tests/<part>.log`. As each part lands, the result is reported to main per part.

**What each part's tests cover** (from its specification's test vectors):

| Part | On target | Needs from the emulator |
|---|---|---|
| CR1 `app_startup.sh` | vectors 1-8: `/etc` copied and bound once, the modules loaded with their parameters, `firmwareExe` started and kept running, the control update run and the reboot, `MACHINE=` read by OpenCreator's `sed`; the installer's model order of amendment A2 (`/usr/data/ocfs-machine`, then an existing `MACHINE=`; nothing asked) | a printer whose usershare can be thrown away (DESTRUCTIVE) |
| CR2 usershare layout | CR2's vectors: `firmwareExe` is not an ELF and has the boot lock, the newest `control/` folder has both flashers, the three modules load, `/etc` is bound | an empty usershare (DESTRUCTIVE) |
| CR3 calibration defaults | the files exist with the keys and types Kalico reads; existing files are kept | none |
| CR4 `IAPCommand` | usage and exit codes, the Intel HEX reader on test files; the upload against the emulated board's boot stage | scribbler's model of the N32 boot stage (IAP upload), not there yet |
| CR5 `ISPCommand` | usage and exit codes; Get, GetID, erase, write and verify against the GD32's ROM bootloader | scribbler's model of the GD32 ROM bootloader, not there yet |
| CR6 `soc_mcu.ko` | `insmod` with `enable_jtag_debug=1` succeeds (or "File exists"), the kernel stays up, `rmmod` | OCFS's kernel |
| CR7 device tree | not a program: covered by phase 2's boot checks (serial ports, frame buffer, backlight, PWM, touch, key, Wi-Fi power pin) | as phase 2 |
| CR8 `cmd_pwm` | the call sequence Kalico's `creator5_beeper` makes; a second `config` without `disable` fails; the PWM class's `period` and `duty_cycle` for a 2.5 kHz tone | the PWM class (there) |
| CR8 `cmd_jpeg_display` | a test JPEG drawn to `/dev/fb0` (read back and compared pixel for pixel), a missing file exits 1 and leaves the frame buffer alone, a 480 x 800 frame in under 50 ms | the frame buffer (there) |

## 2. Differential tests (dirty room)

The dirty room has seen the originals, so it runs these, and only their verdict crosses to
the clean side: `pass`, or `fail` with the test vector's number. The originals' outputs,
traces and any notes about how they differ stay private. A failure is fixed from the
specification: the dirty room makes the specification clearer, in its own words, and the
clean room changes the code.

The originals run only inside an emulated printer with FlashForge's own root file system and
kernel (a private test image, never published). They never run on the build host. Each test
runs the original and OCFS's part on the same inputs, on the same emulated hardware, and
compares what a caller can observe:

| Part | Same inputs | Compared |
|---|---|---|
| CR1 | a usershare in each state of CR1's vectors | mounts, loaded modules and their parameters, the processes started, files written, reboot or not |
| CR3 | a printer with no calibration files | the keys and value types Kalico reads (not FlashForge's values) |
| CR4 | the same HEX file and serial port | the bytes on the UART, tapped in the emulator (scribbler's serial tap); exit code; what is printed on success and failure |
| CR5 | the same HEX file | the bootloader commands and their order on the UART; exit code |
| CR6 | `insmod`/`rmmod` | the kernel's log lines, the devices created; on OCFS's kernel only OCFS's module is loaded (FlashForge's crash it) |
| CR8 `cmd_pwm` | Kalico's beeper sequence, and each subcommand alone | the PWM registers seen by the emulator, the exit codes, the tone frequency |
| CR8 `cmd_jpeg_display` | the same JPEGs, including OpenCreator's boot-logo frames | the frame buffer's contents afterwards (a hash), the time per frame, exit codes |

## 3. The end-to-end boot test

This is docs/plan.md's "Test plan in scribbler", steps 1-14: the OCFS `.ingenic` applied to
an empty eMMC, first boot (usershare and userdata formatted, CR1's `/etc` bind, the modules,
Entware without `devmem`), OpenCreator's services (Klipper ready with all four chips,
Moonraker, Fluidd), screen, camera, Wi-Fi, buzzer, motion and a print, the MCU update path,
a restart, both models, the "no FlashForge bytes" scan of the image, and a snapshot. Until
phase 6 makes the package, the same is done by writing `out/xImage` and
`out/rootfs.squashfs` into a test printer's active slot (phase 3, `rootfs/README.md`).

`ocfs-run-tests` is run on the end-to-end printer too, so the clean-room parts are also
tested on a system that first boot set up.

## 4. The real-hardware last mile

An emulator does not set up real DDR or drive real pins. (scribbler's x2600spl mode runs the
SPL's code on models of the memory controller, fuses and clocks: the memory layout, clocks,
eMMC commands, slot choice and the absence of a fall-back were compared there with the
printer's own SPL on 2026-12-05; what a model cannot show stays in the table.) These are
checked on a
Creator 5 (Pro) flashed with Ingenic's cloner (phase 7), with USB-boot recovery at hand (plan
Q13):

| Check | Why only on hardware |
|---|---|
| The cloner writes the package (our burner, plan Q4) | the emulator has no USB boot ROM |
| The SPL starts on the silicon and DDR trains with plan Q10's parameters (the code's choices - memory layout, `ota` flag, command line, eMMC commands - were seen in x2600spl) | the memory controller, fuses and PLLs are models there: a model accepts what a real DDR part might not |
| The eMMC at the SPL's settings: pads at 1.8 V, 25 MHz, 4 bits, the card's address 1, CMD1's 2.7-3.6 V window | the emulated eMMC answers whatever the timing and voltage |
| Clocks and PLLs lock: the CPU at 800 MHz, the LVDS PHY and the panel's pixel clock | the PLL model locks at once |
| The display on glass: picture, orientation, no flicker, backlight | the emulator shows the frame buffer, not the panel |
| Touch: the GT9xx answers at its address, the axes are right | the emulator's touch model and its I2C gap |
| Wi-Fi: the module's supply pin (PB07) powers it, it joins a network | the emulated module is there whatever the pin does |
| The buzzer's tone (CR8 `cmd_pwm`) | measured with a phone or a scope |
| The four chips flashed with CR4/CR5 and Klipper ready | the emulator's boot-stage models are not the real chips |
| The first boot's chip flash from FlashForge's chip firmware, on a printer with FlashForge's own userdata (plan Q42) | the emulator's boot stages are models, and no test image had a stock userdata |
| What a Nations boot stage does when nobody wakes it, and with a broken application (plan Q37 to Q42; docs/chips.md, recovery) | FlashForge's boot stage exists only in the chips; the emulator's is partly inferred |
| The network steps on a real line, and a print started while they run (plan Q47) | the emulator's timing under load is not a printer's |
| A print, power-cycle, and OpenCreator's updater | end to end on the real thing |
| Recovery: the printer can be put back to FlashForge's firmware with the cloner | the escape route works before anyone else flashes OCFS |

### What the emulator does not prove

> **Not yet tested on a physical printer.** Everything described as seen was seen in the
> [scribbler](https://github.com/destinal/scribbler) emulator. The package's SPL has run there
> on models of the SoC's memory controller, fuses and clocks, not on the silicon; the boot ROM
> has not run, and the package has never been written by Ingenic's USB cloner.
> Do not flash this onto a printer you cannot recover.

The table above is the list of checks. This is the same ground as a list of what has run
nowhere, so nobody reads a result in section 5 as more than it is:

1. **Boot ROM, SPL, kernel hand-over.** The X2600's boot ROM loading OCFS's SPL from the eMMC's
   boot area, the SPL's checksum and header as the ROM wants them, the SPL finding the kernel
   by OCFS's partition table, the `ota` flag choosing the first or second kernel, the command
   line and memory layout it hands over. scribbler loads the kernel itself. (There is no U-Boot
   proper on the eMMC: the SPL starts the kernel. U-Boot matters only as the cloner's burner.)
2. **DDR and clocks.** The SPL's DDR training with the parameters it carries (plan Q10), the
   PLLs, the CPU and memory frequencies. None of it is modelled. A wrong value here is a
   printer that shows nothing, with USB boot as the only way back.
3. **The cloner.** Ingenic's USB cloner has never opened an OCFS package: whether it accepts the
   configuration file `pack.py` writes, runs the erase and the six policies as `pack.py apply`
   assumes, and what it does with the space between and behind them. OCFS's own burner (plan
   Q4) has never run either.
4. **eMMC.** Real timing, the card's own boot partitions and its EXT_CSD boot settings (the
   emulator's image is the user area only), a write that is cut off, a worn card.
5. **The four chips' real boot stages.** The emulator's are models, written from what
   FlashForge's flasher sends and expects; what a real stage does when nobody wakes it, with a
   broken program, or on the other parity is not known (plan Q37 to Q42, docs/chips.md).
6. **The Wi-Fi radio.** The module's supply pin, the USB enumeration, the driver built here
   (rtl8821cu) with a real radio, range, regulatory settings. The emulated module is a network
   card that is always there.
7. **Screen and touch.** The panel's timing and its start sequence on glass, the backlight,
   flicker, the touch controller's address, its axes and orientation (the emulator's touch
   mapping is its own).
8. **Everything analogue**: heaters, thermistors, motors, probes, the buzzer, the camera.

**Running the cloner against an emulator** would settle 3 and parts of 1 without a printer. What
is known that helps (docs/ingenic-format.md has the sources):

- What the cloner needs from the device side: a USB device with the boot ROM's ID
  (`a108:eaef` for the X2000/X2600) that speaks the ROM's vendor requests (get CPU info, set
  data address and length, bulk download, program start 1 and 2). The cloner sends its first
  stage (`firmwares/x2600/spl.bin`, the DDR set-up) to the address `config.cfg` names and
  starts it, then the burner (`uboot.bin`, a U-Boot built as `burner_x2600`) and starts that.
  From then on the cloner talks to the burner, not the ROM: the burner enumerates again and
  takes the policy list, the erase and the images over its own vendor protocol and writes the
  eMMC.
- Which stages would have to execute: either the two burner stages really run in the emulator
  (which needs the DDR controller, clocks, the USB device controller and the MSC0 host modelled
  well enough for a 2013 U-Boot), or the emulator answers the cloner itself: a model of the
  ROM's requests and of the burner's protocol that writes the image file. The second is far
  less work and proves the package and the policies, but not the burner. nocry speaks the
  cloner's side of the ROM's requests for the X2000 in Creality's printers, so those
  requests are known from a working program.
- What `pack.py` already knows of the cloner's policies: the configuration file's sections and
  keys (`[info]`, `[ddr]`, `[debug]`, `[mmc]` erase range, `[policy]` with label, offset, file
  and enabled for each), how the cloner finds an image by file name under `images/`, the
  `platforms.cfg` entry, and Ingenic's own generator script as the reference for the layout.
  `pack.py apply` is OCFS's reading of what those policies do to an eMMC; a cloner run against
  an emulator would be compared with its output byte for byte.
- Not known: the burner's vendor protocol in detail (it is in the SDK's U-Boot source, GPL, not
  yet read for this), whether the cloner checks anything in the package beyond the files it
  lists, and how the Creator 5 is put into USB boot mode (plan Q13).

## 5. Results

Each entry says what was run, on what, and what was seen. "Blocked by an emulator gap" means
the test could not show anything about OCFS because scribbler does not model the hardware
yet: it is neither a pass nor a failure, and it is run again when the emulator can.

### Phase 3, 2026-12-04: the root file system in an emulated Creator 5 Pro

**Set-up.** A test printer ("test - ocfs rootfs", `flashforge-creator5-pro`, Wi-Fi, adb) made
from an eMMC image of an OpenCreator printer, never published. `out/xImage` and
`out/rootfs.squashfs` (OCFS eee2985; 11.3 MiB) were written into its active slot (kernel2,
rootfs2). Its usershare and userdata were those of the OpenCreator install, with OCFS's
kernel modules. Phase 4's first boot does not exist yet, so its clean-room steps were run by
hand over adb, as first boot will: `usershare-setup.sh`, `install-app-startup.sh`,
`firmwareres-defaults.sh` from `/usr/share/ocfs/seed`. Speed-ups: none for the boots and the
tests; fast heating for the print in `CR3-print`.

**Boot (seen, no speed-ups).**

| Check | Seen |
|---|---|
| OCFS's kernel starts OCFS's root file system | `Linux creator5 5.10.186+`, squashfs root read-only, `/etc/os-release` says OCFS; login prompt on the console |
| S09 | `/dev/mmcblk0p6` on `/usr/prog`, ext4, `sync` |
| S11 | `/usr/prog/module/driver.sh` ran: `/tmp/early.log` ("early boot hook"), the adb daemon it starts answered |
| S21 | `/dev/mmcblk0p7` on `/usr/data`, ext4, `sync` |
| S22 | the random seed saved to `/usr/data/ocfs/seedrng`, and credited at the next boot |
| S50 | dropbear running, its key folder `/usr/data/ocfs/dropbear` made |
| S99 | `app_startup.sh` (FlashForge's on the first boots, then CR1's): `/etc` bound from `/usr/prog/etc`, `soc_mcu`, `8821cu`, `gt9xx_touch` loaded, `firmwareExe` started |
| OpenCreator on top | `/tmp/opencreator.log`: every start-up script launched; Wi-Fi joined (`wpa_supplicant` and `udhcpc` of this root file system); Klipper (Kalico) ready with all four chips 80 to 125 s after power-on (`scribbler wait ID ready`); Moonraker, nginx with Fluidd (HTTP 200), ustreamer (a snapshot, HTTP 200), GrumpyScreen on the frame buffer (read back from `/dev/fb0`) |
| Legacy-NaN programs without `devmem` | Entware's `opkg --version` ran; `busybox devmem`: "applet not found"; `/proc/cmdline` ends `ieee754=relaxed` |
| Restart | stopped and started about ten times; Klipper ready each time |

**Empty partitions (seen, no speed-ups).** usershare and userdata were filled with zeros.
The next boot's console: `mount_mmc_ext4: /dev/mmcblk0p6 (usershare) has no file system:
formatting it (first boot)`, the same for `/dev/mmcblk0p7 (userdata)`, both mounted, then
S22firstboot's line that there is no first-boot program yet, and a login prompt. The boot
after that formatted nothing and mounted both. Checked afterwards from the image: both file
systems clean (`e2fsck -fn`), labels `usershare` and `userdata`, no `orphan_file` or
`metadata_csum_seed` feature, userdata holding `ocfs/dropbear` and `ocfs/seedrng`.

**Found and fixed in the root file system:** the toolchain check's three settings; the seed
folder on a read-only root; `/var/db`; `modprobe` complaining about `/lib/modules`; BusyBox
without `stat` (the tests use it); the seed folder's parent on a new userdata.

**Found, for later phases:**

- A kept usershare has `/usr/prog/etc` from the stock system, and CR1 binds it over OCFS's
  `/etc`. Then OCFS's own `/etc` files are hidden: the CA bundle (`curl https://...` fails
  with "error adding trust anchors"; plain HTTP and `curl -k` work), `/etc/dropbear`,
  `os-release`. First boot (phase 4) must replace or merge `/usr/prog/etc` on a kept
  usershare. On an empty usershare CR1 copies OCFS's `/etc`, and this does not arise.
- OpenCreator's `09-emmc-clock.sh` calls `busybox devmem` (plan Q8): it fails harmlessly here.
- `out/modules` must be rebuilt (`./build.sh modules`) after CR6 changes, before
  `./build.sh rootfs`: the seed takes the modules from there.

### The clean-room parts on the target, 2026-12-04

`ocfs-run-tests`, then `ocfs-run-tests --destructive CR3-print CR4-iap CR5-isp`, on the
printer above with the clean room's fixes of 2026-12-04 (CR4 amendment A2, CR5 A1, CR8 A2).
CR6's register vectors use the tests' own read-only register reader
(`/usr/libexec/ocfs-tests/devmem`, rootfs/README.md).

| Part | Result | Vectors |
|---|---|---|
| CR1 start-up | **pass** | all 14: the four live checks (after a boot with CR1's own script), the seven sandbox vectors, the three model vectors (the prompt with synthetic touch events) |
| CR2 usershare | **pass, one finding** | 8 of 9. `modes` fails on this kept usershare: `wifi/wpa_supplicant.conf` is mode 600 (the file was there before and is kept, as CR2 says), the test expects 644 |
| CR3 defaults | **pass** | all 7, with Klipper ready and `C5_PRINT_Z_PLAN` answering |
| CR3 print (destructive) | **pass, in two runs** | plate off (`scribbler control ID plate=off`): `calibrate-t0`, `calibrate-t1`, `save-json`, `no-errors` pass, and OpenCreator cancels the print ("build plate not detected"). Plate on: the print completes (585 s, fast heating, OpenCreator's own bed mesh) and the two calibrations refuse ("Build plate may still be installed"). No single run can pass all five: the plate must be put back between the calibration and the print. A run started within seconds of "ready" fails at `G28` ("Missing dock confirmation"), before the boards' first button report |
| CR4 `IAPCommand` | **refusals pass; upload blocked by an emulator gap** | `refuse-bad-hex`, `refuse-below`, `refuse-too-long`, `refuse-no-data` pass. `oc-mcu-flash`: "the board did not answer (4 tries)" for all three boards: scribbler has no model of the N32 boards' boot stage. `klipper-ready` follows from it |
| CR5 `ISPCommand` | **refusal and pins pass; flash blocked by an emulator gap** | `refuse-bad-hex` and `gpios-released` (no GPIO left exported; BOOT0 PB18 low, reset PB17 high) pass. `oc-mcu-flash`: "no answer from the bootloader": scribbler has no model of the GD32H737's ROM boot loader, nor of the SoC's BOOT0 and reset lines to it. Afterwards Klipper reports the mainboard shut down until the printer is restarted (on hardware the reset line restarts the chip) |
| CR6 `soc_mcu.ko` | **pass** | all 8, vector 7 on a boot where the module was not loaded. Vector 6 is weak in the emulator: 0x12200FE0 reads 0 before the module is loaded too |
| CR7 device tree | covered by the boot | serial ports, frame buffer, backlight, PWM, touch driver bound, Wi-Fi: as phase 2 |
| CR8 `cmd_pwm` | **pass** | all 12 (`pwm-v5` to `pwm-v13`, `pwm-reconfig`, `pwm-usage`, `pwm-kalico`), the hold levels read from the PWM block's registers |
| CR8 `cmd_jpeg_display` | **fail: one cause** | `jpeg-missing` and `jpeg-broken` pass; `jpeg-speed` 54 ms a frame (emulated, information only). `jpeg-test`, `jpeg-stage0`, `jpeg-j3`, `jpeg-j4`, `jpeg-j5` fail on the hash. Read back and compared with the decoded pictures: every pixel's blue, green and red bytes and its place are right (0 pixels differ in each of our four pictures; OpenCreator's `stage-0.jpg` was not compared pixel by pixel); the fourth byte is 0x00 where the specification says 0xFF. OCFS's kernel reports the frame buffer as `rgba 8/16,8/8,8/0,0/0` (no alpha field). With 0xFF there, the hashes would be the expected ones |

**To run again when scribbler models them:** CR4 `oc-mcu-flash` and `klipper-ready` (the N32
boot stage's upload); CR5 `oc-mcu-flash` and `klipper-ready` (the GD32H737 ROM boot loader,
BOOT0 and reset from the SoC's port B); CR5 `gpios-released` and CR6 `v5-pins`, `v6-clock-bit`
(they pass now, and become stronger with the X2600's GPIO registers and 0x12200FE0 modelled);
CR1 `model-prompt` on the real screen (`OCFS_TEST_SCREEN=1`, needs the touch emulation).

### Rerun, 2026-12-04 (later): the chips' boot loaders in the emulator, two clean-room fixes

The same printer, restarted whole on a scribbler that models the Creator 5's chip boot
loaders (the GD32H737's ROM loader with BOOT0 and reset from the SoC's PB18 and PB17, the
N32 boards' boot stage upload), the X2600's input pulls and its GPIO quick-configuration
registers. All four chips ran **emulated** (their real firmware in an emulated processor),
which the flash tests need. Root file system rebuilt at OCFS 867387b: `cmd_jpeg_display`
writes 0xFF in a pixel's fourth byte whatever the frame buffer reports, and CR2's `modes`
accepts a kept `wpa_supplicant.conf` with mode 600. No speed-ups.

| Part | Result | Vectors |
|---|---|---|
| CR1 start-up | **pass** | all 14 |
| CR2 usershare | **pass** | all 9, `modes` included |
| CR3 defaults | **pass** | all 7 (CR3 print not run again) |
| CR4 `IAPCommand` | **pass; one timing finding** | the four refusals; `oc-mcu-flash`: exit 0, "eboard: flashed", "eheaterboard: flashed", "levelboard: flashed". `klipper-ready` passed in the second of two runs. In the first it failed: the three boards reported their versions, but Klipper was not yet "ready" at the moment the test asked, right after `oc-mcu-flash` returned |
| CR5 `ISPCommand` | **pass** | `refuse-bad-hex`, `oc-mcu-flash` (exit 0, "mainboard: flashed", verified), `gpios-released` (none exported; BOOT0 low, reset high), `klipper-ready` (`mcu_version` d949eb53) |
| CR6 `soc_mcu.ko` | **pass** | 7 run (`v5-pins`, `v6-clock-bit` included); vector 7 skipped in this boot, passed earlier |
| CR8 `cmd_pwm` | **pass** | all 12 |
| CR8 `cmd_jpeg_display` | **pass** | `jpeg-test`, `jpeg-stage0`, `jpeg-j3`, `jpeg-j4`, `jpeg-j5` with the expected hashes; `jpeg-missing`, `jpeg-broken`; `jpeg-speed` 141 ms a frame (emulated, information only) |

After the flashes the printer was stopped and started: Klipper ready with all four chips
running the programs the flashers wrote. Nothing is left blocked by an emulator gap except
CR1's `model-prompt` on the real screen (`OCFS_TEST_SCREEN=1`).

### Phase 4a, 2026-12-04: first boot on a printer that keeps its user data

**Set-up.** A new test printer ("test - ocfs4 kept", `flashforge-creator5-pro`, Wi-Fi, adb)
made from the same eMMC image of an OpenCreator printer as phase 3, untouched: its usershare
has FlashForge's `PROGRAM`, `module`, `modules`, `etc`, `nginx`, Python and library folders
beside OpenCreator's Moonraker, and its userdata has OpenCreator as its installer left it.
`out/xImage` and `out/rootfs.squashfs` (OCFS 388ec7c; 14.7 MiB) were written into **both**
slots, so nothing of FlashForge's kernel or root file system was left on the disk. Nothing
else was changed by hand. All four chips ran **emulated** (their real firmware, OpenCreator's
Kalico builds d949eb53, in an emulated processor); the board is always emulated. Speed-ups:
none for the boots; **fast heating** for the print; no saved bed mesh (OpenCreator measured
its own). No fixed slow-down: the emulator's own lag control only.

**Cold first boot (seen, no speed-ups).**

| Check | Seen |
|---|---|
| First boot runs before anything from usershare | the console, 2 to 15 s after the kernel started: "OCFS 0.0.0-dev: setting up usershare (was: not set up by OCFS)"; moved aside `PROGRAM`, `module`, `modules`, `etc`, `nginx`, `Python-3.8.2`, `openssl-1.0.2d`, `libffi-3.4.4`, `ffmpeg-402`, `x264` (247 MiB in `/usr/prog/before-ocfs`); "making /usr/prog/etc from this root file system's /etc"; the model `Creator5Pro` taken from the old `app_startup.sh`; "OpenCreator is installed on userdata: kept"; `camera.conf` switched to ustreamer; OpenCreator's `enable-root.sh` added its login; "done" |
| The guard | afterwards `/usr/prog/modules` holds only OCFS's `soc_mcu.ko`, `8821cu.ko`, `gt9xx_touch.ko`, and `/usr/prog/module` only OpenCreator's `driver.sh`; `lsmod`: those three; the kernel log has no fault, lock-up or `BUG` |
| Klipper ready with the four chips | 192 s after the start in the run that was printed (host load 14 to 16), 130 s in an earlier first boot (load 8): `scribbler wait ID ready`; `mcu` (GD32H737), `eboard`, `eheaterboard` (N32G455), `levelboard` (N32G430), all `d949eb53` |
| OpenCreator's services | `/tmp/opencreator.log`: every start-up script launched; Wi-Fi joined; Fluidd through OCFS's nginx (HTTP 200) and Moonraker through its proxy; ustreamer started ("Webcam: using ustreamer"), a snapshot is a JPEG of 39 kB; GrumpyScreen running on the frame buffer |
| OCFS's own `/etc` | `/etc/os-release` says OCFS; `curl https://bin.entware.net/` and `https://github.com/` answer 200 (the certificates that the kept `/etc` hid in phase 3); Entware's `opkg --version` runs |
| Homing | `G28` over Moonraker: "ok" after 27 s |
| The test print | `scribbler run-test ID tests/CR3-print/print.gcode`: **complete**, 566 s of printing (619 s in all), no errors; 922 s on the host's clock (the emulator slowed time by itself, up to 4.9 times, "printer's computer busy"). With fast heating; OpenCreator's own bed mesh |
| Restart | stopped and started: no first-boot lines, Klipper ready after 105 to 126 s; `/usr/prog/.ocfs-firstboot` says `0.0.0-dev` |
| The clean-room parts on the first-booted system | `ocfs-run-tests`: CR1, CR2, CR3 defaults, CR6, CR8 pass (the destructive ones skipped) |
| `tests/CR3-print` with its plate steps | `ocfs-run-tests --destructive CR3-print`, the plate taken off and put back with `scribbler control ID plate=off` / `plate=on` when the test asked: both nozzle calibrations pass, the saved values are there, the print completes after 585 s, no errors (fast heating). The first try failed 30 s into the print with Klipper's "Stepper too far in past" on the mainboard while the build host was unpacking a large archive; the same test passed on the printer started again with the host left alone |

**Found and fixed while testing:** the web interface's site file on userdata defines
Moonraker's upstream and the websocket variable itself, so OCFS's `nginx.conf` must not (nginx
refused to start: "duplicate upstream"); OpenCreator's camera start-up changes into
`/usr/prog/mjpg-streamer` before it starts ustreamer, so first boot makes that folder
(empty); Buildroot keeps a removed init script in its target folder (`S22firstboot`), which
`post-build.sh` now removes.

**Seen, not OCFS's:** OpenCreator's updater logs "printer.cfg: CONFLICT -- no safe historical
baseline" once per boot on this image. Its state folder had no applied commit before OCFS was
written either (the image was made right after the install); it found the launcher, the
early hook and the flashers and reported nothing missing. `09-emmc-clock.sh` ends with
"/usr/prog/Python-3.8.2/bin/python3: not found" (plan Q8, harmless: OCFS's kernel sets the
eMMC's clock from its device tree).

**Not seen in this phase:** the first boot of a printer with no OpenCreator on userdata
(phase 4b: first boot says that the root file system has no install steps and goes on to a
login prompt; built, not run); the model question on the touchscreen (the printer's old
`app_startup.sh` named the model); the plain Creator 5; an OCFS update's `/etc` merge on the
printer (run on the build host against a sandbox only).

### Phase 6, 2026-12-05: the package, written onto a printer that keeps its user data

**Set-up.** `./build.sh boot package` (the SPL: 200572 bytes; the package: MBR, GPT and SPL,
the kernel and root file system for both slots, the `ota` flag). A new test printer ("test -
ocfs4 package", `flashforge-creator5-pro`, Wi-Fi, adb) from the same OpenCreator eMMC image
as phase 4a, then `pack.py apply --onto` of the package on its disk: the package's erase
range (the boot area, both slots, `ota`) cleared and its six images written, usershare and
userdata left as they were. Checked on the host: both kernel slots and the SPL at 0x4400 are
the built files. All four chips **emulated**; no speed-ups for the boot; **fast heating** for
the print; OpenCreator's own bed mesh.

| Check | Seen |
|---|---|
| Cold first boot from the package's images | the first-boot lines of phase 4a on the console; Klipper ready 155 s after the start (host load 11 to 13) with `mcu`, `eboard`, `eheaterboard`, `levelboard`, all `d949eb53`; Fluidd through nginx HTTP 200; no fault in the kernel log |
| Homing and the test print | `G28` "ok" after 27 s; `scribbler run-test ID tests/CR3-print/print.gcode`: **complete**, 563 s of printing, no errors (950 s on the host's clock). With fast heating |
| `-keep-spl` package | on a scratch image only: the boot area and usershare keep their bytes, the old kernel's are cleared, the new kernel is in place. Not booted (its slots are the same files as the full package's) |

**Not seen, and not seeable in an emulator: the SPL.** scribbler starts the kernel itself
with a Creator 5's command line; nothing runs the bytes at 0x4400. What was checked of the
SPL on the build host, and how it differs from a printer's own, is in boot/spl/README.md
(plan Q2, Q25, Q26, Q27). The `ota` flag and the second slot are likewise only written, not
exercised: the emulator boots the first slot.

### Phase 4b and the chips, 2026-12-05: from FlashForge's chip firmware and an empty userdata

**Set-up.** `./build.sh` through `package`, with the stages `python`, `kalico`, `chips`
and `stack` (the four chip images built twice in two folders: the same bytes; none of the
four is byte for byte the modding group's published build of the same commit, plan Q34). A
new test printer ("test - ocfs5 stock", `flashforge-creator5-pro`, Wi-Fi, adb) from an eMMC
image assembled from public parts, with **FlashForge's own firmware in all four emulated
chips** (the four `.hex` files of a stock update package, read-only, as the emulator's
`chips=`), its userdata partition overwritten with zeros, then `pack.py apply --onto` of
the full package. **The userdata was therefore not a stock printer's**: no job had an image
with FlashForge's own user data (plan Q42). All four chips **emulated**; no speed-ups for
the boots; **fast heating** for the prints; host load 9 to 28 from other jobs, which
stretches every time below. Run twice, the second time with the fixes the first run asked
for; the table is the second run unless it says otherwise.

| Check | Seen |
|---|---|
| First boot, no network needed | usershare and userdata set up; OpenCreator installed from the seed (hard-float Python, LoopScript, Kalico with the C helper OCFS built, the configuration: "31 files added", GrumpyScreen and ustreamer built by OCFS); about 7 minutes of the printer's time |
| The chips, at that same power-on | `ocfs chips: to flash at this power-on (Kalico d949eb53): eBoard.hex heaterBoard.hex levelBoard.hex mainBoardGD.hex`, then each of `eboard`, `eheaterboard`, `levelboard`, `mcu`: "flashing ... (try 1 of 3)", "flashed"; `all chips are on OCFS's Kalico d949eb53`. The emulator's record of what each chip holds (`chip-flash/*.bin`) is byte for byte the image `./build.sh chips` built (the eBoard's with its two-byte gap filled with FF, as the flasher sends it) |
| The network steps | "waiting for a network ... the printer has no Moonraker" on the console and in the log, then, over Wi-Fi: dryer, Moonraker (16 s with the two prebuilt packages in the seed; the first run, without them, compiled for over 20 minutes), Klipper started again, the web interface, Entware (7 minutes), the timelapse, SFTP: "done" |
| Klipper | ready, `mcu`, `eboard`, `eheaterboard`, `levelboard` all report `d949eb53`; `ocfs-run-tests 4B-stack`: all 18 lines PASS (Fluidd through nginx HTTP 200, 54 Entware packages, the chips' notes and versions) |
| The next power-on | no chip is flashed (no `ocfs chips` line on the console); the network steps go on where they stopped |
| OpenCreator's own updater | its whole log of the boot: "watching", "printer status unavailable ... deferring" (before Moonraker was up), "Kalico: updated f5241ebbc -> a55a2a146" (it follows its branch, plan Q33). No chip flashed, no configuration conflict; the chips still hold OCFS's bytes afterwards. **In the first run it did both**: "MCU firmware: flashing eBoard.hex, heaterBoard.hex, levelBoard.hex" (its own builds, over OCFS's, because it asked the chips for their version before Klipper had reached them) and "printer.cfg: CONFLICT -- no safe historical baseline". Fixed by writing the updater's own two records (plan Q35) |
| Homing and the test print | `G28` "ok" after 42 s; `scribbler run-test ID tests/CR3-print/print.gcode`: **complete**, 562 s of printing, no errors (1030 s on the host's clock). With fast heating. In the first run: complete, 561 s |

**Seen and changed: a print during Entware's install.** In the second run a print started
while the Entware step was unpacking its compiler (and the host's load was 28) stopped after
31 s with "MCU 'mcu' shutdown: Stepper too far in past". The network steps now run at the
lowest priority and Entware's install waits while a print runs (plan Q47); the print above
was run after the steps had finished. Two things on the way that are Klipper's and
OpenCreator's own, not OCFS's: a `FIRMWARE_RESTART` sent while Klipper was still
reconnecting did not reset the chips ("Unable to issue reset command"), the next one did;
a print started straight after that restart without homing was cancelled by OpenCreator's
start macro ("no filament detected in selected T0").

**Entware's server.** bin.entware.net left the last kilobyte of larger files unsent to
BusyBox's wget, from the build machine as well as from the emulated printer (plan Q43).

### A flash that broke off, 2026-12-05 (the same printer; docs/chips.md, recovery)

The emulated printer of the section above, started without the launcher's window list
(`scribbler start` and one view window), no speed-ups, host load 9 to 30. To break a flash at
a known point, the flasher on that test printer's usershare was put behind a test wrapper
that, once, lets it run in small steps and kills it when the kernel's own count says it has
sent a set number of bytes down the chip's line. (Cutting the emulator's power in the middle
of an upload did not do at the time: the emulator then kept the old, whole program in the
chip; fixed since in scribbler, 9107e92.)

| Check | Seen |
|---|---|
| eBoard (a Nations boot stage): the upload killed, the printer switched off | `IAPCommand` killed after 9278 bytes; the emulated chip then held 9216 bytes of the 39336 (9 blocks), marked as a part of a program |
| The next power-on, nobody touching anything | `ocfs chips: to flash at this power-on (Kalico d949eb53): eBoard.hex`, "eboard: flashing eBoard.hex (try 1 of 3)", "flashed", "all chips are on OCFS's Kalico d949eb53"; the chip holds OCFS's image byte for byte again; Klipper ready, the four chips report `d949eb53` |
| The mainboard (the ROM loader): a flash that fails | on another printer (below) `ISPCommand` failed its read-back in all three tries of one power-on, with the host's load at 30: `ocfs chips: mcu: FAILED after 3 tries (...)`, `NOT flashed: mcu. Switch the printer off, wait ten seconds and switch it on`, and the boot went on. At the next power-on: "mcu: flashing mainBoardGD.hex (try 1 of 3)", "flashed"; Klipper ready |
| The flashers missing from usershare | "no flashers on usershare ...: nothing flashed, tried again at the next power-on"; the boot went on |
| The mainboard holding a part of a program | `ISPCommand` killed after 12213 bytes left 11776 bytes of the image in the emulated chip. (The emulator at first refused to start a printer in that state; with its fix, scribbler 038a084, the chip is a dead chip in a running printer.) The next power-on: the emulator reports the chip's processor locked up; `ocfs chips: to flash at this power-on (Kalico d949eb53): mainBoardGD.hex`, "mcu: flashing mainBoardGD.hex (try 1 of 3)", "flashed", "all chips are on OCFS's Kalico d949eb53"; the chip holds OCFS's image byte for byte; Klipper ready |

### A printer that keeps OpenCreator, and an update, 2026-12-05

"test - ocfs5 pro", new from the OpenCreator eMMC image of phases 4a and 6, its four chips
already on the modding group's Kalico `d949eb53` (emulated); the full package applied with
`pack.py apply --onto`; no speed-ups for the boots, fast heating for the print.

| Check | Seen |
|---|---|
| First boot on the kept printer | the phase 4a lines; then all four chips flashed with OCFS's builds although they reported the same version (plan Q36): the three Nations boards at the first try, the mainboard at the next power-on (the row above); afterwards the chips hold OCFS's bytes, and OpenCreator's updater flashed nothing |
| An update: the `-keep-spl` package of another version (`OCFS_VERSION=0.0.1-test`) onto that printer, after three changes to `/etc` by hand (the host name, a line added to `profile`, `issue` deleted) | the boot area's bytes unchanged by the package; `OCFS 0.0.1-test: setting up usershare (was: 0.0.0-dev)`, "nothing to move aside", `/usr/prog/etc merged with this root file system's /etc: 2 files taken, 2 changed files kept`; no chip flashed (the images are the same); Klipper ready. Afterwards `/etc/ocfs-version` is the new one, the host name and the added line are still there, and the deleted `issue` is back (a file that is missing is put in again; only a changed one is kept). OpenCreator's updater on this printer reported its `printer.cfg` conflict (no baseline): this image was installed by OpenCreator's own installer, not by OCFS's first boot (docs/upstream-proposals.md, 6) |

### From an empty eMMC, 2026-12-05

"test - ocfs5 empty": an eMMC image of zeros with the full package written by `pack.py apply`
(no `--onto`; not by the cloner): only the boot area, the two kernels, the two root file
systems and the `ota` flag hold anything; usershare, userdata and the rest are zeros. The four
chips emulated, holding FlashForge's chip firmware. No speed-ups; host load 13 to 35. (scribbler
would not make a printer from such an image; the printer was made from another image and its
disk replaced: the wish is with scribbler.)

| Check | Seen |
|---|---|
| First boot formats and sets up usershare and userdata | "setting up usershare (was: not set up by OCFS)", `/usr/prog/etc` made, the firmwareres defaults written |
| The chips, early (plan Q50) | `ocfs chips: to flash at this power-on (Kalico d949eb53): eBoard.hex heaterBoard.hex levelBoard.hex mainBoardGD.hex (now, 33 s after the start)`: all four flashed at the first try, with the flashers from the root file system's own copy (usershare has none yet), before the model question |
| The model question | shown; answered by a tap. **The tap meant for the Pro chose the Creator 5** (plan Q52: the question's coordinates; being changed). The run went on as a Creator 5 |
| The install, with no network | `ocfs install: done; ...`, `MACHINE=Creator5` written, `ocfs first boot: done` |
| Klipper | `ocfs chips: Klipper connected to the four chips (its state: ready); all report d949eb53` |
| The screen | GrumpyScreen with "Waiting for Moonraker to start..." (there is no Moonraker before the network steps). **It took no touches** (plan Q49; found on another OCFS printer and worked around since; the work-around is not yet in a package that has run) |
| During the install the screen | stays on the question's "THANK YOU" for the minutes of the install: nothing tells the user it is working (to do) |

### From an empty eMMC with erased chips, 2026-12-05 (later)

The same printer made again: an eMMC image of zeros with the full package of that afternoon
(sha256 `8eca5fac929d...`) written by `pack.py apply`; **the four chips erased** (their flash
files empty: no FlashForge firmware and no other anywhere in the printer); the emulated USB
Ethernet adapter for the network. No speed-ups for the boot, fast heating for the print;
host load 9 to 14.

| Check | Seen |
|---|---|
| The chips from erased | `ocfs chips: to flash at this power-on (Kalico d949eb53): eBoard.hex heaterBoard.hex levelBoard.hex mainBoardGD.hex`; the three Nations boards (their boot stage answering with no application behind it) flashed at the first try; the mainboard, a dead chip with an empty flash, through BOOT0 into its ROM loader, flashed at the first try; `all chips are on OCFS's Kalico d949eb53` |
| The model question without coordinates (CR1 A1) | `ocfs-ask-model: offering Creator5Pro`; a tap anywhere; `ocfs-ask-model: confirm Creator5Pro`; a tap; `ocfs-ask-model: chosen Creator5Pro`; `ocfs first boot: model Creator5Pro chosen on the touchscreen` |
| The install from a seed without the modding group's prebuilt files (plan Q54) | all steps; `ocfs first boot: done` |
| Licence texts in the image | `/usr/share/licenses` (Buildroot's manifest and texts for 28 packages, the other parts' texts) is in the root file system's file list |
| The touch panel for the screen program (plan Q49) | `ocfs: the touch panel is /dev/input/event1; /dev/input/event2 links to it for the screen program` |
| Klipper | `ocfs chips: Klipper connected to the four chips (its state: ready); all report d949eb53` |
| The network steps over the adapter | "the network is up", Moonraker installed (about six minutes), `Klipper is starting again` (restarted over its socket, plan Q53) and ready again, the web interface, Entware |
| Homing | `G28`: `homed_axes` xyz |
| The screen at idle | GrumpyScreen's home page with OpenCreator's welcome prompt, as on a printer installed by OpenCreator's own installer. (Its text says the settings were imported from FlashForge's calibration: on an erased printer there was none to import, and the defaults are in force. To do: say so to the user) |
| The test print (`tests/CR3-print/print.gcode`, fast heating) | complete; in the printer's own time 568 s of printing, 620 s in all (a printer installed by OpenCreator's own installer on FlashForge's system: 564 s and 616 s for the same file); 1500 s on the loaded host, where the emulator ran at about four tenths of real time with Entware installing beside the print. Then `ocfs network steps: done: Moonraker, the web interface, the timelapse and Entware are installed` |

### Fetch, don't ship: from an empty eMMC with erased chips, 2026-12-05 (evening)

The package without OpenCreator's file tree and Kalico (plan Q55; sha256 `a3d43e658716...`,
56.6 MB), on the same emulated Creator 5 Pro: an eMMC of zeros, the four chips erased, the
emulated USB Ethernet adapter. No speed-ups for the boots.

| Check | Seen |
|---|---|
| Nothing of the two repositories in the image | the image's file list has no git repository, no `printer*.cfg`, no `klippy` folder (the build stops if it had); `seed/stack/pins` names the two commits |
| First start: chips, model | as before: four chips flashed from erased at the first try, the model chosen with two taps |
| First boot stops for the fetch | `ocfs first boot: OpenCreator is fetched once the printer has a network (a USB Ethernet adapter, or a USB stick with the file ocfs-wifi.txt); then the printer restarts and installs it`, `ocfs first boot: waiting for the fetch: it goes on at the next start`, `ocfs: this printer has no OpenCreator yet: the fetch is started in the background` |
| The fetch brings the network up by itself, sets the clock, fetches by commit id | `ocfs fetch: fetching opencreator-fs at 9e4954a3 from https://github.com/FlashForge-C5-Modding-Group/opencreator-fs.git`, `ocfs fetch: fetching kalico at f5241ebb from ...`, `ocfs fetch: done: ...; the printer restarts and installs them` (about two and a half minutes after the model was chosen) |
| The screen while fetching | the "fetching" picture, the right way up |
| The printer restarts by itself | `reboot: Restarting system`, the second start |
| The install from the fetched commits | `ocfs first boot: installing OpenCreator from the fetched commits (a few minutes; no network needed)`, all steps, `ocfs install: done; ...`, `ocfs first boot: done` |
| Klipper, the network steps | `Klipper connected to the four chips (its state: ready)`, Moonraker, the web interface, Entware, `ocfs network steps: done` |
| An ordinary boot of the installed printer | start to Klipper ready: 110 s on the host at load 9 (the printer installed by OpenCreator's own installer: 128 s at load 13) |
| Homing | `G28`: 21.9 s in the printer's time, 33.9 s on the host (load 8) |
| The test print (fast heating), printer time and host time | complete: 566 s of printing, 619 s in all, in the printer's own time; 929 s on the host at load 8 to 9. The reference printer: 564 s, 616 s; 934 s on the host. The same |
| A commit id that is not the repository's | refused (on the build machine: `fetch_pin` with a made-up id) |
| The Wi-Fi file | on the build machine only: the network is written with mode 0600 as a derived key; the made-up password appears in no output, log or the written file; a short password and a missing name are refused |

Found in this run and corrected in the sources: at the second start first boot moved OCFS's
own `/usr/prog/etc`, `nginx` and `mjpg-streamer` aside as if they were FlashForge's.

Also seen in this run, and not OCFS's: an earlier attempt at the same print ended after 411
printer seconds with `MCU 'mcu' shutdown: Stepper too far in past` while the host's load
rose from 6 to 12 (the emulator's timing under load); and after that abort OpenCreator
cancelled two new prints at their start ("no filament detected in selected T0") until the
printer was switched off and on.

### The Wi-Fi file on a USB stick (2026-12-05, package d8792c16)

Emulator, no speed-ups: an all-zero eMMC, erased chips, no USB Ethernet adapter, the
emulator's Wi-Fi with its two test networks.

| Step | Seen |
|---|---|
| No network | `ocfs fetch: waiting for a network: ...`, and the screen's picture "no network yet" with the file's name and its two lines, upright |
| A stick with `ocfs-wifi.txt` naming the open test network | `ocfs fetch: Wi-Fi: a USB stick with ocfs-wifi.txt`, `... is saved (the password is not shown) ...`, `the network is up`, both commits fetched, the printer restarts |
| The second start | `usershare was cleared by OCFS at an earlier start: nothing to move aside`, the install, `Root login added: user opencreator`, `ocfs first boot: done` |
| After the install | OpenCreator joins the saved network by itself; `ocfs network steps: the network is up` |
| A stick naming the network with a password | Failed in package d8792c16 (`the password in ocfs-wifi.txt is not usable`: the image's `wpa_passphrase` reads a passphrase only from a terminal). Corrected: the step writes the network's entry itself. Seen with the next package (604a2854; the chips already flashed): saved, `the network is up`, both commits fetched, restart, the second start |
| The password on the console | not there (searched) |
| The network steps over Wi-Fi | dryer, Moonraker, the web interfaces: done. Entware: begun and going on (its packages arriving and unpacking, read from the stopped printer's storage) when the run was ended after 15 minutes in it at a host load of 10 to 26; not seen to its end over Wi-Fi (over the emulated Ethernet adapter: seen) |

### Built from source throughout: from an empty eMMC with erased chips (2026-12-06, b14)

The first package whose root file system, C library and compiler run-time are built with
OCFS's own toolchain (`OCFS_TC=own`), whose chips' firmware is built with an Arm compiler
built from Arm's source, and whose SPL reads the eMMC with U-Boot's GPL code and the clean
room's slot choice (sha256 `c6909ed978d4...`, 58.2 MB). Each model was made by scribbler's
`create` from the package (an eMMC of zeros with the package written on it, the four chips
erased) and taken through its first start by scribbler's shipped recipe, on the emulated
USB Ethernet adapter, with fast heating (the recipe's setting); no heat soak; the print
probes its own mesh. Host times at the load named (other jobs shared the machine).

| Check | Creator 5 Pro | Creator 5 |
|---|---|---|
| The chips flashed from erased with the own-toolchain builds | all four at the first try; `all chips are on OCFS's Kalico d949eb53` 4 min 51 s after switch-on | all four at the first try, before the model question (5 min 40 s after switch-on) |
| The model question | answered with two touches: `model Creator5Pro chosen on the touchscreen` | answered with two touches: `model Creator5 chosen on the touchscreen` |
| Fetch, restart, install | both commits fetched, the printer restarted by itself (7 min), `ocfs first boot: done` at 14 min 25 s | both fetched, the restart (7 min 37 s), `ocfs first boot: done` at 13 min 37 s |
| The network steps | done after 42 min 43 s (load 7 to 28); the web interfaces' step failed once and passed at its second try | done after 29 min 8 s (load 4 to 18), each step at its first try |
| Klipper ready | at 58 min; klippy names each chip's build `Kalico d949eb53 / gcc: (OCFS from Arm GNU Toolchain 13.2.Rel1 sources) 13.2.1` | at 42 min 49 s; the same names; the recipe's second start, on simulated chips: ready in 1 min 37 s |
| The eMMC pads | the kernel: `Set SD voltage: 1.8V (reg: 0x40000000 -> 0xc0000000)`, as on the printer's own system | the same, the emulator now handing over the SPL's state (`0x80000000` before the kernel's two writes) |
| A later start, chips emulated | start to Klipper ready 113 s (load 7.5) | about 95 s after the start command returned (load 8.8) |
| Homing | `G28`: `homed_axes` xyz; 24.6 s in the printer's time, 33.4 s on the host (load 6.5) | `homed_axes` xyz; 26.2 s in the printer's time, 32.2 s on the host (load 8.9) |
| The test print (fast heating), printer time and host time | complete: 567.9 s of printing, 621.1 s in all, in the printer's own time; 891 s on the host at load 6 to 8. b11's run: 566 s, 619 s, 929 s | complete: 567.1 s of printing, 617.9 s in all, in the printer's time; 910 s on the host at load 5 to 27 |

Seen in these runs and not OCFS's: before Moonraker is installed, OpenCreator's AFC
`PREP` stops Klipper with `'AFCExtruderStats' object has no attribute 'last_blade_changed'`
(the same in runs of OpenCreator on FlashForge's system; Klipper is restarted once Moonraker
is there); at a Klipper start with emulated chips, `Timeout on connect` to one to three of the Nations
boards and a retry, then ready;
the mainboard's debug line `Timer too close count=1` once or twice during the mesh, without a stop;
once, during the fetch over the emulated USB adapter, a kernel warning from the USB host
driver's scheduler (`dwc2_hcd_qh_add`), after which the fetch went on.

### One package per model, no question (2026-12-12, development build 0.1.1-dev)

The packages `OCFS-creator5-0.1.1-dev.ingenic` (sha256 `fc8e217ea345...`) and
`OCFS-creator5pro-0.1.1-dev.ingenic` (sha256 `8048d2770ca1...`), built from one root file
system; they differ only in the model record in `ota.bin` (and the package name the burn
configuration carries). Speed-ups: fast heating. The printers had no access beyond the host
(no internet), so a printer without OpenCreator stops where it waits for its first network.

**From an empty eMMC** (each printer made by scribbler's `create`, its disk then written
again by `pack.py apply` onto zeros; for the Pro the two disks were compared and are
identical; the four chips erased and emulated):

| Check | Creator 5 Pro | Creator 5 |
|---|---|---|
| No question | no line of the old question; nothing touched | the same |
| The model | `ocfs first boot: model Creator5Pro, from the package` | `ocfs first boot: model Creator5, from the package` |
| The chips from erased | all four at the first try, `all chips are on OCFS's Kalico d949eb53` | the same |
| Then | `waiting for a network` (no internet here) | the same |

**An update onto an installed printer** (scribbler's golden printers `creator5-pro-ocfs` and
`creator5-ocfs`, made on 2026-12-05 from the one-package build b13 with the model chosen on
the touchscreen; the new package written with `pack.py apply --onto`, which keeps usershare
and userdata; the chips switched to emulated):

| Check | Creator 5 Pro | Creator 5 |
|---|---|---|
| First boot runs again (a new version) | `model Creator5Pro, from the package`; `install-app-startup: model Creator5Pro from /usr/data/ocfs-machine`, `MACHINE=Creator5Pro` | `model Creator5, from the package`; `MACHINE=Creator5` |
| The chips | the four flashed with this build's images, `all chips are on OCFS's Kalico d949eb53`; `ocfs first boot: done` | the same |
| Klipper ready | 55 s after the start command (host) | 68 s |
| Homing | `G28` ok | `G28` ok |
| The test print (`tests/CR3-print/print.gcode`) | complete | complete; 568.8 s of printing, 811 s on the host |
| scribbler's height check (new in scribbler on 2026-12-12) | **floating**: layer 1 laid 2.81 mm above the bed where the G-code asked for 0.30 mm | **floating**: the same, 2.81 to 2.83 mm |

The height check flags the test print on both models. Not caused by the model change (the
same on both, with the model each printer had before); see the control run below.

**Control:** the golden printer `creator5-ocfs` as it was made (b13, no new package, chips
simulated) prints the same file 2.81 mm above the bed too (`wrong-height`, print complete in
564.7 s). The flagged height therefore predates the two packages: every OCFS test print so far
was laid in the air, and nothing showed it until scribbler's height check.

**Settled the same day: the print is on the bed; the check measures the wrong point.**
scribbler's height check reports the height of the bare carriage's probe pin, not of the
nozzle of the head the carriage carries. Each head's nozzle hangs `tN_measure_z - station_z`
below the pin (T0 2.538 mm with CR3's defaults, which are OpenCreator's factory figures), and
Kalico raises the carriage by exactly that through its G-code Z offset. With the carriage at
2.812 mm (T0) and 2.819 mm (T1), the nozzles were at 0.274 mm for a G-code height of 0.30 mm.
CR3's `z_offset_tN` of 0 is right: it is the baby-stepping added on top. Nothing to change in
OCFS; reported to scribbler.

### Both packages from an empty eMMC to a print (2026-12-12, the same 0.1.1-dev packages)

Each printer made by scribbler's `create`, its disk then written again by `pack.py apply`
onto zeros, the four chips erased and emulated. **Outside access on for the first start
only** (for the fetch of OpenCreator and Kalico and the network steps), then off for the
print. Speed-ups: fast heating.

| Check | Creator 5 Pro (`8048d2770ca1...`) | Creator 5 (`fc8e217ea345...`) |
|---|---|---|
| No question | no line of the old question; nothing touched | the same |
| The model | `ocfs first boot: model Creator5Pro, from the package` | `ocfs first boot: model Creator5, from the package` |
| The chips from erased | all four at the first try, `all chips are on OCFS's Kalico d949eb53` | the same |
| The fetch, the restart, the install | `ocfs fetch: done`, the printer restarts by itself, `ocfs install: done`, `ocfs first boot: done` | the same |
| The network steps | `ocfs network steps: done` | the same (the web step failed once and passed when tried again) |
| Klipper ready, outside access off | 75 s after the start command (host) | 126 s |
| Homing | `G28` ok | `G28` ok |
| The test print | complete, 836 s on the host, with the chips **simulated**: on emulated chips Klipper shut down twice at the same place, T0's pick-up (`Timer too close`, then `Stepper too far in past` on the mainboard chip), an emulator timing fault reported to scribbler | complete, 1092 s on the host, on emulated chips |
| The nozzle's true height, G-code 0.30 mm | T0 0.271 mm, T1 0.271 mm | T0 0.276 mm, T1 0.276 mm |
| scribbler's 3D view | both tools' lines flat on the bed | the same |

The console line `ocfs chips: Klipper connected to the four chips ...` did not come on either
printer: `firstboot/steps/mcu.sh check` prints it only at a power-on that flashed chips and
only once OpenCreator is installed, and on an empty printer those are two different
power-ons. To do: keep the "flashed, not yet seen by Klipper" note on userdata instead of in
`/tmp`, so the line comes at the first start Klipper reaches the chips.

Not seen in the emulator yet: the refusal of a package for the other model on a printer that
still has FlashForge's start-up script (host tests only: `firstboot/host-tests/test_model.py`),
and first boot running again when the other model's package of the same version is written.
