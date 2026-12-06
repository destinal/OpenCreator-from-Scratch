# CR9: answers from the dirty room (amends cleanroom/CR9-spl.md)

Passed into the clean room by the coordinator on 2026-12-05, unchanged below. Facts and interfaces
in the dirty room's own words; no vendor code. Where an answer says "today", it describes the
behaviour of the files being replaced, as observed by the dirty room.

---

## FIRST: one reading MUST change before the SPL is built (CR9-0 d / CR9-4)

`DDR_CHIP_ID(vendor, type, capacity)` in the real tree is a macro that does NOT put its
arguments in parentheses (it combines them with shifts and ORs as they are written). The clean
`check_socid.c` passes three expressions into it (a mask, a conditional, a mask). Expanded by
the real macro, operator precedence takes them apart: compiled on the build machine with the
real macro's form, a DDR3 SoC value that should give id 0x89 gives 0x2, and a DDR2 one gives
0xe1 instead of 0xc9. (The host-test stub evidently parenthesises, so the host tests pass.)

Effect on the printer: today's SPL has four DDR parameter sets and chooses among them by
comparing this id (with the vendor bits masked out) against each set's id. With a wrong id
no set matches; the SPL then prints a "does not match" line and falls back to the id the
burning tool writes into the SPL's header, i.e. a different DDR path from today's, or no boot.

Fix (clean side, a code change): compute vendor, type and capacity into three plain
variables first and pass those, or put every argument in its own parentheses. The stub
`ddr/ddr_common.h` in host-tests should then define the macro without parentheses around
its arguments, as the real one, so that the test catches it.

## CR9-0: the headers

(a) `common/spl/spl_gpt_partition.h` declares exactly:
`int spl_get_built_in_gpt_partition(const char *name, unsigned int *offset, unsigned int *size);`
(nothing else besides its include guard; it includes nothing). The generated
`common/spl/spl_gpt_tab_data.h` defines a record type `struct mmc_partition_data` with three
members in this order: `const char *name`, `unsigned int offset_sector`,
`unsigned int size_sector`; four size macros (`SECTOR_SIZE` 512 and sectors per GB, MB, KB);
and `static struct mmc_partition_data partition_tab[]` (static, not const) with one record per
partition and NOTHING else: no count variable, no end record, no null name. Its length is the
array's own (sizeof). For OCFS's layout it has 8 records (xboot, kernel, rootfs, kernel2,
rootfs2, ota, usershare, userdata). The clean file's handling is right; its null-name
guards are harmless extras. Today's file includes `<common.h>`, then the table header, then
the prototype header; the clean order (prototype header first) is equally fine.

(b) `asm/arch/cpm.h` (arch-x2600) defines `cpm_inl(off)` and `cpm_outl(val, off)` itself, as
macros over `readl`/`writel` at the clock unit's base (the base comes from
`asm/arch/base.h`, which cpm.h includes itself). cpm.h does NOT include `asm/io.h`: a file
using the macros must include `<asm/io.h>` before or beside it (the clean file does).
`get_ddr_size` is declared in NO header: it is defined (non-static, `unsigned int
get_ddr_size(void)`, megabytes) in the DDR driver file of the tree; today's file declares
it itself with that prototype, as the clean file does. Nothing else to include.

(c) `generated/pll_reg_values.h` holds FIELD values, not positioned register values: small
numbers that the code shifts into place (today's: APLL M 0x30, N 1, OD0 1, OD1 1; MPLL M 0x4b,
N 1, OD0 1, OD1 1; EPLL M 0x19, N 1, OD0 1, OD1 2; dividers CDIV 0, L2DIV 1, H0DIV 4,
H2DIV 5, PDIV 0xb; sources SRC 2, CPLL 1, H0PLL 2, H2PLL 2). `<P>_EN_VALUE` is 0 or 1
(1 = that PLL is set up; it is 1 for all three in this build) and it is also the value that
goes into the enable bit. All written as 32-bit hexadecimal constants. No masking is done
today either. The clean reading is right.

(d) `DDR_CHIP_ID` takes the enum names `TYPE_DDR3` / `TYPE_DDR2` (on this SoC they are the
values 2 and 3 of an enumeration that also has LPDDR2 = 0 and LPDDR3 = 1), not the fuse bit.
The macro places type at bit 6, vendor at bit 3 and capacity at bit 0 (vendor is not masked
to 3 bits, so a vendor code of 8 or more spills into the type bits: today's behaviour, keep
it). The clean choice of names is right; the passing of arguments is not (above). The enum
and the macro come in through `ddr/ddr_common.h` (it includes the DDR chips header that
defines them), so including `<ddr/ddr_common.h>` is enough.

## CR9-1 (spl_gpt_partition.c)

Today: no null check of `name` (a null name would fault), length from the array, the first
record with that name wins, -1 when none. The clean file behaves the same for every real
call. No change needed.

## CR9-2 (spl_auto_args_mem.c)

- Placeholder missing or broken: today's code assumes it is there (it would write through a
  null pointer). The clean "return unchanged" is safer and never differs on our
  configuration (the board's command line always carries the placeholder: 78 characters,
  `[mem-start`, 60 dashes, `mem-end]`). Today it looks for the end marker from the start of
  the line, not after the start marker: no difference for this line.
- Regions larger than the low part: today the subtraction is unsigned and wraps (a
  meaningless huge `mem=`). Not reachable: the Creator 5's configuration reserves 16 MB
  (rmem) and 4 MB (rtos), 20 MB in all. Keep the clean choice; no need to refuse.
- Rounding to a multiple of 4 in kilobyte mode: confirmed, for the four region values only.
  (Kilobyte mode is not used on the Creator 5: all four `_KB` constants are 0.)
- High memory: confirmed, today it is always placed at 0x30000000 (the 768 MB mark) with size
  RAM minus 256 MB, for any RAM size above 256 MB. That is what today's SPL assumes of the
  memory map (the first 256 MB of DDR at physical 0, the rest in a second window from
  0x30000000, the peripherals sitting from 0x10000000); I have not checked it against an
  X2600 datasheet, and nothing needs it here. CORRECTED (later the same evening): whether it arises on
  the Creator 5 is NOT known. The RAM size comes from the DDR parameter set the SPL picks by
  the SoC id in the fuses (256 MiB for the X2600E set, 512 MiB for the X2600H set), and no
  real printer's RAM size has been seen. (An earlier version of this answer said 256 MB
  from `rmem=16M@0xec00000`; that low part is the same for 256 and 512 MB, so it says
  nothing.) Both cases are covered by the rule above.
- Separator: today a space precedes an argument whose START address is non-zero (so Linux's
  `mem=...@0x0` has none); the clean file puts one before every argument but the first
  written. Identical output for every reachable case (they differ only if Linux's part were 0).
- Longer replacement than the placeholder: today it would overwrite the rest of the line
  before moving it (corrupting it); the clean file moves it correctly. Not reachable here.
- DIFFERENTIAL CHECK DONE (build machine): today's file and the clean file, both compiled
  with the Creator 5's constants (RMEM 16 MB, RTOS 4 MB, the rest 0) and a stand-in RAM size,
  give byte-identical command lines for 64, 128, 256, 512 and 1024 MB; for 256 MB:
  `mem=236M@0x0 rmem=16M@0xec00000 rtos_size=4M@0xfc00000`, the rest of the line kept.

## CR9-3 (pllsetting.c)

- Waits: today only the PLL lock wait is bounded, by a counter of 65 536 decremented before
  each test (so at most 65 535 polls). The three CPCSR waits have no limit today either. The
  clean file's 65 000 is a few hundred polls shorter: matters only for a PLL that never locks
  (then both go on). Keep or make it 65 535; either is fine.
- Enable bit: confirmed, today reads the PLL's control register and writes it back with
  bit 0 cleared, then writes the full new value (enable from `_EN_VALUE`). Same sequence as
  the clean file; the register writes are identical in order and value (checked against
  today's generated values).
- The CPCCR values: confirmed (safe value: all four source fields 1 and the three change-enable
  bits, dividers 0; then the same with the dividers; then sources and dividers without the
  change-enable bits); the status masks and expected values are as the clean file has them.
- Not masked: confirmed, today does not mask either.
- DIFFERENCE (console only): with this SPL configuration (serial support on, no auto-detect
  boot) the tree's `serial_debug` PRINTS. Today's SPL prints four lines after the PLLs and
  dividers are set: the A, M and E PLL control register values and the final CPCCR value, in
  hexadecimal, each with a register label (and one more line on a lock time-out). The clean
  file prints none. The hardware is set the same way; only the serial console differs (4
  lines fewer). Not required for the boot. If the owner wants the console as today's, the clean
  side may add four lines of the form "<register name>:<value in hex>" after each step;
  otherwise leave it (it also saves bytes, which the jzsdhci replacement needs).
- Return type: the caller (`arch/mips/cpu/xburst2/x2600/soc.c`) declares `pll_init` itself as
  returning nothing and ignores any value; today's definition has no return statement. The
  clean `int pll_init(void)` returning 0 links and runs the same (o32: the value is just left
  in a register). No change needed.

## CR9-4 (check_socid.c)

- Bit order: CONFIRMED as the clean side read it. Today the 40 bits are compared bit by bit as
  one little-endian bit stream starting at bit 24 of word 0 (the SoC information starts at
  fuse byte 0x6B, which is byte 3 of the word at 0x68): copy 1 bit k is stream bit 24 + k,
  copy 2 bit k is stream bit 44 + k. So copy 1 = word0[31:24] as its bits 0-7 plus
  word1[11:0] as its bits 8-19; copy 2 = word1[31:12]. The value used is copy 2.
- Start bit: today the control register is READ and written back with bit 0 set (a
  read-modify-write), right after the address/length write. The clean file writes the
  known value plus bit 0 without the read. On an EFUSE block that reads back what was written
  the result is the same; the only difference is one bus read. To be exact, a read-modify-
  write is preferable (one line); not a behaviour change in the emulator.
- Done wait: unbounded today too. Confirmed.
- Order: today `ddr_id` is stored before the variant is looked at, exactly as the clean file;
  mismatch or zero: nothing stored, -1. Unknown variant: id stored, -1. Confirmed.
- Variant: today taken as 4 bits (16-19) of the 20-bit value: the same as the clean shift.
- Names: exactly as listed, upper case; the caller passes a 32-byte buffer. Confirmed.
- Today the config write, the clearing of control, the address/length write and the data
  reads (2 words) are as the clean file does them; the power-down write after the read is
  not done today (it is commented out). Confirmed.

## Which clean readings would make the SPL behave differently from today's, as built now

1. MUST CHANGE: `DDR_CHIP_ID` with expression arguments (above). Different DDR choice or no boot.
2. Console only, owner's choice: the four PLL register lines today's SPL prints are missing.
3. Bus detail, recommended: the EFUSE start bit by read-modify-write as today.
4. Negligible: lock poll limit 65 000 vs 65 535.
Everything else gives the same register writes and the same kernel command line.
