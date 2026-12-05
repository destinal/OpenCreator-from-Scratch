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
| CR1 `app_startup.sh` | vectors 1-8: `/etc` copied and bound once, the modules loaded with their parameters, `firmwareExe` started and kept running, the control update run and the reboot, `MACHINE=` read by OpenCreator's `sed`; `ocfs-ask-model` (the first-boot model order: an existing `MACHINE=`, then `/usr/data/ocfs-machine`, then the screen) | a printer whose usershare can be thrown away (DESTRUCTIVE); for the question on screen, the touch emulation (blocked by the I2C repeated-start gap) |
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

An emulator does not run the SPL, set up DDR or drive real pins. These are checked on a
Creator 5 (Pro) flashed with Ingenic's cloner (phase 7), with USB-boot recovery at hand (plan
Q13):

| Check | Why only on hardware |
|---|---|
| The cloner writes the package (our burner, plan Q4) | the emulator has no USB boot ROM |
| The SPL starts, sets up DDR (plan Q10's parameters), reads the `ota` flag and starts the kernel with the right command line and memory layout | scribbler starts Linux in place of the SPL |
| Clocks and PLLs lock: the CPU at 800 MHz, the LVDS PHY and the panel's pixel clock | not modelled |
| The display on glass: picture, orientation, no flicker, backlight | the emulator shows the frame buffer, not the panel |
| Touch: the GT9xx answers at its address, the axes are right | the emulator's touch model and its I2C gap |
| Wi-Fi: the module's supply pin (PB07) powers it, it joins a network | the emulated module is there whatever the pin does |
| The buzzer's tone (CR8 `cmd_pwm`) | measured with a phone or a scope |
| The four chips flashed with CR4/CR5 and Klipper ready | the emulator's boot-stage models are not the real chips |
| A print, power-cycle, and OpenCreator's updater | end to end on the real thing |
| Recovery: the printer can be put back to FlashForge's firmware with the cloner | the escape route works before anyone else flashes OCFS |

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
