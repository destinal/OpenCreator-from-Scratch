# The SPL

The Creator 5 has no U-Boot at boot: the boot ROM loads an SPL from 0x4400 of the eMMC, and
the SPL reads the `ota` partition, loads `kernel` or `kernel2` and starts Linux with a
command line built into it (docs/ingenic-format.md, section 3).

`./build.sh boot` builds OCFS's from Ingenic's U-Boot 2013.07 in the X2600 SDK v5.0
(GPL-2.0, `sources.lock`), configuration `x2600e_base_ota_xImage_msc0`, with Ingenic's
r6.0.0 toolchain. It changes two files of that tree, both in `build.sh`:

| File | Change | Why |
|---|---|---|
| `board/ingenic/x2600_base/partitions.tab` | written by `partitions-tab.py` from `ingenic/creator5-layout.json` | the SPL finds `ota`, `kernel` and `kernel2` in the table built into it; Ingenic's has `userdata` where the Creator 5 has `usershare` |
| `include/configs/x2600_base.h` | console UART0 at 115200 (Ingenic's board: UART2 at 3 Mbaud); `loglevel=8` in place of `quiet`; `rmem` 16 MiB and `rtos_size` 4 MiB | the Creator 5's console and the command line a Creator 5 runs with |

Two more changes only let the 2013 host tools compile on a current Linux (their own libfdt
and SHA headers before the host's; GCC 14's new errors back to warnings).

Output: `out/u-boot-with-spl.bin` (about 200 KiB: a 512-byte header that starts `LPSM`, then
the SPL), which `ingenic/pack.py --spl` puts at 0x4400 behind its own MBR and GPT, and
`out/u-boot-with-spl-mbr-gpt.ingenic.bin`, the same with the MBR and GPT Ingenic's Makefile
wrote (kept for comparison; not used).

## What has been checked, and what has not

**No emulator runs this SPL** (scribbler's X2600 starts the kernel itself), and it has not
run on a printer. Checked on the build host only:

- its two command lines are `console=ttyS0,115200n8 [memory] loglevel=8 init=/linuxrc
  root=/dev/mmcblk0p2 rootwait rootfstype=squashfs ro` and the same with `mmcblk0p4`; it
  holds the names `ota`, `ota:kernel2`, `kernel`, `kernel2`;
- the partition table Ingenic's tool wrote from the same `partitions.tab` has the seven
  partitions at the layout file's places, and pack.py's boot image carries the SPL
  byte for byte at 0x4400;
- against the SPL a Creator 5 came with (compared privately, never in this repository): the
  same size within 400 bytes, the same header but for two length fields, the same command
  line but for the order of its words and the differences below.

Known differences from the printer's own SPL:

- **Compiler.** The printer's was built with Ingenic's GCC 7.2.0 toolchain (release 5.1.8);
  OCFS's with GCC 12.1 (r6.0.0), the one toolchain OCFS uses. A 2013 U-Boot built with a
  2022 compiler is untested ground.
- **`lpj=`.** The printer's command line ends with a fixed `lpj=` value; OCFS's has none, so
  the kernel measures its delay loop itself (right at any CPU clock).
- **Source.** The printer's SPL says it was built 437 commits after the 2013.07 tag from a
  changed tree, and holds a few messages (about a serial pin, and a test) that the SDK v5.0
  source does not have. What that code does is not known (docs/plan.md Q25).
- Clocks, DDR settings and pin groups are Ingenic's defaults for this board; whether
  FlashForge changed any is not known.
- The build date is in the binary, so two builds differ in those bytes.

Until a printer has run it, a flash that leaves the printer's own SPL in place is the safe
one: the layout is the same, so OCFS's kernel and root file system boot from it (plan Q2).
