# CR9: four small files of the boot stage (SPL)

Passed into the clean room by the project owner's coordinator on 2026-12-05. The text below is the dirty room's
description, unchanged. The originals are files of Ingenic's U-Boot tree that carry no licence header;
the clean implementer must not open them. Implementations go in `CR9-spl/`, one file per amendment,
each GPL-2.0-or-later (they are compiled into U-Boot's SPL).

---

# The six unlabelled SPL files: what the clean room is asked to write (dirty-room description)

Written 2026-12-05 by a NON-clean agent that read Ingenic's files. For main to pass to the
clean room. It holds no code and no text of the originals: behaviour, interfaces and
hardware facts only. The clean implementer must not open the six originals.

Tree: Ingenic's U-Boot 2013.07 of the X2600 SDK v5.0 (sources.lock), SPL configuration
`x2600e_base_ota_xImage_msc0`. Paths below are in that tree.

## Finding first: two of the six need no replacement

The linked SPL (`spl/u-boot-spl`, symbols checked) keeps nothing of
`arch/mips/cpu/xburst2/traps.c` and nothing of `arch/mips/cpu/xburst2/usb_boot.c`: their
functions (`traps_init` and helpers; `enter_usb_boot_mode`) are dropped by the linker as
unused. Proposal: OCFS's SPL build leaves both files out of the SPL's object list (a build
change by the non-clean side, in build.sh's patching of the tree); if the link then
complains, the clean room is asked for two empty stand-ins of the same names (an
`int traps_init(void)` returning 0; a `void enter_usb_boot_mode(void)` doing nothing).
No clean-room work unless that happens.

So four files are to be written. Each replaces one file of the same name; each must carry
an SPDX line (GPL-2.0-or-later, as the tree) and OCFS's notice.

## CR-SPL-1: `common/spl/spl_gpt_partition.c` (1 function, tiny)

Interface (declared in the tree's `common/spl/spl_gpt_partition.h`, which is three lines
of prototype and may be read):
`int spl_get_built_in_gpt_partition(const char *name, unsigned int *offset, unsigned int *size)`.

Behaviour: the build generates `common/spl/spl_gpt_tab_data.h` (by a tool of the tree, from
the partition table text of the board; may be read, it is build output). It defines a
static array `partition_tab` of records with the members `name` (string),
`offset_sector`, `size_sector` (in 512-byte sectors). The function looks for the record
whose name equals `name` exactly. Found: stores its offset and size through the two
pointers (each only if the pointer is not null) and returns 0. Not found: returns -1.

Test without hardware: compile on the build machine against a sample generated header;
look up each name, a missing name, null pointers.

## CR-SPL-2: `common/spl/spl_auto_args_mem.c` (1 public function)

Interface: `char *spl_board_process_mem_bootargs(char *cmdargs)`. Available from the rest
of the SPL: `unsigned int get_ddr_size(void)` (the RAM size in megabytes), and the string
and memory functions of U-Boot's `common.h` (strstr, strlen, memcpy, memmove). No printf
family is to be used (size).

Purpose: the kernel command line built into the SPL holds a placeholder that begins with
the text `[mem-start` and ends with the text `mem-end]`. The function replaces the whole
placeholder (both markers and everything between) by memory arguments computed from the
RAM size, in place in the same buffer (the replacement is never longer than the
placeholder in the configurations used; the rest of the line is moved up behind it), and
returns `cmdargs`.

Configuration constants (all defined by the board's configuration header, 0 when unused):
`CONFIG_RMEM_MB`, `CONFIG_RMEM_KB`, `CONFIG_NMEM_MB`, `CONFIG_NMEM_KB`,
`CONFIG_RTOS_SIZE_MB`, `CONFIG_RTOS_SIZE_KB`, `CONFIG_LCD_MEM_MB`, `CONFIG_LCD_MEM_KB`:
four reserved regions (rmem, nmem, rtos, lcd), each given in megabytes or in kilobytes.

Rules:
- Unit: if any of the four `_KB` constants is non-zero, everything is written in
  kilobytes; otherwise in megabytes. In kilobyte mode a region's size is its `_MB` value
  times 1024 when that is non-zero, else its `_KB` value, rounded up to a multiple of 4.
- Low memory: only the first 256 MB of RAM are used for the first `mem=` argument (a
  larger RAM size is capped at 256 MB for this part). Linux gets what is left of that
  after the four regions: `mem=<size><unit>@0x0`.
- Then, in this order and each only when its size is not zero, the regions stacked
  directly above Linux's part: `rmem=`, `nmem=`, `rtos_size=`, `lcd_mem=`, each as
  `<tag><size><unit>@0x<start>`.
- High memory: when the RAM is larger than 256 MB, one more `mem=` argument for the part
  above 256 MB, placed at the 768 MB mark: `mem=<rest><unit>@0x<address of 768 MB>`.
- Format: `<unit>` is the letter `M` or `K`; sizes are decimal; the start is the address
  in BYTES in lower-case hexadecimal without leading zeros, after `@0x`; arguments are
  separated by one space; the first one has no leading space; an argument of size 0 is
  left out entirely.
- Example: 256 MB RAM, all constants 0: the placeholder becomes `mem=256M@0x0`.
  Example: 512 MB RAM, `CONFIG_RMEM_MB` 16: `mem=240M@0x0 rmem=16M@0xf000000 mem=256M@0x30000000`.

Test without hardware: build machine, with a stand-in `get_ddr_size` and several constant
sets; compare with the examples; check the text after the placeholder is kept.

## CR-SPL-3: `arch/mips/cpu/xburst2/x2600/pllsetting.c` (1 public function)

Interface: `int pll_init(void)` (returns 0). Available: the clock unit's register access
`cpm_inl(offset)` / `cpm_outl(value, offset)` and the register names of
`asm/arch/cpm.h` (may be read: register offsets only): `CPM_CPCCR` (clock control),
`CPM_CPCSR` (clock status), `CPM_CPAPCR`, `CPM_CPMPCR`, `CPM_CPEPCR` (the control
registers of the three PLLs A, M, E). The build generates `generated/pll_reg_values.h`
(may be read; build output) with, for each of APLL, MPLL, EPLL: `<P>_M_VALUE`,
`<P>_N_VALUE`, `<P>_OD0_VALUE`, `<P>_OD1_VALUE`, `<P>_EN_VALUE`; and `CDIV_REG_VALUE`,
`L2DIV_REG_VALUE`, `H0DIV_REG_VALUE`, `H2DIV_REG_VALUE`, `PDIV_REG_VALUE`,
`SEL_SRC_REG_VALUE`, `SEL_CPLL_REG_VALUE`, `SEL_H0PLL_REG_VALUE`, `SEL_H2PLL_REG_VALUE`.

Hardware facts (X2600 clock unit):
- A PLL control register: bit 0 enable; bits 8-10 OD0; bits 11-13 OD1; bits 14-19 N;
  bits 20 and up M; bit 3 reads 1 when the PLL is locked (stable).
- CPCCR: bits 0-3 CPU divider (CDIV); 4-7 L2 cache divider; 8-11 AHB0 divider (H0DIV);
  12-15 AHB2 divider (H2DIV); 16-19 peripheral divider (PDIV); bits 20, 21, 22 are the
  "change enable" bits for the CPU, AHB0 and AHB2/peripheral divider groups; bits 24-25
  AHB2 source select; 26-27 AHB0 source select; 28-29 CPU source select; 30-31 the
  source of the main clock mux.
- CPCSR: bits 0-2 are "divider change busy" flags of the three groups (0 when the change
  is done); bits 28-31 read 1 when the corresponding clock mux has switched and is
  stable.

Sequence:
1. Put the clocks on the safe default: write CPCCR with every source select at value 1
   (the external oscillator path), all three change-enable bits set, all dividers 0;
   wait until CPCSR shows all four mux-stable bits set and the three busy flags clear.
2. For each of APLL, MPLL, EPLL whose `_EN_VALUE` is non-zero, in that order: clear the
   PLL's enable bit (keeping the rest), then write the register anew from its five
   values (enable, M, N, OD1, OD0 in the fields above), then wait for the lock bit, giving
   up after a bounded number of polls (about 65 000) so a PLL that never locks cannot hang
   the boot for ever; a debug line on time-out is optional (the tree's `serial_debug`).
3. Dividers first, sources second: write CPCCR with the safe sources and enable bits as
   in step 1 but with the five divider values; wait until the three busy flags are
   clear. Then write CPCCR with the four source-select values and the same five dividers
   (change-enable bits clear); wait until the four mux-stable bits are set.

Test: in the emulator the SPL must reach the kernel and the kernel's clock tree must show
the rates of today's build (compare `/sys/kernel/debug/clk/clk_summary` or the boot log's
clock lines between the two SPLs); the registers written can be compared in the
emulator's trace. Only a real Creator 5 shows real lock and real frequencies.

## CR-SPL-4: `arch/mips/cpu/xburst2/x2600/check_socid.c` (2 public functions)

Interfaces: `void read_socid(unsigned int *data)` and
`int check_socid(unsigned int *ddr_id, char *chip_name)`. From `ddr/ddr_common.h` (may be
read for these three names only): `DDR_CHIP_ID(vendor, type, capacity)`, `TYPE_DDR2`,
`TYPE_DDR3`.

Hardware facts (X2600 EFUSE block, base 0xB3480000): control register at +0x0, config at
+0x4, status at +0x8, read-data words at +0xC, +0x10, ... . Control: bit 0 starts a read;
bits 16-20 hold (number of words to read minus 1); bits 21 and up hold the word address.
Config: read-adjust field at bits 24 and up, read-strobe field at bits 16 and up. Status:
bit 0 is 1 when the read is done.

`read_socid`: reads the 2 words that hold the SoC information: writes config with
read-adjust 4 and read-strobe 0; clears control; writes control with word address 0x1A
and length code 1; sets the start bit; waits for the done bit; copies data word 0 and
data word 1 to `data[0]`, `data[1]`.

The SoC information is 40 bits starting at byte 3 of the first word (bit 24 of
`data[0]`): a 20-bit value stored twice, the second copy directly after the first (so the
first copy is bits 24-31 of word 0 plus bits 0-11 of word 1, the second copy bits 12-31
of word 1).

`check_socid`: reads the two words; if the two 20-bit copies differ bit for bit, or the
value (taken from the second copy) is 0, returns -1. Otherwise decodes the 20-bit value:
bits 16-19 the chip variant; bits 11-14 the DDR vendor; bit 15 the DDR type (1 = DDR3,
0 = DDR2); bits 7-10 the DDR capacity code. If `ddr_id` is not null it receives
`DDR_CHIP_ID(vendor, type, capacity)`. Variant codes: 0 X2600, 1 X2600E, 2 X2600M,
3 X2600H, 4 X2660, 5 X2670, 6 X2670M. Known variant: the name is copied to `chip_name`
(if not null) and 0 is returned; unknown: -1.

Test: the emulator's EFUSE model must return the same words as today (the SPL's DDR
choice depends on the id): the SPL built with the new file must take the same DDR path
and boot. Only a real Creator 5 shows the real fuse contents.

## What none of this can show without a real Creator 5

PLL lock and true clock rates; the fuse words of FlashForge's chips (and so which DDR
parameters the SPL picks there); eMMC behaviour at speed. The DDR set-up itself is not
among these files (its files carry GPL notices) and stays Ingenic's base-board values.
