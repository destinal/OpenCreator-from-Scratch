# Proposals for OpenCreator (phase 8): drafts, nothing sent

These are changes to OpenCreator's public files that would let OCFS drop a wrapper or a
workaround, or that looked like plain faults while OCFS was tested in the scribbler
emulator. **None has been sent to anyone.** Whether and how to propose them is the owner's
decision (docs/plan.md Q8). Each entry says what was seen, where, and what OCFS does until
then. "Seen" means in the emulator (docs/test-plan.md); nothing here comes from a real
printer.

## For OCFS's kernel

1. **`devmem` writes at a stock-kernel address** (the installer's `kernel_supported`,
   `install-entware.sh`). On any other kernel that is a write into unknown memory.
   Proposed: skip when `/proc/config.gz` exists, as `01-fixnan.sh` already does. Until
   then: OCFS's first boot runs the steps with a `busybox` wrapper that answers "done" for
   `devmem` and writes nothing.
2. **`/usr/prog/Python-3.8.2`** is used by `09-emmc-clock.sh`, `oc-plugin` and the
   tunneled mode. Proposed: fall back to the hard-float Python. OCFS has no FlashForge
   Python.
3. **The camera-firmware step** uses FlashForge's updater. Proposed: skip when it is absent.
4. **`30-camera.sh`**: accept a ustreamer that is already installed.

## The updater and the chips

5. **The updater flashes chips that already run its version.** Seen: on a fresh install
   whose four chips reported the `VERSION` of `mcu-firmware/`, the updater's first pass
   logged "mainBoardGD.hex already on ..." and then flashed the three Nations boards. It
   asks Moonraker for the chips' versions once, soon after start-up, when Klipper has
   connected to the mainboard but not yet to the other three; a chip with no answer and no
   record is flashed. Proposed: treat "no version yet" as "ask again at the next pass"
   while Klipper is still starting, and flash only a chip that reports another version or
   that Klipper cannot reach. Until then: OCFS writes the updater's record for the chips it
   flashed itself (docs/plan.md Q35).
6. **"printer.cfg: CONFLICT -- no safe historical baseline" on a new install.** Seen: the
   installer copies the template, the plugin manager adds its include line, and the
   updater's first pass has no baseline to merge from. Proposed: the installer writes the
   baseline when it copies a template. Until then: OCFS's first boot writes it.
7. **A note says a failed `ISPCommand` leaves BOOT0 high.** The clean-room description of
   the flasher's behaviour records BOOT0 set low and a reset pulse after a failure too.
   Worth a check on a printer and a correction of the note (docs/chips.md).

## The installer's network steps

8. **Order.** Entware is installed first, although Moonraker and the web interface need
   nothing of it; on a slow line the screen waits for Moonraker for many minutes more than
   it must. Proposed: Moonraker and the web interface first (docs/plan.md Q48).
9. **Without Moonraker, Klipper stops in its start-up** (the filament changer's `PREP`
   needs Moonraker's database), and nothing starts it again when Moonraker arrives.
   Proposed: restart Klipper at the end of the Moonraker step. OCFS's network steps do.
10. **BusyBox `wget` and Entware's server.** In December 2026 the server left the last
    kilobyte of larger files unsent to clients that ask it to close the connection, as
    BusyBox's wget does; the download then hangs until it times out. curl gets the whole
    file. Proposed: use curl where the installer has one (docs/plan.md Q43).
11. **Entware's install during a print.** Seen once: a print started while the compiler
    was being unpacked stopped with "Stepper too far in past" (an emulator under load; a
    real printer may keep up). Proposed: run the long steps at low priority and not while
    printing (docs/plan.md Q47).

12. **The touch panel's look-up in `40-grumpyscreen.sh` never matches.** Its awk tests the
    fields of the `H: Handlers=event1` line against `^event[0-9]+$`, but the device name is
    part of the field `Handlers=event1`, so `TOUCH` is always empty and the fallback
    `/dev/input/event2` is used. That is right only under FlashForge's kernel (two key
    devices before the panel). Under a kernel with one (OCFS's, seen; probably the custom
    kernels of c5-kernel-test too) GrumpyScreen takes no touches. Proposal: take the name
    with `match($0, /event[0-9]+/)`. OCFS works around it with a link (plan Q49).

13. **Prebuilt files in the `opencreator-fs` tree.** The tree carries twelve compiled kernel
    modules (`startup/usb-modules/*.ko`), the four chip firmware builds
    (`mcu-firmware/*.hex`) and some test byte code (`tests/__pycache__`). Anyone who
    redistributes the tree (an image with OpenCreator installed, as OCFS) redistributes
    GPL binaries with it and has to carry or offer their sources; and a build that makes
    its own modules and chip firmware has no use for them. Proposal: publish them as
    release assets (the updater fetches the ones a printer needs, checked against the
    `SHA256SUMS` that stay in the tree) and drop `__pycache__` from the repository. OCFS
    does not carry the tree (plan Q55).

15. **Wi-Fi on a printer with no saved network.** The launcher (`firmware/firmwareExe`)
    starts `wpa_supplicant` only when `/usr/prog/wifi/wpa_supplicant.conf` already holds a
    network. Every printer that ran FlashForge's firmware has one; an erased printer, or one
    whose usershare was replaced, has none, and the screen's Wi-Fi page then has no service
    to talk to (read from the script; not yet tried). Proposal: start it whenever `wlan0`
    exists, creating a configuration with only the control-interface lines when there is
    none.
16. **The welcome prompt on a printer with no FlashForge calibration.** The first-setup
    prompt says that input shaper, PID, tool offsets, Z offsets and dock positions were
    imported from FlashForge's calibration. On an erased printer nothing was imported and
    the defaults are in force (seen in the emulator). Proposal: say what was really found,
    and lead such a printer to the calibrations before its first print.
17. **Ready is announced before the docks and filament sensors have reported.** Seen in
    the emulator, on OpenCreator installed by its own installer and by OCFS alike: a `G28`
    sent in the second Klipper says it is ready is refused with `Missing dock confirmation
    for T0..T3; motion blocked`, and a print started then, or just after a
    `FIRMWARE_RESTART`, is cancelled with `no filament detected in selected T0`; some
    seconds later, nothing else changed, both work. The buttons read "not pressed" until
    their first report arrives. Proposal: hold motion and the print start until every
    dock and filament input has reported once (or say "still reading the docks" instead of
    an error).

## For scribbler and nocry (plan Q15, Q16)

Not OpenCreator's: scribbler taking an OCFS `.ingenic` directly, and nocry reading X2600
packages, are the owner's own tools and his decision. OCFS's side is ready for both:
`ingenic/pack.py` reads and writes the format (docs/ingenic-format.md).
