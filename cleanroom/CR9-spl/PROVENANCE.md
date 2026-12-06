# Provenance: CR9 four small files of the boot stage (SPL)

Implementers: the OCFS clean-room agents (AI models working for the project), 2026-12-05. A
first clean implementer wrote the drafts of the four files, the stand-in headers and the C test
programs and stopped (an API limit) before testing them to the end or recording what it read.
A second clean implementer reviewed the drafts against the specification, finished them,
tested them and wrote this record.

Neither saw the originals. That means no Ingenic U-Boot tree or SDK, none of Ingenic's
`spl_gpt_partition.c`, `spl_auto_args_mem.c`, `pllsetting.c`, `check_socid.c`, `traps.c` or
`usb_boot.c`, none of the tree's headers (not even the ones the specification says may be
read: `common/spl/spl_gpt_partition.h`, the generated `common/spl/spl_gpt_tab_data.h` and
`generated/pll_reg_values.h`, `asm/arch/cpm.h`, `ddr/ddr_common.h`), no SPL binary and none of
the dirty room's notes. The stand-ins in `host-tests/stubs/` were written from the
specification's words; where it gives no value (register offsets, `DDR_CHIP_ID`'s encoding,
`TYPE_DDR2`/`TYPE_DDR3`, the generated table's record type) the stand-in's value is invented
and says so.

## Specification

- `cleanroom/CR9-spl.md`, as passed into the clean room on 2026-12-05 (untracked until it was
  committed together with this implementation).
- `cleanroom/README.md` and `cleanroom/QUESTIONS.md` at OCFS commit 4d97e77 (the rules, the
  status table, the questions so far).

## Other material read

- The house style of the clean room's other parts, inside `cleanroom/` only:
  `CR8-cmd-tools/Makefile`, the beginning of `CR8-cmd-tools/PROVENANCE.md`, the beginning of
  `CR8-cmd-tools/host-tests/test_cr8.py` and its list of test names, `CR4-iap/Makefile`,
  `cleanroom/.gitignore`.
- General knowledge of U-Boot's SPL conventions (`common.h`, `readl`/`writel`, `CONFIG_`
  constants) and of the C standard; no document was opened for them. No public U-Boot source
  or documentation was fetched.
- File names and git status lines of `cleanroom/`, and the subject lines of the latest
  commits (from `git log --oneline`), seen while preparing the commit.

As far as the drafts show, the first implementer worked from `cleanroom/CR9-spl.md` alone:
the drafts cite nothing else, and their stand-ins are built from the specification's words
with invented values marked as such.

Nothing else was read: nothing outside `cleanroom/` in the OCFS repository, no Ingenic or
FlashForge material, and no web search for Ingenic's versions of these files or functions.

## Tests

- `host-tests/`: `make test` runs `test_cr9.py`, which builds and runs four C test programs
  against the stand-ins (register models that record every access, a settable
  `get_ddr_size`, a sample partition table and PLL header) and compiles each of the four files
  alone with `-Wall -Wextra -Werror -Os`. `make ctest` runs the C programs alone; `make size`
  gives MIPS object sizes when a cross compiler is on PATH.
- The specification's own tests (the SPL in the emulator reaching the kernel with today's
  clock rates and DDR path) are main's to run; the clean room has no emulator.
