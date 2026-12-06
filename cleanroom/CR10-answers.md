# CR10: the dirty room's answers to CR10-1 to CR10-4

Passed into the clean room by the project owner's coordinator on 2026-12-05. The text below is the dirty room's, unchanged.

---

# CR10: the dirty room's answers to cleanroom/QUESTIONS.md CR10-1 to CR10-4

Written 2026-12-05 by a non-clean agent. Facts about the tree and the real build, in my own
words; no code or text of Ingenic's files. For main to pass to the clean room.

## CR10-1: CONFIG_SYS_SPL_ARGS_ADDR and ..._ADDR2

In this configuration both are **string literals**: each is defined as the board's command
line text (the common part, then the root partition: `mmcblk0p2` for the first slot,
`mmcblk0p4` for the second). The address meaning (0) only applies to boards that boot from
NOR, which this one does not. So `char *` is right, and the clean file's cast is harmless.

Both texts were already in the SPL before this file (today's eMMC code names both), and both
were in the stand-in the 22 248 bytes were measured with; the linker keeps one copy of each
identical text. They do not count against the 450 bytes. In the real build (below) the whole
SPL is 8 bytes smaller with the clean file than with the stand-in.

## CR10-2: the compiler and flags; the real build

The SPL is compiled with Ingenic's GCC 12.1 (toolchain r6.0.0), `-Os`, `-G 0`, `-fno-pic
-mno-abicalls`, `-ffunction-sections -fdata-sections`, linked with `--gc-sections`; o32,
MIPS32r2, 2008 NaN. Non-PIC is the figure that counts; PIC is not used for the SPL.

Built in the real tree with `cleanroom/CR10-spl/spl_ota_slot.c` as it is now (build.sh's GPL
path, OCFS's patches 0001-0004):

- `spl_ota_load_kernel`: 364 bytes of code; the flag text 12 bytes; its own texts beyond the
  two command lines (shared, see CR10-1) a few dozen bytes.
- **The whole SPL: 22 240 of 22 528 bytes used (text, data and bss); 288 bytes free.** The
  150-byte margin holds; the optional read-error stops (CR10-3) can stay.
- The image: 21 756 bytes, padded to 24 576. Both command lines, `ota:kernel2` and the
  `: cannot load` text are in it.

## CR10-3: stopping on a read error of the kernel's header or image

Confirmed: nothing on the boot path relies on going on after such an error. After this
function returns, the SPL only rewrites the memory words in the chosen command line and jumps
to the loaded image; there is no later step that retries, falls back, or needs the function to
return. No RTOS, second core or RISC-V loading is configured. Stopping with
`<name>: cannot load` and `hang()` is a stop where today's would jump into a partly loaded
image. The changed missing-partition line (naming the slot actually chosen) is fine.

## CR10-4: hang() and flush_cache_all()

- `hang()`: declared in `<common.h>` as returning nothing and **not returning** (the noreturn
  attribute). Confirmed.
- `flush_cache_all()`: **not declared in `<common.h>`**, nor in any general header. It is
  defined (GPL, `arch/mips/cpu/xburst2/cpu.c`) as `void flush_cache_all(void)`, taking no
  arguments and writing back and invalidating both caches. The only declaration in the tree is
  in an Ingenic header the SPL's RTOS code uses (no licence text): **don't include it**.
  Declare the prototype in the clean file itself: `void flush_cache_all(void);`. The real
  build above compiled only with an implicit declaration: GCC 12 warned
  "implicit declaration of function 'flush_cache_all'" at the file's line 73. That is an
  error with GCC 14 and later, so a prototype is needed (no change in size).
