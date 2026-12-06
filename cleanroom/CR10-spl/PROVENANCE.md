# Provenance: CR10 the boot stage's slot choice on U-Boot's GPL MMC path (`spl_ota_slot.c`)

Implementer: an OCFS clean-room agent (an AI model working for the project), 2026-12-05. It
wrote `spl_ota_slot.c`, the stand-in headers, the host tests and this record.

It did not see the original. That means none of Ingenic's `common/spl/spl_jzsdhci.c` or
`common/spl/spl_jzmmc.c`, no other file of Ingenic's U-Boot tree beyond the six GPL files listed
below, no SPL or firmware binary, and none of the dirty room's notes. No file without licence
text was opened (none had to be closed unread).

## Specification

- `cleanroom/CR10-spl.md`, as passed into the clean room on 2026-12-05.

## Other material read

Inside `cleanroom/` (clean work):

- `README.md`, `CR9-spl.md`, `CR9-answers.md`, `.gitignore`; `QUESTIONS.md` (its list of
  headings, the CR9 section and the end, to add the CR10 section in the same style).
- `CR9-spl/`, for the house style: `Makefile`, `PROVENANCE.md`, `spl_gpt_partition.c`,
  `host-tests/.gitignore`, `host-tests/check.h` (copied here, guard renamed),
  `host-tests/test_cr9.py`, `host-tests/test_gpt.c`, `host-tests/stubs/common.h`,
  `host-tests/stubs/spl_gpt_tab_data.h`, `host-tests/stubs/spl_gpt_partition.h`; the file lists
  of `cleanroom/`, `CR9-spl/` and `CR9-spl/host-tests/`.

OCFS's GPL patch:

- `boot/spl/patches/0001-spl-mmc-ota-hook.patch` (the call to `spl_ota_load_kernel` and its
  prototype in `spl_mmc.c`; the build of `spl_ota_slot.c`).

U-Boot's GPL files, under `work/uboot/ingenic-linux-kernel5.10-x2600-v5.0-20251115/u-boot/`
(each opened at its exact path; the first 25 lines of each were read first, and each carries
the GPL-2.0-or-later notice; no search was run across the tree, only within these files):

- `include/spl.h` (whole): `struct spl_image_info`, `spl_image`, `spl_parse_image_header()`.
- `common/spl/spl.c` (whole): what `spl_parse_image_header()` sets, and how `board_init_r()`
  uses the returned command line (`cmdargs ? cmdargs : CONFIG_SYS_SPL_ARGS_ADDR`).
- `common/spl/spl_mmc.c` (whole): the caller, `mmc->block_dev.block_read(0, ...)`, and its own
  OS-boot branch (which CR10 replaces).
- `include/part.h` (lines 24-63, and a search for the block device's names in this file):
  `block_dev_desc_t` and the `block_read` prototype.
- `include/mmc.h` (lines 300-369, and a search for `struct mmc`, `block_dev`, `read_bl_len` in
  this file): `struct mmc` and its `block_dev` member.
- `drivers/mmc/mmc_spl.c` (lines 160-189, and a search for its read function in this file):
  `block_read` returns the block count, or 0 on any failure.

General knowledge, no document opened: U-Boot's `<common.h>` declares `hang()` as not
returning and `puts()`; SPL builds use `-fno-stack-protector`. (The first draft also assumed
`<common.h>` declares `flush_cache_all()`; the dirty room's answers corrected that, below.) No
web page was fetched.

Nothing else was read: nothing else in the OCFS repository outside `cleanroom/` and the patch,
no Ingenic or FlashForge material, and no web search for Ingenic's versions of this code.

## The dirty room's answers (2026-12-05)

- `cleanroom/CR10-answers.md`, passed into the clean room by main on 2026-12-05, and main's
  covering message (the same facts: the file fits in the real build; non-PIC counts; string
  literals; the stop confirmed; `flush_cache_all()` undeclared). I read nothing else for it.
  Applied:
  - CR10-4: `flush_cache_all()` is declared in no header the file may include, so the file now
    declares `void flush_cache_all(void);` itself (GCC 12 had warned of an implicit
    declaration in the real build; GCC 14 makes it an error). The stand-in `common.h` no longer
    declares it, so the host build fails if the prototype is removed (checked). `hang()` is
    declared not returning in the real `<common.h>`: confirmed, no change.
  - CR10-1: both command lines are string literals on this board; the `char *` cast stays. The
    texts were already in the SPL and do not count against the budget. The test build with
    texts now uses this board's root partitions (mmcblk0p2, mmcblk0p4).
  - CR10-2: the SPL is built non-PIC with Ingenic's GCC 12.1 (`-Os -G 0 -fno-pic
    -mno-abicalls`), so the non-PIC figure counts; the PIC figure is for information only.
  - CR10-3: the read-error stop and the line naming the chosen slot are confirmed; kept.
  - Comments in the code and the Makefile cite the answers; QUESTIONS.md CR10-1 to CR10-4 are
    marked answered.

## Readings and choices (see also QUESTIONS.md, CR10)

- **The flag.** The first sector of `ota` is read (1 sector) to `CONFIG_SYS_TEXT_BASE`, as today.
  The second slot is chosen only when the partition exists, the read returned 1 (one sector),
  and the sector begins with the 11 bytes `ota:` + `CONFIG_SPL_OS_NAME2`. Only those bytes are
  compared ("only the prefix"): `ota:kernel20` and `ota:kernel2` followed by anything choose
  the second slot; `ota:kernel` alone (the 11th byte is not `2`), `ota:kernel3`, other case, a
  leading space, zeros and erased bytes choose the first. The comparison is a loop of its own,
  so that the file needs no `memcmp`/`strncmp` from the SPL.
- **A failed read of the ota sector chooses the first slot.** Today's code does not look at
  the result (whatever the memory held decided); the specification asks for this reading. A
  host test leaves a stale `ota:kernel2` in that memory and fails the read: first slot.
- **The second slot's name** is the tail of the flag string (`ota_flag + 4`), so "kernel2" is
  stored once.
- **The partition missing:** one line, `<name>: cannot load`, naming the partition actually
  chosen (today's line names "kernel" for both slots; not required), then `hang()`. No
  fall-back to the other slot.
- **The load:** 1 sector from the partition's start to `CONFIG_SYS_TEXT_BASE - 64`,
  `spl_parse_image_header()` on it, then `ceil(spl_image.size / 512)` sectors from the
  partition's start to `spl_image.load_addr`, then `flush_cache_all()`, then the chosen command
  line is returned. A sector without uImage magic is loaded as `spl_parse_image_header()` says
  (as U-Boot, `CONFIG_SYS_MONITOR_LEN` bytes to the text base), as today.
- **Read errors of the kernel stop the boot** (allowed by the specification; today it goes on):
  the same one line as for a missing partition, then `hang()`; no flush. Behaviour differs from
  today only on a failing eMMC. Two separate texts did not fit the budget (457 bytes);
  dropping both stops would save 24 bytes. Confirmed by the dirty room (CR10-answers.md,
  CR10-3) and kept, since the real build fits (CR10-2).
- **The command lines** `CONFIG_SYS_SPL_ARGS_ADDR`/`..._ADDR2` are cast to `char *`, right
  whether they are addresses or the texts; on this board they are the texts (CR10-answers.md,
  CR10-1). The tests run both ways.
- **`flush_cache_all()` is declared in the file itself** (CR10-answers.md, CR10-4).
- Not done, on purpose: no fall-back, watchdog, boot counter or retry; no read of U-Boot proper
  (sector 82) on any path; no printf.

## Values invented for the stand-ins

The specification names the constants but gives no addresses. In `host-tests/stubs/common.h`:
`CONFIG_SYS_TEXT_BASE` 0x80100000, `CONFIG_SYS_SPL_ARGS_ADDR` 0x80004000,
`CONFIG_SYS_SPL_ARGS_ADDR2` 0x80004400, `lbaint_t` as `unsigned long`; the names `ota`,
`kernel`, `kernel2` are the specification's. `struct mmc` and `block_dev_desc_t` are cut down
to the members used (plus a few before them). In the tests: the text base inside a host array,
CR9's sample partition offsets (kernel 2048, kernel2 428032, ota 854016), a load address of
0x80f00000, and two sample command lines that differ only in the root partition (mmcblk0p2
and mmcblk0p4, as the answers give; the rest of each text is made up).

## Size

Measured on the build host (`make size`) with the stand-in headers, `-Os -G0
-fno-stack-protector`, no unwind tables, MIPS32r2 little-endian:

| Compiler | non-PIC (`-fno-pic -mno-abicalls`) | PIC (`-fpic -mabicalls`) |
|---|---|---|
| clang 23.1.5, `--target=mipsel-linux-gnu` | **426 bytes**: 388 code, 26 strings, 12 the flag | 474 bytes |
| zig cc 0.17.1, `mipsel-freestanding-none` | 426 bytes (the same) | 474 bytes |

No data or bss. The budget is 450; the non-PIC figure counts (`make size` fails above 450).
The prototype added for CR10-4 changes nothing in the size (426 bytes, re-measured).

**In the real tree** (CR10-answers.md, CR10-2; measured by the dirty room, not by the clean
room): built with Ingenic's GCC 12.1, `-Os -G 0 -fno-pic -mno-abicalls`, sections
garbage-collected, `spl_ota_load_kernel` is 364 bytes of code plus the 12-byte flag and its own
short texts; the whole SPL uses **22 240 of 22 528 bytes, 288 free** (8 bytes fewer than with
the stand-in), so the 150-byte margin holds. The two command-line texts were already in the SPL
and are not counted against this file.

## Tests

- `host-tests/`: `make test` runs `test_cr10.py`, which builds and runs `test_ota.c` twice (the
  command lines as addresses and as texts), compiles the file alone with `-Wall -Wextra -Werror
  -Os`, and checks the MIPS size against the budget when a cross compiler is on PATH. Result on
  2026-12-05, re-run after the answers were applied: 4 tests OK; 1020 checks, 0 failed, in
  each build (also with clang as the host compiler); `make size` 426 bytes non-PIC.
- `test_ota.c` uses a recording fake block device (every read: start, count, buffer; a chosen
  read can fail and return 0 as `mmc_spl.c` does), a settable partition table in place of CR9's
  lookup, a fake `spl_parse_image_header()` (records the header address and its contents, sets
  size and load address) and fakes of `puts`, `hang` (leaves by `longjmp`) and
  `flush_cache_all`. Each run is checked against the exact event sequence: 21 ota sector
  contents (5 second-slot, 16 first-slot); no ota partition; a failed ota read with a stale
  flag in memory; each kernel partition missing, and the other slot's missing; eight image
  sizes per slot (64 to 0x400040 bytes, the sector count rounded up); a sector without uImage
  magic (1024 sectors); a failed header read and a failed image read; and on every path no
  read other than of the ota sector and the two kernel slots, always device 0.
- Mutations tried by hand (each made the tests fail): a 10-byte comparison, ignoring the ota
  read's result, rounding the count down, leaving out the flush, ignoring the image read's
  result.
- The specification's own comparison (the SPL in the emulator: the MSC clock writes, bus width,
  sectors read, the console up to "Starting kernel") is main's to run; the clean room has no
  emulator.
