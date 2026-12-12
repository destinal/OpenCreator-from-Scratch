# OpenCreator from Scratch (OCFS)

A firmware image for the FlashForge Creator 5 and Creator 5 Pro that reproduces a printer
running [OpenCreator](https://github.com/FlashForge-C5-Modding-Group) entirely from source
code. It has the same partitions, mounts, paths and services, and the same behaviour.

> **Not yet tested on a physical printer.** Everything described as seen was seen in the
> [scribbler](https://github.com/destinal/scribbler) emulator. The package's SPL has run there
> on models of the SoC's memory controller, fuses and clocks, not on the silicon; the boot ROM
> has not run, and the package has never been written by Ingenic's USB cloner.
> Do not flash this onto a printer you cannot recover.

**Status: it builds, and it runs in an emulator.** The goal is a package that works on a
physical Creator 5 too; what stands between the emulator and that is listed in
[docs/test-plan.md](docs/test-plan.md), "What the emulator does not prove".

What has been seen working, and where (details and the checks' own words in
[docs/test-plan.md](docs/test-plan.md), "Results"):

| | Where |
|---|---|
| `./build.sh` builds the whole package from pinned sources: boot stage (SPL), kernel and modules, root file system, the Klipper stack's seed, Kalico for the four controller chips | a Linux build machine |
| The package written onto an empty (all-zero) eMMC image (by this repository's `pack.py apply`, not by the cloner): first boot formats and fills the two data partitions, flashes the four chips from FlashForge's firmware to the Kalico built here, sets the printer up as the model its package is for (nothing is asked), installs OpenCreator with no network | the scribbler emulator's Creator 5, the four chips emulated |
| Klipper ready with all four chips, homing, a small test print; Moonraker, the web interface and Entware fetched once the printer has a network | the same emulator (the print on the Pro, on an image whose data partition was empty) |
| An update onto a printer that keeps its user data; a chip whose flash broke off flashed again at the next power-on | the same emulator |
| The SPL's code: the memory layout (512 MiB), clocks, the eMMC read, the slot the `ota` partition names, no fall-back | the scribbler emulator running the SPL on models of the SoC's memory controller, fuses and clocks (its "x2600spl" mode), compared with the printer's own SPL there |
| The SPL on the silicon (DDR training, real clocks and eMMC timing), the panel, real touch, real Wi-Fi, the real chips' boot stages | **nowhere yet**: an emulator models these. These wait for a real printer ([docs/test-plan.md](docs/test-plan.md), "The real-hardware last mile"; open questions in [docs/plan.md](docs/plan.md)) |

## Which file for which printer

There is one package for each model. Write the one for your printer:

| Printer | Package |
|---|---|
| Creator 5 | `OCFS-creator5-<version>.ingenic` |
| Creator 5 Pro | `OCFS-creator5pro-<version>.ingenic` |

The two hold the same system; each names its model, and the first boot sets the printer up
as that model without asking. If the printer still has FlashForge's firmware and that
firmware says it is the other model, the first boot sets nothing up: the screen names the
package to write instead. Writing the other model's package later changes the model; the
user data is kept.

Each package also comes as `-keep-spl` (for example `OCFS-creator5pro-<version>-keep-spl.ingenic`),
which leaves the printer's boot area (its partition table and boot stage) as it is and writes
only the system ([docs/release.md](docs/release.md)).

## Goals

- **Everything built from source,** by one build script, with pinned versions and SHA-256
  checksums: every program, the kernel, the boot stage, the controller chips' firmware.
  The exceptions, stated plainly (details in
  [docs/provenance-audit.md](docs/provenance-audit.md)):
  - **Entware.** OCFS uses it exactly as OpenCreator does: the same packages, fetched from
    Entware by the printer and set up the same way. It is not in the package and not
    rebuilt here. Moonraker, Fluidd and Mainsail are likewise fetched by the printer.
  - **The compilers that build the SPL and the kernel** are Ingenic's prebuilt GCC 12.1:
    a tool, not shipped, and none of its libraries is linked in. Everything in the root file
    system, its C library and the compiler's run-time libraries included, is built with
    OCFS's own GCC 14.3.0 and glibc 2.42, built from source (`OCFS_TC=own`; `toolchain/`),
    and the chips' firmware with an Arm compiler and newlib built from Arm's published
    source (`toolchain/arm/`). With `OCFS_TC=ingenic` (no longer the build script's default) the
    root file system takes glibc and the run-time libraries from Ingenic's prebuilt
    toolchain instead, and the chips Arm's prebuilt one.
  - **The Wi-Fi chip's firmware** is part of the driver's source as a table of bytes, as in
    every distribution of Realtek's driver; the driver is built here, the firmware inside
    it has no source.
- **A login, as on every OpenCreator printer.** The installed system has the user
  `opencreator` with root's rights. It is added by OpenCreator's own installer step, which
  OCFS runs unchanged; the password is the one OpenCreator's documentation gives. OCFS
  writes no password or key into the image. Change the password after the first boot:
  log in and run `passwd` (it is kept across restarts and updates).
- **Nothing of FlashForge's in the image.** The goal: the eMMC image (the `.ingenic` package
  and everything first boot makes from it) contains no FlashForge binaries, scripts or data.
  An audit on 2026-12-05 compared the installed third-party stack, which the package had
  carried as its seed, with the original firmware
  ([docs/provenance-audit.md](docs/provenance-audit.md), section 5; the result is withheld
  until upstream has been told). Since then the package does not carry that stack: a
  printer without OpenCreator fetches OpenCreator's files and Kalico from their own
  repositories at first boot, as it fetches Entware, and needs the internet once for it
  ([docs/first-network.md](docs/first-network.md)). No FlashForge binary is in the package.
  Still open before a release: the audit's other points (docs/provenance-audit.md,
  section 8).

  What this does **not** cover is inside the printer's four controller chips, not on the
  eMMC. Three of them (the tool head's, the heater's and the probe's boards) start through
  a small FlashForge boot stage that lives in the chip itself; it is in no firmware
  package, OCFS does not replace it, never writes to it, and relies on it to flash those
  boards. And until OCFS's first boot has flashed its own Kalico builds, the chips run
  whatever they ran before, on a stock printer FlashForge's firmware.
  [docs/chips.md](docs/chips.md) has the details and the recovery steps.
- **The same system as OpenCreator.** It uses the same eMMC layout and mount points
  (`/usr/prog`, `/usr/data`, `/usr/data/opencreator`, ...), the same start-up order, and the
  same Klipper (Kalico), Moonraker, Fluidd, screen and camera stack. OpenCreator's own
  updater keeps working.
- **A small download.** The image is not an eMMC dump. What can be created on the printer
  is created by first-boot scripts: partitions formatted and populated, archives unpacked.
- **A standard Ingenic image.** The output is a `.ingenic` package for the Creator 5's
  Ingenic X2600, in the same form as the X2000E packages Creality ships. It can be written
  with Ingenic's USB cloner (the reference tool), with nocry, or installed into the
  [scribbler](https://github.com/destinal/scribbler) emulator for testing.

## Layout

| Path | Contents |
|---|---|
| `build.sh` | builds everything from pinned sources into `out/` |
| `sources.lock` | every source: URL, version, SHA-256 |
| `boot/` | SPL / U-Boot and the kernel, from source |
| `rootfs/` | the root filesystem (Buildroot) to OpenCreator's layout |
| `cleanroom/` | specifications and test vectors for reimplemented parts, and the reimplementations |
| `firstboot/` | first-boot scripts |
| `ingenic/` | the `.ingenic` package format, the X2600 SoC definition, the packer |
| `docs/` | how the system is laid out and why |

## Not affiliated

This is an independent project. It is not made or endorsed by FlashForge or by the
OpenCreator authors. It builds on OpenCreator's published (MIT-licensed) sources and on
other open-source projects, each under its own license.

## License

The code written for this project is under the MIT License (see `LICENSE`). Components
built from other projects keep their own licenses. These are listed in `sources.lock`;
where each file of the package comes from, and what is still open before a public binary
release, is in [docs/provenance-audit.md](docs/provenance-audit.md).

**Source code of the GPL and LGPL parts.** Every release carries a written offer, valid
three years from the release, made by the OpenCreator from Scratch project: the complete
corresponding source of every GPL or LGPL program in the package, on request through this
repository's [issue tracker](https://github.com/destinal/OpenCreator-from-Scratch/issues).
The offer's text is in the image (`/usr/share/licenses/SOURCE-OFFER.txt`) and in
[docs/release.md](docs/release.md); the same sources are pinned in `sources.lock` and
fetched by `./build.sh fetch`.
