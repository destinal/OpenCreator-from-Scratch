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
| `include/configs/x2600_base.h` | console UART0 at 115200 (Ingenic's board: UART2 at 3 Mbaud); `loglevel=8` in place of `quiet`; `rmem` 16 MiB and `rtos_size` 4 MiB; the eMMC pads (MSC0) at 1.8 V | the Creator 5's console, the command line a Creator 5 runs with, and its eMMC pad voltage (the printer's own SPL and kernel set 1.8 V; Ingenic's board header says 3.3 V, and **every OCFS package before 2026-12-05 evening set 3.3 V** in the SPL, until the kernel set 1.8 V; none of them was used on a real printer) |
| `common/spl/spl_gpt_partition.c`, `common/spl/spl_auto_args_mem.c`, `arch/mips/cpu/xburst2/x2600/pllsetting.c`, `arch/mips/cpu/xburst2/x2600/check_socid.c` | replaced by the clean room's files (`cleanroom/CR9-spl`) | Ingenic's carry no licence text (docs/provenance-audit.md, section 3) |
| `arch/mips/cpu/xburst2/Makefile` | `traps.o` and `usb_boot.o` only outside the SPL | the same; nothing of them was linked into the SPL, and now they are not compiled for it |
| `boards.cfg`, `common/spl/Makefile`, `common/spl/spl_mmc.c`, `drivers/mmc/sdhci.c`, `drivers/mmc/mmc_spl.c`, `drivers/mmc/jz_sdhci.c` | `patches/0001`-`0007`, **only once the clean room's `cleanroom/CR10-spl/spl_ota_slot.c` exists**: the eMMC is read with U-Boot's own GPL MMC code instead of Ingenic's `spl_jzsdhci.c`, and that code is trimmed to fit the SPL's 22 KiB (no `sprintf`, a count of tries instead of a timer, no error texts in `sdhci.c`); and it talks to the eMMC as the printer's own SPL does where U-Boot 2013 did otherwise: the card's address 1 instead of the reserved 0, the working clock 25 MHz, the whole 2.7-3.6 V window in CMD1; CR10 chooses the slot | `spl_jzsdhci.c` carries no licence text. Until CR10 is there, it stays |

Two more changes only let the 2013 host tools compile on a current Linux (their own libfdt
and SHA headers before the host's; GCC 14's new errors back to warnings).

Output: `out/u-boot-with-spl.bin`, 24576 bytes (`CONFIG_SPL_PAD_TO`): a 512-byte header that
starts `LPSM`, the SPL (about 19.7 KiB), and padding. `ingenic/pack.py --spl` puts it at
0x4400 behind its own MBR and GPT.

**U-Boot proper is not shipped.** Ingenic's make builds it and its image continues with it
after the SPL, but this configuration never starts it: the SPL boots Linux from `kernel` or
`kernel2` itself (`CONFIG_SPL_OS_OTA_BOOT`), and the code that would read U-Boot proper
(`CONFIG_SPL_AUTO_DETECT_BOOT`) is not compiled in. `build.sh` checks both options, the
size, that the bytes are `spl/u-boot-spl.bin`, and that nothing of `traps.c` or
`usb_boot.c` is in the SPL; it stops otherwise. (The development packages up to b13 carried
U-Boot proper behind the SPL, about 172 KiB that nothing started; none of them was
published.)

## The boot area after a flash, and what happens when a kernel is broken

- **The full package** erases everything before `usershare`: the whole first MiB (MBR, GPT,
  the printer's SPL and FlashForge's U-Boot behind it), both kernels, both root file systems
  and `ota`. It then writes its MBR, GPT and this SPL (up to byte 0xA400) and the slots. The
  rest of the first MiB stays erased. **Nothing of FlashForge's boot code is left.**
- **The `-keep-spl` package** neither erases nor writes the first MiB: the printer's own
  MBR, GPT, SPL and U-Boot stay as they were.
- **There is no automatic fall-back.** The SPL takes the slot the `ota` partition names
  (`ota:kernel2`: the second, anything else: the first) and nothing else: no watchdog, no
  boot counter, no second try. A kernel in the chosen slot that does not start means a
  printer that does not boot until that slot is written again or `ota` is changed to name
  the other one; with the printer not starting, both need the boot ROM's USB mode and the
  cloner. If the chosen slot holds no valid kernel
  header, the SPL loads the start of that same slot as if it were U-Boot and jumps to it; it
  never reads U-Boot proper from the boot area. The printer's own SPL holds the same slot
  names and no sign of a watchdog or a fall-back either, so as far as its contents show it
  behaves the same (inferred from the binary's strings, not seen on a printer).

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
  OCFS's with Ingenic's GCC 12.1 (r6.0.0; the root file system and the programs are built
  with OCFS's own toolchain, the SPL and the kernel are not yet). A 2013 U-Boot built with a
  2022 compiler is untested ground. Nothing of that toolchain's prebuilt libraries is linked
  in: the two 64-bit shifts the SPL needs come from U-Boot's own `arch/mips/lib`
  (`USE_PRIVATE_LIBGCC`), not from its `libgcc.a`, and the build checks it.
- **Four files written anew.** The clean room's four files (above) set the same registers in
  the same order and give the same command line as Ingenic's, checked on the build host;
  the console shows four lines fewer (the PLL and clock register values Ingenic's prints).
- **`lpj=`.** The printer's command line ends with a fixed `lpj=` value; OCFS's has none, so
  the kernel measures its delay loop itself (right at any CPU clock).
- **Source.** The printer's SPL says it was built 437 commits after the 2013.07 tag from a
  changed tree, and holds a few messages (about a serial pin, and a test) that the SDK v5.0
  source does not have. What that code does is not known (docs/plan.md Q25).
- Clocks, DDR settings and pin groups are Ingenic's defaults for this board; whether
  FlashForge changed any is not known.
- **RAM.** The Creator 5 has 512 MiB (a real Creator 5's `/proc/meminfo`, 2026-12-05: 256 MiB
  low memory, 256 MiB high memory). Of the four DDR parameter sets in Ingenic's tree (and in
  the printer's own SPL), that is the one named X2600H-DDR3L; the SPL picks the set by the
  SoC id in the chip's fuses, the printer's own SPL and OCFS's alike, so OCFS's picks the
  same one. Its command line then gives Linux `mem=236M@0x0` and `mem=256M@0x30000000` beside
  `rmem` and `rtos_size`.
- **The eMMC conversation** (compared in scribbler's x2600spl, which runs both SPLs): the
  identification clock is 300 kHz (the printer's: 800 kHz, above the 400 kHz the MMC
  standard allows there); the card's relative address is 1 (the printer's: 0x10); the
  bus-width switch (CMD6) leaves the command-set field 0 (the printer's: 1; the card ignores
  it for this kind of access); the printer's SPL also sends a stop command (CMD12) before the
  first reset and after each read, U-Boot's code only after multi-block reads. Clock while
  reading (25 MHz), bus width (4 bits), slot choice and the memory and clock set-up are the
  same.
- The build date is in the binary, so two builds differ in those bytes.

Until a printer has run it, a flash that leaves the printer's own SPL in place is the safe
one: the layout is the same, so OCFS's kernel and root file system boot from it (plan Q2).
