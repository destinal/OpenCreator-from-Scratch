# CR1: the start-up script `/usr/prog/app_startup.sh`

**Amendment A2 (2026-12-12)** at the end: there is no model question any more. Each OCFS
package is built for one model and names it; first boot writes it to `/usr/data/ocfs-machine`,
and the installer takes the model from there. Amendment A1 (the question `ocfs-ask-model`) is
withdrawn with the program and kept below for the record.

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

Decided (QUESTIONS.md Q1): an existing `MACHINE=` line, then `/usr/data/ocfs-machine`, then
a question on the touchscreen, the program `ocfs-ask-model`. The question: amendment A1.
**Superseded by amendment A2 (2026-12-12): two packages, one per model; no question.**

## Amendment A1 (dirty room, 2026-12-05): the model question needs no touch coordinates

A design change of OCFS's own. FlashForge's printer asks no such question, and nothing here
comes from a FlashForge program or file. The facts below come from OpenCreator's `driver.sh`
(opencreator-fs, MIT), GrumpyScreen's `lv_drv_conf.h` and `src/guppyscreen.cpp`, scribbler's
touch emulation (`qemu/hw/mips/x2600.c`), and the Linux input API. Where A1 and the
implementation's present behaviour disagree, A1 holds. Q1's order and rules stay as they are.

### Why

`ocfs-ask-model` now chooses a model from where the screen is touched. It reads the
coordinates as landscape: it scales x to 800 and y to 480 by the device's reported maxima,
takes the left half for Creator 5 and the right half for Creator 5 Pro, and ignores the top
140 rows. Any second touch then confirms. Nobody knows the touch panel's raw frame on a real
printer:

- OpenCreator loads the driver with `gtp_x_coords_max=800 gtp_y_coords_max=480`, no flip and
  no exchange (step 10 above). That gives the reported range, not the direction of the axes.
- GrumpyScreen reads touches through LVGL's evdev driver with calibration on
  (`EVDEV_CALIBRATE 1`), and it keeps saved calibration coefficients. What it does with raw
  values therefore depends on a calibration, and says nothing certain about the raw frame.
- scribbler's emulated panel reports in the panel's portrait frame: the point (X, Y) of the
  800 x 480 picture arrives as (Y, 799 - X). That was chosen to make GrumpyScreen work and
  was not measured on a printer. In the emulator, taps on the right half gave `Creator5`,
  and the confirming touch then confirmed the wrong model.

A wrong model gives the printer the wrong Klipper configuration. The question must
therefore not depend on WHERE the screen is touched. Only WHEN a touch happens counts.

### What stays (the interface to the caller)

- Command line: no arguments. With any argument the program writes a usage line to stderr,
  prints nothing on stdout and exits 1.
- On a confirmed answer it writes exactly one line to stdout, `Creator5` or `Creator5Pro`
  followed by a newline, and exits 0. It prints nothing else on stdout at any time. The
  caller (`install-app-startup.sh`, OCFS's first boot) uses only stdout and the exit status.
- There is no timeout and no default. Without an answer the program runs until it is
  killed, and a killed program has printed nothing on stdout (Q1 (a)).
- The program reads and writes no file but the frame buffer and the input devices.
  `/usr/data/ocfs-machine` and `MACHINE=` stay the caller's business (Q1).
- If the frame buffer cannot be used (it cannot be opened or mapped, its depth is neither
  16 nor 32 bits, or `OCFS_FB_GEOM` is malformed), the program writes one line to stderr,
  prints nothing on stdout and exits 2.
- The test environment variables stay: `OCFS_FB`, `OCFS_FB_GEOM` (for a plain file: 32 bpp
  B,G,R,A, default 480x800) and `OCFS_TOUCH`. `OCFS_TOUCH` reads one file of
  `struct input_event` records instead of every `/dev/input/event*`. At its end the program
  tries again at least every 50 ms, so it follows the file as it grows.
- The picture stays as now. The program draws an 800 x 480 landscape picture. On a portrait
  frame buffer (480 x 800) the picture is turned a quarter turn counter-clockwise: landscape
  point (x, y) goes to frame-buffer pixel (y, 799 - x). A landscape frame buffer gets the
  picture as it is. The program draws into the visible area (the pan offset) and unblanks the
  screen as now. A1 changes none of this.

### The question

Four kinds of page. Each is a whole-screen picture. **Every page shows the same picture
wherever it is touched: no buttons or areas.** All text is in capitals, centred, one
sentence per line, in this order from the top. Sizes and colours are the implementer's
choice, with these rules: the model's name is the largest line, every line fits the 800 x 480
picture, and the confirmation page has a background colour plainly different from the offer
pages', so the change can be seen. Only the characters A-Z, 0-9, space and `?` are used.

1. **Offer, Creator 5 Pro** (time `T_OFFER` = 8 s):
   `IS THIS PRINTER A` / `CREATOR 5 PRO?` / `TOUCH THE SCREEN NOW FOR YES` /
   `THE OTHER MODEL IN <n> SECONDS`
2. **Offer, Creator 5** (time `T_OFFER` = 8 s):
   `IS THIS PRINTER A` / `CREATOR 5?` / `NOT THE PRO` / `TOUCH THE SCREEN NOW FOR YES` /
   `THE OTHER MODEL IN <n> SECONDS`
3. **Confirmation** of model M (time `T_CONFIRM` = 10 s):
   `YOU CHOSE` / `CREATOR 5 PRO` or `CREATOR 5` / `TOUCH THE SCREEN AGAIN TO CONFIRM` /
   `DO NOTHING TO CHOOSE AGAIN` / `BACK TO THE QUESTION IN <n> SECONDS`
4. **Done** (stays until another program draws): `CREATOR 5 PRO` or `CREATOR 5` /
   `THANK YOU`

`<n>` is the number of whole seconds left, rounded up: 8 (or 10) when the page appears, down
to 1. `SECONDS` becomes `SECOND` when `<n>` is 1. The line is redrawn each time `<n>`
changes. A redraw is not a new page: it writes no stderr line and does not restart the
settle time (below).

Order:

- The program starts with page 1. Then come pages 2, 1, 2, ..., each shown for `T_OFFER`.
  This goes on without end.
- A touch that counts (below) on an offer page chooses that page's model. Page 3 for that
  model follows at once.
- On page 3, a touch that counts confirms. Page 4 follows, then the stderr line
  `... chosen <model>` and the model word on stdout, and the program exits 0. If
  `T_CONFIRM` passes with no counting touch, the program goes back to page 1 (always page
  1, whichever model had been chosen). This undoes a stray or wrong touch by waiting, never
  by another touch.
- A page's time is measured from the moment it has been drawn. A page changes within 100 ms
  of its due time.

### What a touch is, and when it counts

- **Touched / not touched.** The program keeps one state for all its devices together. It
  starts as not touched. A **press** is `EV_KEY BTN_TOUCH` with value 1, or `EV_ABS
  ABS_MT_TRACKING_ID` with a value >= 0, read while the state is not touched. It sets the
  state to touched. A **release** is `BTN_TOUCH` with value 0, or `ABS_MT_TRACKING_ID` -1,
  read while touched. It sets the state to not touched. Any other press or release report
  changes nothing. That covers repeats while touched, a release while not touched, and a
  second finger. Every other event (positions included) is ignored.
- **Time of an event**: the program's monotonic clock when it reads the event. The
  timestamp inside the event is not used. The program reads its devices at all times,
  during every page and its settle time too, so the state always follows the panel.
- **Settle**: `SETTLE` = 200 ms after a page has been drawn.
- **A press counts** for the page on show when it is read at or after that page's drawn
  time plus `SETTLE`. A press read earlier does not count. That includes a press made
  before the page appeared or before the program started, and a press bounced after the
  previous page's release. Neither does its release, on whatever page it comes.
  **A choice or a confirmation therefore always needs a release and then a fresh press,
  made on the page in question.** The release of a counting press makes the choice
  (offer page) or the confirmation (page 3).
- **A counting press holds its page.** If a page's time runs out while its counting press is
  still held, the page stays on show, its countdown stays as drawn, and nothing changes
  until the release. The release then acts as above. A press that does not count does not
  hold its page: the page changes on time, and the touch still does not count on the next
  page.
- There is no minimum or maximum duration of a touch, and no debounce other than `SETTLE`.
- **Devices.** These stay as now: every `/dev/input/event*` that reports `EV_ABS` (or the
  `OCFS_TOUCH` file, which is taken even if it answers no ioctl). The program no longer
  reads axis ranges or positions, and it needs no `EVIOCGABS`. A device that returns an
  error or end of file (other than the `OCFS_TOUCH` file at its end) is no longer watched.
- **No touch device.** If none can be opened at the start, the program writes
  `ocfs-ask-model: no touch device yet; waiting` once and shows the pages as usual. It then
  looks again for devices (or for the `OCFS_TOUCH` file) every second until it has one, and
  it does so again whenever none is left. These retries print nothing.

### Lines on stderr

The program writes one line to stderr when each page appears (not on a countdown redraw).
Each line is written whole and flushed at once, so a console that passes stderr on shows it
as it happens:

| Page | Line |
|---|---|
| 1 | `ocfs-ask-model: offering Creator5Pro` |
| 2 | `ocfs-ask-model: offering Creator5` |
| 3 | `ocfs-ask-model: confirm Creator5Pro` or `ocfs-ask-model: confirm Creator5` |
| 4 | `ocfs-ask-model: chosen Creator5Pro` or `ocfs-ask-model: chosen Creator5` (written before the model word goes to stdout) |

A page's line is written after the page has been drawn. The page's times run from the
moment it was drawn. The program's other stderr lines (errors, the waiting notice, usage)
also start with `ocfs-ask-model: `. None of them starts like a page line (`offering`,
`confirm`, `chosen` after the prefix).

### Test vectors (host, with `OCFS_FB` a plain file, `OCFS_TOUCH` a file the test appends to)

Notation: `P1`, `P2`, `C`: the moment the test reads the line of page 1, page 2 or page 3.
`tap at t` means a press at t and a release at t + 0.2 s. A press or release is written as
`BTN_TOUCH` 1/0 together with `ABS_MT_TRACKING_ID` 0/-1, each followed by `EV_SYN`, unless the
vector says otherwise. Page lines are expected within 0.3 s of the time stated, and "no
line" means none for the time stated. The test kills the program at the end where it has
not exited. Except where a vector says otherwise, stdout must be empty while the program
runs. Real times are used, and the vectors may run side by side, each with its own files.

| # | Events | Expected |
|---|---|---|
| M1 | tap at P1+1; tap at C+1 | `offering Creator5Pro`, `confirm Creator5Pro`, `chosen Creator5Pro`; stdout `Creator5Pro\n`; exit 0 |
| M2 | none, for 17 s | `offering Creator5Pro` at 0, `offering Creator5` at 8 s, `offering Creator5Pro` at 16 s; stdout empty |
| M3 | tap at P2+1; tap at C+1 | ..., `offering Creator5`, `confirm Creator5`, `chosen Creator5`; stdout `Creator5\n`; exit 0 |
| M4 | tap at P1+1; nothing on page 3; then tap at the next P2+1; tap at C+1 | `confirm Creator5Pro`, then `offering Creator5Pro` at C+10, `offering Creator5` 8 s later, `confirm Creator5`, `chosen Creator5`; stdout `Creator5\n` |
| M5 | a press already in the file when the program starts; release at P1+1; tap at P1+2; tap at C+1 | no line between P1 and P1+2; then `confirm Creator5Pro` and `chosen Creator5Pro` |
| M6 | press written as soon as P1 is read (it must be read within `SETTLE`); release at P1+1; tap at P1+2; tap at C+1 | no `confirm` before P1+2; then `Creator5Pro` |
| M7 | press at P1+7, release at P1+9.5; tap at C+1 | no `offering Creator5` at P1+8; `confirm Creator5Pro` at P1+9.5; `Creator5Pro` |
| M8 | tap at P1+1; press written as soon as C is read, release at C+1; nothing more | no `chosen`; `offering Creator5Pro` at C+10 |
| M9 | tap at P1+1; press at C+9, release at C+11 | no `offering` at C+10; `chosen Creator5Pro` at C+11; `Creator5Pro` |
| M10 | press written as soon as P1 is read, held; release at P1+9 (on page 2); tap at P2+2; tap at C+1 | `offering Creator5` at P1+8 as usual; no line at the release; `confirm Creator5`; `Creator5` |
| M11 | as M1, written with `ABS_MT_TRACKING_ID` only (no `BTN_TOUCH`) | as M1 |
| M12 | as M1, with each press carrying `ABS_MT_POSITION_X/Y` and `ABS_X/Y`: (10, 10) on page 1, (5000, 5000) on page 3; and as M3 with (790, 470) then (0, 0) | as M1 and as M3: positions change nothing |
| M13 | at P1+1: press, press again 0.1 s later, release 0.1 s after that; nothing more for 3 s; tap at C+4 | one `confirm Creator5Pro`, no `chosen` before C+4; then `chosen Creator5Pro` |
| M14 | `OCFS_TOUCH` names a file that does not exist; created (empty) at P1+3; tap at P1+5; tap at C+1 | `ocfs-ask-model: no touch device yet; waiting`; `offering Creator5Pro`; `confirm Creator5Pro`; `Creator5Pro` |
| M15 | `OCFS_FB` names a missing file; another run with `OCFS_FB_GEOM=bad` | exit 2, stdout empty, one stderr line starting `ocfs-ask-model: ` |
| M16 | any argument | exit 1, stdout empty, a usage line on stderr |
| M17 | frame buffer 480x800 and, in another run, `OCFS_FB_GEOM=800x480` | after `offering Creator5Pro`, after `offering Creator5` and after `confirm ...`, the file's pixels differ between each two of these pages. The background colour of page 3 differs from page 1's (sampled away from the text). For the same page, landscape pixel (x, y) of the 800x480 run equals pixel (y, 799 - x) of the 480x800 run. Every pixel's fourth byte is 0xFF. |

## Amendment A2 (2026-12-12): the model comes from the package; no question

A design change of OCFS's own, at the owner's request ("two images, one for each box"; no
prompt). Nothing here comes from a FlashForge program or file. Where A2 and A1 or Q1 disagree,
A2 holds. A1 is withdrawn: `ocfs-ask-model` is no longer built or installed.

- OCFS's build writes two packages, `OCFS-creator5-<version>.ingenic` and
  `OCFS-creator5pro-<version>.ingenic`, the same system in each. The packer writes the model
  into the `ota` partition, in the 512-byte sector after the boot flag: `ocfs-model=Creator5`
  or `ocfs-model=Creator5Pro`, a newline, zeros. The boot stage reads only the flag's sector.
- First boot (not this part: `firstboot/steps/model.sh`) writes that model to
  `/usr/data/ocfs-machine` before CR2's set-up runs the installer, replacing what the file
  said. A package that names no model leaves the file as it is.
- `install-app-startup.sh TEMPLATE` (no second argument) takes the model, first found of:
  1. `/usr/data/ocfs-machine` (one word, as before);
  2. the `MACHINE=` line of an existing `/usr/prog/app_startup.sh`.
  With neither, it writes one line to stderr that names the two packages, writes nothing
  and exits 1. It asks nothing and never writes `/usr/data/ocfs-machine`.
- The rest of this specification (the script's behaviour, the `MACHINE=` line's form) is
  unchanged.

Test vectors (host and target):

| # | Given | Expected |
|---|---|---|
| A2-1 | `/usr/data/ocfs-machine` says `Creator5`, no script | `MACHINE=Creator5`, exit 0 |
| A2-2 | the file says `Creator5Pro`, the script says `MACHINE=Creator5` | `MACHINE=Creator5Pro` |
| A2-3 | no file, the script says `MACHINE=Creator5` | `MACHINE=Creator5`, the file still absent |
| A2-4 | the file says `nonsense`, the script `MACHINE=Creator5` | "ignoring /usr/data/ocfs-machine", `MACHINE=Creator5` |
| A2-5 | no file, the script says `MACHINE=Creator6` | exit 1, "the printer's model is not known" on stderr, the script unchanged |
| A2-6 | neither | exit 1, no script written |
