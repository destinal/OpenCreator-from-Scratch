# OpenCreator from Scratch (OCFS)

A firmware image for the FlashForge Creator 5 and Creator 5 Pro that reproduces a printer
running [OpenCreator](https://github.com/FlashForge-C5-Modding-Group) entirely from source
code. It has the same partitions, mounts, paths and services, and the same behaviour.

**Status: just started.** Nothing here is ready to flash yet.

## Goals

- **Everything built from source.** Every program, library, kernel and boot stage on the
  system is built from its primary source by one build script, with pinned versions and
  SHA-256 checksums. The one exception is Entware. OCFS uses it exactly as OpenCreator
  does: the same packages, fetched from Entware and set up the same way. Its packages are
  simply not rebuilt here.
- **Nothing of FlashForge's.** The image contains no FlashForge binaries, scripts or data.
  Where something exists only as a FlashForge binary and OpenCreator relies on it, it is
  reimplemented clean-room. One team writes a behavioural specification and test vectors;
  a separate implementer who never saw the original writes the replacement from that
  specification alone.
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

## Layout (planned)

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
built from other projects keep their own licenses. These are listed in `sources.lock` and
shipped with the image.
