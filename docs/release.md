# Release readiness

What a public release of the package on GitHub needs, and where each point stands
(2026-12-05). Nothing has been published; publishing is the owner's decision.

## The notice every release carries

The release notes begin with this, word for word, and so does any text file beside the
package:

> **Not yet tested on a physical printer.** Everything described as seen was seen in the
> [scribbler](https://github.com/destinal/scribbler) emulator. The emulator does not run the
> boot ROM, the SPL or U-Boot, and the package has never been written by Ingenic's USB cloner.
> Do not flash this onto a printer you cannot recover.

It goes when a release has run on a printer, and then says on which model and what was seen.
The package itself has no information file: it is a zip of the cloner's own tree, and a file
the cloner does not expect is not added to it until the cloner has been seen to ignore one.

## Checklist

| Point | State |
|---|---|
| **Name** | `OCFS-creator5-<version>.ingenic` (full: MBR, GPT, OCFS's SPL) and `OCFS-creator5-<version>-keep-spl.ingenic` (the boot area untouched). One package for the Creator 5 and the Creator 5 Pro. For an emulator-only release the full package is the one scribbler uses; for hardware see plan Q27 before choosing which to offer |
| **Version** | `build.sh` takes `OCFS_VERSION` (default `0.0.0-dev`); it is in the file name, in `/etc/ocfs-release` and in first boot's console line. Proposed: `0.1.0` for the first emulator-proven release, pre-release flag set on GitHub, tag `v0.1.0` on the commit it was built from. No version has been assigned yet |
| **SHA-256** | a `SHA256SUMS` file beside the packages, and the sums in the release notes. scribbler should check the sum of what it downloads against a value it carries or fetches from the same release |
| **Reproducible bytes** | **Partly.** `pack.py` is deterministic: the same inputs give the same package byte for byte. The inputs are not all reproducible yet: the kernel is (fixed build user, host and date); the SPL carries its build date; Buildroot's reproducible mode is not switched on; the Python package and the seed's git repositories carry dates. So two builds of the same commit give different packages. To do before claiming it: `SOURCE_DATE_EPOCH` from the tagged commit through every stage, `BR2_REPRODUCIBLE=y`, a fixed date for the SPL, fixed dates in the seed archives; then two builds on two machines compared |
| **What the release was built from** | the tag, `sources.lock` at that tag, and `out/sources.seen` (the checksums the build saw) attached to the release |
| **Sources for the GPL parts** | see docs/provenance-audit.md, section 7: recommended is a source archive beside the release; the owner decides (OPEN j there) |
| **Licence texts** | not collected yet (`make legal-info`; OPEN a there). Needed before a release |
| **Open provenance points** | ten, listed in docs/provenance-audit.md section 8; (a), (b), (g) and (j) should be settled or stated in the notes before a release; none is a FlashForge file in the package |
| **Known faults stated** | the model question (plan Q52) and whatever else is open on the day, in the notes |
| **Size** | full package 84.6 MB (root file system 79.0 MB zstd squashfs, kernel 5.6 MB, boot image 0.2 MB); it unpacks to an image scribbler makes sparse. GitHub's limit for a release file is 2 GB |
| **Tested before tagging** | the emulator run from an empty eMMC to a finished print with exactly the package to be released (not an earlier build), on both models, and the line "seen with package sha256 ..." in the notes |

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
