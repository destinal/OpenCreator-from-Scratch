# Release readiness

What a public release of the package on GitHub needs, and where each point stands
(2026-12-06). Publishing is the owner's decision; the first release, 0.1.0, is being prepared.

## The notice every release carries

The release notes begin with this, word for word, and so does any text file beside the
package:

> **Not yet tested on a physical printer.** Everything described as seen was seen in the
> [scribbler](https://github.com/destinal/scribbler) emulator. The package's SPL has run there
> on models of the SoC's memory controller, fuses and clocks, not on the silicon; the boot ROM
> has not run, and the package has never been written by Ingenic's USB cloner. Do not flash
> this onto a printer you cannot recover.

It goes when a release has run on a printer, and then says on which model and what was seen.
The package itself has no information file: it is a zip of the cloner's own tree, and a file
the cloner does not expect is not added to it until the cloner has been seen to ignore one.

## Checklist

| Point | State |
|---|---|
| **Name** | One package per model, the same system in each: `OCFS-creator5-<version>.ingenic` for the Creator 5 and `OCFS-creator5pro-<version>.ingenic` for the Creator 5 Pro (full: MBR, GPT, OCFS's SPL), and `OCFS-creator5-<version>-keep-spl.ingenic` and `OCFS-creator5pro-<version>-keep-spl.ingenic` (the boot area untouched). The package names its model (in the `ota` partition) and first boot sets the printer up as that model; nothing is asked (from 2026-12-12; 0.1.0 was one package with a question on the touchscreen). For an emulator-only release the full packages are the ones scribbler uses; for hardware see plan Q27 before choosing which to offer |
| **Version** | `build.sh` takes `OCFS_VERSION` (default `0.0.0-dev`); it is in the file name, in `/etc/ocfs-version` and in first boot's console line. The first release is `0.1.0` (the owner's go, 2026-12-06): the first emulator-proven release, pre-release flag set on GitHub, tag `v0.1.0` on the commit it was built from |
| **SHA-256** | a `SHA256SUMS` file beside the packages, and the sums in the release notes. scribbler should check the sum of what it downloads against a value it carries or fetches from the same release |
| **Reproducible bytes** | **Partly.** `pack.py` is deterministic: the same inputs give the same package byte for byte. The inputs are not all reproducible yet: the kernel is (fixed build user, host and date); the SPL carries its build date; Buildroot's reproducible mode is not switched on; the Python package and the seed's git repositories carry dates. So two builds of the same commit give different packages. To do before claiming it: `SOURCE_DATE_EPOCH` from the tagged commit through every stage, `BR2_REPRODUCIBLE=y`, a fixed date for the SPL, fixed dates in the seed archives; then two builds on two machines compared |
| **What the release was built from** | the tag, `sources.lock` at that tag, and `out/sources.seen` (the checksums the build saw) attached to the release |
| **Sources for the GPL parts** | a written offer, three years (below); the source copies kept for each release |
| **Licence texts** | collected by `build.sh` (Buildroot's legal-info and the other parts' texts) into the image's `/usr/share/licenses`, with the written offer |
| **Open provenance points** | ten, listed in docs/provenance-audit.md section 8; (a), (b), (g) and (j) should be settled or stated in the notes before a release; none is a FlashForge file in the package |
| **Known faults stated** | whatever is open on the day, in the notes |
| **Size** | full package 58.2 MB (root file system 52.7 MB zstd squashfs, kernel 5.6 MB, boot image 41 KiB: partition table and the SPL); sizes of b14 (2026-12-05), to be measured again for the release; it unpacks to an image scribbler makes sparse. GitHub's limit for a release file is 2 GB |
| **Tested before tagging** | the emulator run from an empty eMMC to a finished print with exactly the package to be released (not an earlier build), on both models, and the line "seen with package sha256 ..." in the notes |

## What the release notes must tell the user

- The notice above.
- **What the full package erases.** It erases the whole boot area (the first MiB: partition
  table, the printer's SPL and FlashForge's U-Boot), both system slots and `ota`, and writes
  OCFS's partition table, SPL and system. Nothing of FlashForge's boot code is left on the
  printer. The `-keep-spl` package leaves the boot area exactly as it was and writes the slots
  only. `usershare` and `userdata` are kept by both (first boot checks them).
- **There is no automatic fall-back.** The SPL starts the slot the `ota` partition names, and
  only that one: no watchdog, no second try. If the kernel in that slot does not start, the
  printer does not boot until the slot is written again or `ota` names the other slot, and on a
  printer that does not start both need the boot ROM's USB mode and the cloner. The printer's
  own SPL appears to behave the same (inferred from its contents, not seen on a printer).
  Keep the means to put the printer into USB boot mode at hand before flashing.
- **The printer needs the internet once**, before OpenCreator is installed, and how
  (docs/first-network.md): a USB Ethernet adapter, or `ocfs-wifi.txt` on a USB stick; wipe
  the stick afterwards.
- **The installed system has OpenCreator's login**, as every OpenCreator printer has: the
  user `opencreator`, with root's rights, added by OpenCreator's own installer step
  (`enable-root.sh`, run unchanged at the end of OCFS's first boot; the console says
  `Root login added: user opencreator`). Its password is the one OpenCreator's own
  documentation gives; OCFS neither chooses nor stores one, and writes no password or key
  into the image. **Change it**: log in (SSH, or the serial console) and run `passwd`. The
  change is kept across restarts and across OCFS updates (the account files in
  `/usr/prog/etc` are never replaced once they exist).
- **An erased printer has no calibration.** OpenCreator's welcome prompt says the settings
  were imported from FlashForge's calibration; on an erased printer there was nothing to
  import and defaults are in force. Calibrate (tool offsets, Z offsets, dock positions,
  input shaper, PID) before printing.
- **How it was built**: the root file system, its C library and compiler run-time with
  OCFS's own toolchain built from source (`OCFS_TC=own`), the chips' firmware with an Arm
  compiler built from Arm's source; the SPL and the kernel with Ingenic's prebuilt GCC 12.1
  (nothing of its libraries linked in). The SPL sets the eMMC's pads to 1.8 V as the
  printer's own does; development packages before 2026-12-05 set 3.3 V there (none was
  published or used on a printer).
- **Wi-Fi after the install**: OpenCreator starts its Wi-Fi service only when a network is
  already saved; a printer that got its first network over a cable may show no networks on
  the screen's Wi-Fi page (upstream proposal 15). The stick file saves one.

## The written offer of source

Decided (2026-12-05): a release carries a written offer, valid three years, made in the
project's name with the repository's issue tracker as the contact (no person's name or
address), beside
`sources.lock` and `build.sh` (which say exactly what was built and how). The text, which goes
into the release notes and into the image at `/usr/share/licenses/SOURCE-OFFER.txt`:

> This package contains software under the GNU General Public License versions 2 and 3, the
> GNU Lesser General Public License and other free software licences; the licence texts are
> in /usr/share/licenses of the image and in the legal-info archive of this release.
>
> For three years from the date of this release, the OpenCreator from Scratch project will
> give anyone who asks the complete corresponding source code of every program in this
> package that is under the GNU General Public License or the GNU Lesser General Public
> License, as used to build it: the source archives and repositories named in sources.lock
> at this release's tag (with their checksums), the patches and configuration in the
> project's repository at that tag, and the build script build.sh, on a common medium or by
> download, for no more than the cost of making the copy. Ask by opening an issue at
> https://github.com/destinal/OpenCreator-from-Scratch/issues
>
> The same sources can be fetched by anyone with `./build.sh fetch`, which checks each
> against sources.lock.

To be able to honour it, the project keeps, for every release, a copy of every source the
release was built from (the files `build.sh fetch` downloaded, Buildroot's download folder,
and bundles of the pinned git commits), with a list of them and their checksums. The copies
are kept privately by the maintainer, not in this repository; `out/sources.seen` of the
release build is the list's public half.

## Who builds it: CI or here

- **What a build needs:** Linux x86-64; about 1.3 GB of downloads (Ingenic's SDK and toolchain
  from Ingenic's FTP server with the login Ingenic publishes, given to `build.sh` in two
  environment variables; Buildroot and its packages; the pinned git repositories; PyPI files);
  about 10 GB of disk; the usual build tools. A from-scratch build has not been timed end to
  end; it is hours rather than minutes on a few cores (the kernel, Buildroot, Python 3.13 with
  numpy for MIPS, GrumpyScreen, the four chip builds). A rebuild after a change to first boot
  (first boot, root file system, package) takes about ten minutes.
- **GitHub Actions can in principle do it** (disk and the six-hour job limit are enough if the
  downloads and the toolchain are cached), but three things are untested: whether Ingenic's
  FTP server answers GitHub's runners, how long the uncached build takes there, and the
  bit-for-bit question above (without it a CI build is *a* package, not *the* tested package).
- **Recommended for the first release:** build here from the tag, test exactly that file in the
  emulator, upload it with its SHA-256. Add a CI workflow afterwards as a check that the tag
  builds from a clean checkout (and, once builds are reproducible, that it gives the same
  bytes). A workflow that publishes by itself is not proposed.

## What scribbler needs from a release

A stable download address (`.../releases/download/v<version>/OCFS-creator5-<version>.ingenic`),
the SHA-256, and the console lines of docs/console-lines.md, which do not change within a
major version. The chips: a printer made from the package starts with erased chips or with
whatever firmware the user supplies; nothing in the release is FlashForge's.
