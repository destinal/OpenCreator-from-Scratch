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
