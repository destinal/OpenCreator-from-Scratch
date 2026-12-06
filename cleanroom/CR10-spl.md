# CR10: the boot stage's slot choice on U-Boot's GPL MMC path (glue)

Passed into the clean room by the project owner's coordinator on 2026-12-05. The text below is the dirty room's
description, unchanged. The original is a file of Ingenic's U-Boot tree that carries no licence header
(`common/spl/spl_jzsdhci.c`); the clean implementer must not open it, nor `spl_jzmmc.c`.
The implementation goes in `CR10-spl/`, GPL-2.0-or-later (it is compiled into U-Boot's SPL).

---

# CR10 (dirty room): the SPL's slot choice on top of U-Boot's GPL MMC path

Written 2026-12-05 by a non-clean agent who has read Ingenic's `spl_jzsdhci.c`. Behaviour
in my own words, no code or text of it. For main to pass to the clean room. The owner chose
option (1): U-Boot's GPL MMC files, trimmed by OCFS patches (`boot/spl/patches/`, GPL), and
this glue. Deliverable: `cleanroom/CR10-spl/spl_ota_slot.c` (build.sh switches to the GPL
path when that file exists) with a PROVENANCE note.

**Size budget.** The SPL's whole image (text, rodata, data, bss) must fit 22528 bytes. With the
trims and a stand-in for this function (308 bytes of code, about 330 in all), 22248 are used
(280 free). This file: at most **450 bytes** of code, strings and data together, so that at least
150 bytes stay free; smaller is better (state its size).
printf is not needed (`puts()` and `hang()` are there): plain texts keep it small.

## What it replaces, and what it does not

Today the SPL reaches the eMMC through Ingenic's `common/spl/spl_jzsdhci.c` (no licence text):
a complete small MSC driver plus the boot-slot logic. U-Boot's GPL files already in the tree
do everything except the slot logic:

| Job | Covered by (all GPL-2.0-or-later, licence text in the file) |
|---|---|
| MSC controller set-up, reset, commands, block reads (SDMA or PIO) | `drivers/mmc/sdhci.c` |
| The X2600's MSC as an SDHCI host: base address, quirks, voltages, its clock call | `drivers/mmc/jz_sdhci.c` |
| MSC clock rates (400 kHz identification, then the working rate) | `jz_sdhci.c` calls `clk_set_rate()` in `arch/mips/cpu/xburst2/x2600/clk.c` |
| Card identification (SD or eMMC), bus width, block length, block reads by sector | `drivers/mmc/mmc_spl.c` |
| Device registry, `find_mmc_device(0)`, `mmc_init()` | `drivers/mmc/mmc_spl.c` |
| MSC pins | not in the MMC code on either path: `arch/mips/cpu/xburst2/x2600/soc.c` (`gpio_init`, drive strength) with `drivers/gpio/jz_gpio_common.c`, and the boot ROM, which has already read the SPL over MSC0 |
| Kernel header (uImage) parsing; what happens when there is none | `common/spl/spl.c`, `spl_parse_image_header()` and the global `spl_image` |
| Jump to Linux with a command line; the memory words in it | `common/spl/spl.c`, and CR9's `spl_auto_args_mem.c` |
| Partition lookup by name | CR9's `spl_gpt_partition.c` (`spl_get_built_in_gpt_partition`) |
| MMC entry point `spl_mmc_load_image()`: initialises device 0 and hangs if it fails | `common/spl/spl_mmc.c` (generic). Its own OS-boot branch does NOT fit: it has no slot choice, and it falls back to reading U-Boot from sector 82 if the kernel load fails. CR10 replaces that branch for the OTA configuration |

So CR10 is the slot choice and the load call only: a few dozen lines.

## Interface

One function, called by `spl_mmc_load_image()` after `mmc_init()` succeeded (OCFS's patch
0001 adds that call and the prototype to `common/spl/spl_mmc.c`, and builds
`common/spl/spl_ota_slot.c` when `CONFIG_SPL_MMC_SUPPORT` and `CONFIG_SPL_OS_OTA_BOOT` are set):

    char *spl_ota_load_kernel(struct mmc *mmc);

It returns the address of the command line to boot with (`spl.c` takes it from there).
Reads go through `mmc->block_dev.block_read(0, start_sector, sector_count, buffer)`, which
returns the number of sectors read (GPL `mmc_spl.c`).

## Behaviour (all of it is today's)

1. **The flag.** Look up `CONFIG_SPL_OTA_NAME` ("ota") in the built-in table. If it is there,
   read its first sector (512 bytes) into scratch memory in DDR (today: at
   `CONFIG_SYS_TEXT_BASE`). If the sector begins with the characters `ota:` followed by
   `CONFIG_SPL_OS_NAME2` ("kernel2"), i.e. the 11 bytes `ota:kernel2`, the second slot is
   chosen. Anything else (any other text, zeros, erased bytes, and also no `ota` partition)
   chooses the first slot. Only the prefix is compared; what follows it does not matter.
   (Today a failed read of that sector is not checked: whatever the buffer held decides. Treat
   a failed read as "first slot"; say so in the PROVENANCE note.)
2. **The slot.** First slot: partition `CONFIG_SPL_OS_NAME` ("kernel"), command line
   `CONFIG_SYS_SPL_ARGS_ADDR`. Second slot: `CONFIG_SPL_OS_NAME2` ("kernel2"),
   `CONFIG_SYS_SPL_ARGS_ADDR2`. (The two command lines differ only in the root partition.)
3. **The partition missing** from the table: print one line naming it and stop (`hang()`).
   (Today the line always names "kernel", even when "kernel2" is missing: not required.)
4. **The load.** Read the partition's first sector to (`CONFIG_SYS_TEXT_BASE` - 64) and pass it
   to `spl_parse_image_header()`. Then read `ceil(spl_image.size / 512)` sectors from the
   partition's start to `spl_image.load_addr`. Flush the caches (`flush_cache_all()`). Read
   errors are not acted on today (the boot goes on); a clean version may stop on them instead
   (only a broken eMMC would notice).
   Note what `spl_parse_image_header()` does when the sector has no uImage magic: it takes the
   data for U-Boot (`CONFIG_SYS_MONITOR_LEN` bytes to `CONFIG_SYS_TEXT_BASE`), so a broken
   kernel slot loads 512 KiB of that slot and jumps into it. That is today's behaviour too; keep
   it (or, only if the owner asks, stop with a message instead: a behaviour change).
5. **Return** the chosen command-line address.
6. **Not done, on purpose:** no fall-back to the other slot, no watchdog, no boot counter, no
   retry, no read of U-Boot proper (sector 82) on any path. (Ingenic's file has a slot fall-back
   only under `CONFIG_JZ_WATCHDOG`, which this configuration does not set.)

## To compare in the emulator after the swap (dirty side, x2600spl)

The MSC clock register writes and the final clock rate, the bus width the card is put in, the
sectors read (ota: 1; kernel: 1 + the image), and the console text up to "Starting kernel".
The GPL path identifies the card with more commands than Ingenic's (it follows the standard
sequence), so the command trace differs; the data read must not.
