# The four controller chips: OCFS's firmware for them, and recovery

The Creator 5's main computer (the X2600) drives four controller chips over serial lines.
Klipper cannot run until all four run Kalico. OCFS builds that Kalico from source, carries
the four images in its root file system, and flashes them itself at power-on. This page
says what is built, when a chip is flashed, what is never done, and how to get a chip back
whose flash broke off.

**Nothing on this page has been tried on a real printer.** Each statement about the chips
is marked KNOWN (a documented protocol, OpenCreator's public notes, or the clean-room
specifications `cleanroom/CR4-iap.md` and `CR5-isp.md`), SEEN (in the scribbler emulator,
docs/test-plan.md) or NOT KNOWN (docs/plan.md, Q37 to Q42).

## The chips

| Board | Chip | Image | Serial line | Loader | Application area |
|---|---|---|---|---|---|
| mainboard (`mcu`) | GD32H737 | `mainBoardGD.hex` | `/dev/ttyS2` | the chip's ROM loader (the serial protocol of ST's AN3155), entered with BOOT0 (GPIO 50) high and a reset pulse (GPIO 49) | 0x08000000 to 0x08100000 |
| eBoard (`eboard`, tool head) | N32G455 | `eBoard.hex` | `/dev/ttyS5` | FlashForge's boot stage, in the first 64 KiB of the chip's flash | 0x08010000 to 0x08040000 |
| heaterBoard (`eheaterboard`) | N32G455 | `heaterBoard.hex` | `/dev/ttyS4` | the same | 0x08010000 to 0x08080000 |
| levelBoard (`levelboard`, probe) | N32G430 | `levelBoard.hex` | `/dev/ttyS7` | FlashForge's boot stage, in the first 16 KiB | 0x08004000 to 0x08010000 |

The areas are the ones Kalico's own update maker checks its builds against
(`scripts/build_c5_update.py`, GPL-3.0). FlashForge's boot stage on the three Nations
boards is in no firmware package: the copy in each chip is the only one.

## What OCFS builds

`./build.sh chips` builds Kalico for the four boards with Kalico's own update maker
(`build --board ...`), which also checks every image: its configuration, that all of it
lies in the board's application area, its reset vector. The compiler is Arm's GNU toolchain
13.2.Rel1, pinned in `sources.lock`. The result is `out/seed/mcu/`: the four `.hex` files,
`SHA256SUMS`, and `VERSION`, the version the chips then report to Klipper. It goes into the
root file system as `/usr/share/ocfs/seed/mcu/`.

The Kalico commit for the chips is the one OpenCreator's own files name for them
(`mcu-firmware/VERSION` in the pinned opencreator-fs; `build.sh` stops if `sources.lock`
disagrees). The chips therefore report the version OpenCreator's updater expects. That
alone did not keep the updater off them (SEEN): it flashes a chip it has no record for
unless the chip reports that version when it asks, and it asks before Klipper has reached
the three Nations boards. So, for the chips OCFS flashed and while the updater's `VERSION`
is the version of OCFS's images, `mcu.sh` writes the updater's own record of them
(`klipper/config/.opencreator-updater/mcu-flashed.json`). When the user later brings
opencreator-fs to a commit with newer chip firmware, the updater flashes its builds as on
any OpenCreator printer (docs/plan.md Q33, Q35).

## When a chip is flashed

`firstboot/steps/mcu.sh`, on the printer `/usr/share/ocfs/firstboot/steps/mcu.sh`:

0. **As early as a board can be reached** (`S22ocfsmcu`, `mcu.sh early`; in the first boot
   right after usershare is set up, before the long install): the chips without a note are
   flashed at once, from OCFS's own folder. See "How soon" below. What this step could not
   flash goes on to the next two, a few seconds later at the same power-on.
1. **Every boot, before the printer's software starts** (`S96ocfsmcu`, `mcu.sh stage`):
   for each chip, was it flashed with this root file system's image? The note is
   `/usr/data/ocfs/mcu-flashed` (the image's SHA-256 beside its name, written only after a
   flash that the flasher reported as good). Chips without that note have their image put
   into `/usr/data/opencreator/mcu-flash-pending/`. So: the first boot of OCFS flashes all
   four (it cannot ask a chip what it runs before Klipper is up, and a printer coming from
   FlashForge's firmware has chips Klipper cannot talk to at all); a later boot flashes
   nothing; an OCFS update that brings new images flashes the chips whose image changed.
2. **At that power-on, before anything wakes the boards** (`mcu.sh flash`): OpenCreator's
   `startup.sh` runs the folder's `flash.sh` before it starts Klipper and the script that
   releases the Nations boards from their boot stage. Each chip is tried up to three times,
   the three Nations boards with `IAPCommand`, the mainboard with `ISPCommand` (the
   clean-room flashers on usershare). A chip that took its image is noted and its file
   removed. A chip that did not stays in the folder: the boot goes on, the console and
   `/usr/data/ocfs/mcu-flash.log` say which chip and that switching the printer off and on
   tries again. There is no limit on the number of power-ons, and no way for a failed flash
   to stop the boot: each try ends by itself.
3. **Once Klipper is up** (`mcu.sh check`, in the background): if Klipper is ready and all
   four chips report OCFS's version, a line goes to the log, and after a flash also to the
   screen and the web interface's console. If Klipper says it cannot connect to a chip
   whose note says "flashed", the note is taken away, so the next power-on flashes that
   chip again (twice at most for one image; then it is only reported). A chip that reports
   another version is reported and left: OpenCreator's updater or the user flashed it since.

While OCFS's folder is there, OpenCreator's updater does not flash (it leaves the boards to
a flash that is waiting for a power-on). `mcu.sh status` prints the notes and what Klipper
says.

Why at power-on and not on the running printer: OpenCreator's live flash (`oc-mcu-flash`)
needs Moonraker, a ready Klipper and chips that already run Kalico. A printer coming from
FlashForge's firmware has none of these. After a power-on the three Nations boards wait in
their boot stage, and the mainboard's ROM loader needs nothing from its flash.

## How soon, and why it matters

FlashForge's boot stage on the three Nations boards has never been read, and what it does
when nobody wakes it is NOT KNOWN (docs/plan.md Q37): it may wait for ever, or it may start
the application after some seconds. With a whole application the difference does not
matter. With a broken one it decides whether a power-on gets the board back: a stage that
waits can be flashed whenever the main computer is ready; a stage that gives up after N
seconds must be reached within N, and a board that has started a broken program is silent
until the next power-on (the main computer has no line to reset these boards; KNOWN:
OpenCreator can only ask a running application to reset).

OCFS is therefore built for the worse case:

- The flash runs as early as it can: once the kernel has mounted usershare (the flashers)
  and userdata (the notes), before the network, Wi-Fi, the screen or Klipper. SEEN in the
  emulator: see docs/test-plan.md for the seconds; a real printer adds the SPL and the
  kernel's loading, which the emulator does not run.
- A chip without a note goes first, and a flash that broke off left no note.
- If a board does not answer the flasher, OCFS says so on the console and in the log and
  asks for the printer to be switched off and on; the boot goes on. Every power-on is a
  new try with the same early timing.
- What is KNOWN to bound N from below, for a board with a whole application: OpenCreator's
  wake step exists because the boards are still in their boot stage when Klipper has given
  up connecting, tens of seconds after power-on, and FlashForge's own program wakes them
  only after the main computer has booted. A stage that left before then would make both
  unnecessary. Whether it treats a broken application the same is NOT KNOWN.
- If a real stage turned out to leave sooner than OCFS can boot, no software on the main
  computer could reach a board with a broken application; the way back would be a hardware
  programmer (docs/plan.md Q40). Nothing seen so far points that way.

## Never

- **No byte outside a board's application area.** `mcu.sh` reads every Intel HEX file
  before it hands it to a flasher and refuses one with data below or above the area in the
  table (so nothing in the boot stage's pages, and nothing at a chip's option bytes), and
  one whose SHA-256 is not the one in the seed. KNOWN besides: `IAPCommand` cannot name an
  address at all (the boot stage decides where the upload goes), and Kalico's update maker
  refuses to produce such an image.
- **No option bytes, no read protection.** `ISPCommand` uses the ROM loader's Get, Erase
  or Extended Erase (the whole flash), Write Memory, Read Memory and Go, nothing else
  (`cleanroom/CR5-isp.md`); `IAPCommand` only uploads. OCFS calls nothing else. On a ROM
  loader of this kind, taking read protection off erases the chip.
- **No flash while Klipper runs a print:** OCFS flashes only at power-on, before Klipper.

## Recovery: a chip whose flash broke off

Neither flashing path writes over the code that does the flashing, so a broken upload
leaves a broken application and a whole loader. The main computer needs none of the chips
to boot: the tools stay reachable.

**The symptom.** Klipper does not become ready and names the chip ("mcu 'eboard': Unable
to connect"). The screen shows Klipper's error; the network, the web interface and the
login still work. `/usr/data/ocfs/mcu-flash.log` says which chip was being flashed.

**1. Switch the printer off at the switch, wait ten seconds, switch it on.** OCFS flashes
the chip again by itself: a flash that did not finish left no note, so the chip is still in
the folder. KNOWN for the Nations boards: after a power-on their boot stage stays, says
"Ready", and takes an upload or the byte that starts the application. A reset from the
main computer is not enough for the eBoard and the heaterBoard, whose boot stage starts
the application at once after a reset the application asked for; a power-on is the sure
way. KNOWN for the mainboard: BOOT0 high and a reset pulse reach the ROM loader whatever
the flash holds. SEEN in the emulator (docs/test-plan.md, "A flash that broke off"): an
eBoard upload killed after a quarter of the image, the printer switched off, and the next
power-on flashing it whole with nobody touching it; and a mainboard flash that failed three
times at one power-on and went through at the next; and a mainboard left with a third of
its image, dead at power-on, flashed whole at that same power-on.

**A board that was started on a broken program.** If a Nations board's broken application
gets started (the wake reaches it before a flash does), it hangs and stays so: nothing on
the main computer can reset it. Klipper then reports that it cannot connect to that board.
OCFS takes the board's note away when it sees that report, says so on the console, in
`/usr/data/ocfs/mcu-flash.log` and, where Klipper still takes a message, on the screen, and
flashes the board at the next power-on (at most twice for one image). So here too: switch
off, wait, switch on.

**2. By hand**, if step 1 did not do it: `sh /usr/share/ocfs/firstboot/steps/mcu.sh status`
shows the notes. To have a chip flashed again at the next power-on although its note says
"flashed", delete its line from `/usr/data/ocfs/mcu-flashed` and power-cycle. To flash on
the running printer, stop Klipper first (it holds the serial lines), then, for a Nations
board that is still in its boot stage (straight after a power-on, before it was woken):
`/usr/prog/PROGRAM/control/*/IAPCommand /usr/share/ocfs/seed/mcu/eBoard.hex /dev/ttyS5`;
for the mainboard at any time:
`/usr/prog/PROGRAM/control/*/ISPCommand /usr/share/ocfs/seed/mcu/mainBoardGD.hex /dev/ttyS2 115200`.
Flash OCFS's own images (their checksums are in `/usr/share/ocfs/seed/mcu/SHA256SUMS`).

**3. FlashForge's own chip firmware**, if OCFS's image flashes whole and the chip stays
silent: the same two flashers take FlashForge's `.hex` files, and FlashForge's own update
package puts the main computer back. Keep a copy of a stock update package off the printer
before flashing anything. OCFS carries none of FlashForge's files.

**4. If a loader does not answer.** Not what a broken upload does: look for a wiring or
power fault, and for a program holding the serial line. The flasher talks to the Nations
boards at 115200 baud, 8 data bits, no parity (KNOWN: `cleanroom/CR4-iap.md`, amendment A1;
OpenCreator's notes say even parity, and its wake script tries both on every board, even
first on the eBoard, so which parity each boot stage itself sends is NOT KNOWN). The mainboard's ROM loader cannot be
damaged by flashing. A Nations board whose boot stage is gone needs a hardware programmer
and a boot stage read from another board; whether the boards have reachable debug pads, and
whether they are read-protected, is NOT KNOWN.

A correction to OpenCreator's note on the mainboard: it says a failed `ISPCommand` leaves
BOOT0 high. The clean-room specification records that the flasher sets BOOT0 low and pulses
reset after a failure too, so the chip then starts whatever its flash holds.
