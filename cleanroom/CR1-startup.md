# CR1: the start-up script `/usr/prog/app_startup.sh`

## Where it sits

The root file system's last init script (S99) runs `/usr/prog/app_startup.sh` once, as root,
with `/bin/sh` (BusyBox ash), at the end of boot. By then `/usr/prog` (usershare) and
`/usr/data` (userdata) are mounted, and OpenCreator's early hook `/usr/prog/module/driver.sh`
(run by S11, long before) may already have started OpenCreator in the background. OCFS's own
root file system runs it the same way.

## What other programs rely on (the interface)

| Who | What they read or expect | Source |
|---|---|---|
| OpenCreator `startup/scripts/10-klipper.sh`, `startup/login/banner.sh`, `startup/opencreator_updater.py` (`detect_machine`), `plugin-manager/oc_plugin.py` | A line `MACHINE=<name>` in this file, at the start of a line (spaces allowed before it), `<name>` letters and digits: `Creator5` or `Creator5Pro`. The first such line counts. | opencreator-fs (MIT) |
| OpenCreator `firmware/driver.sh` | That this script bind-mounts `/usr/prog/etc` on `/etc` (driver.sh waits up to 60 s for `/etc` to be a mount point, then does it itself). | opencreator-fs |
| OpenCreator `firmware/firmwareExe` | That this script starts `/usr/prog/PROGRAM/software/firmwareExe` once, in the background, and that whichever of driver.sh and this script gets there first starts OpenCreator (`firmwareExe` takes the lock `mkdir /tmp/opencreator.boot`; a second copy only stays alive). | opencreator-fs `config-docs/CREATOR5_EARLY_BOOT.md` |
| OpenCreator `firmware/driver.sh` | That a pending board update (a file `Update` in the newest `/usr/prog/PROGRAM/control/<version>/`) or a FlashForge update on a USB stick is handled here, not by OpenCreator. OCFS has no FlashForge updates; see below. | opencreator-fs |
| scribbler (the emulator) | Reads and rewrites the `MACHINE=` line to match the emulated model. | scribbler `host/core/src/flashforge.rs` |

## Required behaviour, in order

1. **Model.** The file contains exactly one `MACHINE=` line near its top, `MACHINE=Creator5` or
   `MACHINE=Creator5Pro`. How OCFS decides which is CR1's open question (below); the line
   itself is written when the file is created at first boot and is not changed afterwards
   by anything but the user (or the emulator).
2. **Module `soc_mcu.ko`.** Load `/usr/prog/modules/soc_mcu.ko` with `enable_jtag_debug=1`. A
   failure (missing file, already loaded) is ignored.
3. **Wait** about 2 s (USB devices enumerate; the original waits here too).
4. **`/etc`.** If `/usr/prog/etc` does not exist: copy the root file system's `/etc` there
   (recursively, keeping links and modes), then `sync`. Then bind-mount `/usr/prog/etc` on
   `/etc`. If `/etc` is already a mount point (driver.sh did it), do nothing.
5. **USB stick updates.** OCFS has no FlashForge update packages. The script does not look
   for them. (OpenCreator's driver.sh runs `runRecovery.sh` from a stick itself.)
6. **Board update flag.** If the newest `/usr/prog/PROGRAM/control/<version>/` (versions sorted
   as version numbers, highest first) holds a file named `Update` and a `run.sh`, run that
   `run.sh` from its folder with its output appended to `/usr/data/logs/control_run.log`,
   `sync`, and reboot. (OCFS ships no such folder at first; OpenCreator's updater can stage
   one. Keeping the step keeps OpenCreator's "control update pending" rule true.)
7. **Module `8821cu.ko`.** Load `/usr/prog/modules/8821cu.ko power_on=PB07`; a failure is
   ignored.
8. **Stop services the screen program does not want:** `dhcpcd`, `adbserver.sh`, `adbd`
   (kill by name; absence is fine).
9. **Library path.** Export `LD_LIBRARY_PATH` with these folders of `/usr/prog` in front, the
   last named first: `openssl-1.0.2d/lib`, `curl-7.55.1/lib`, `ffmpeg-402/lib`, `x264/lib`,
   `libffi-3.4.4/lib`, `libsodium/lib`, `opencv-4.2/lib`, `mjpg-streamer`, `nim/lib`,
   `libzip-1.10.1/lib` (the same list OpenCreator's driver.sh sets; folders that do not exist
   do no harm).
10. **Module `gt9xx_touch.ko`** with these parameters (as OpenCreator's driver.sh passes):
    `gtp_i2c_bus_num=0 gtp_x_coords_min=0 gtp_y_coords_min=0 gtp_x_coords_max=800
    gtp_y_coords_max=480 gtp_x_coords_flip=0 gtp_y_coords_flip=0 gtp_x_y_coords_exchange=0
    gtp_version=0x4 gtp_regulator_name=-1 gtp_power_on_gpio=-1 gtp_reset_gpio=PC08
    gtp_irq_gpio=PC07 gtp_max_touch_number=2`. A failure is ignored.
11. **Start** `/usr/prog/PROGRAM/software/firmwareExe` in the background (OpenCreator's script,
    installed there by OCFS's first boot).
12. **Keep it running.** About 5 s later, if no process with `firmwareExe` in its command line
    runs, start it once more. (The original restores FlashForge's program at this point; OCFS
    has none to restore.)
13. Exit 0.

The script must not change `/usr/prog/module/driver.sh`, `/usr/prog/PROGRAM/software/firmwareExe`
or anything under `/usr/data`.

## Test vectors (state before -> what must be observed)

| # | Before | After |
|---|---|---|
| 1 | `/usr/prog/etc` absent, `/etc` not a mount point | `/usr/prog/etc` is a copy of the rootfs `/etc`; `/etc` is a bind mount of it |
| 2 | `/usr/prog/etc` present, `/etc` not mounted | no copy; `/etc` bound |
| 3 | `/etc` already a mount point | no second mount (one `/etc` line in `/proc/mounts`) |
| 4 | `firmwareExe` already running (driver.sh started it) | a second one is started (it stays idle by its lock); after 5 s nothing more |
| 5 | `firmwareExe` missing | the script still loads the modules and exits 0 within ~10 s |
| 6 | `control/2.0.1/Update` and `control/2.0.1/run.sh` present | run.sh runs once, log appended, the system reboots |
| 7 | `control/2.0.1/` without `Update` | run.sh not run |
| 8 | file read by OpenCreator's `sed -n 's/^[[:space:]]*MACHINE=\([A-Za-z0-9]*\).*/\1/p'` | prints exactly `Creator5` or `Creator5Pro` |

## Open question: which model

FlashForge ships a different script per model (the value is fixed in each model's update
package; the Pro's update also carries `PID=0029`, the plain Creator 5's `PID=0028`, which
OpenCreator does not read). OCFS needs a way to know at first boot. Options, to decide in
phase 2:

- two `.ingenic` packages (one per model) writing the model into a small OCFS area (the
  packer can put it in the `ota` partition after the boot flag, which the SPL ignores);
- keep the value from an existing `/usr/prog/app_startup.sh` when first boot finds a valid
  usershare from before;
- ask on the touchscreen at first boot;
- detect the hardware (the Pro has a chamber heater and filtration fans on the mainboard's
  outputs): only with Klipper running, so not at first boot.
