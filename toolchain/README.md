# The toolchain: mainline GCC with Ingenic's XBurst2 tuning

**State: the patch is written; nothing here has been compiled yet.** (docs/plan.md, Q57.)

OCFS is to build its own compiler and C library from source instead of copying the C
library and compiler run-time out of Ingenic's prebuilt toolchain (docs/provenance-audit.md,
point b). Ingenic's toolchain r6.0.0 (GCC 12.1) adds `-march=xburst2` to GCC; the Python
OCFS ships is compiled with it. Ingenic has not published the source of that GCC 12. It has
published the source of its earlier GCC 7.2 line, which has the same tuning. This folder
carries that tuning over to the GCC that Buildroot builds.

## Where the tuning comes from

| | |
|---|---|
| File | `ingenic-mips-toolchain-src.tar.gz` |
| From | Ingenic's public FTP server, `Ingenic-MIPS-Toolchain/src/` (`sources.lock`: `ingenic-toolchain-src`) |
| Size, SHA-256 | 532,387,347 bytes, `540c2d9909dd475831eea0dfcd5fd7de3bc9226a050d1425e88e402053d4f548` |
| What it is | Ingenic's toolchain sources of the r5.1.1 generation: GCC 7.2.0 (`src/gcc-7-2017.11`, datestamp 20170814), binutils 2017.11, glibc 2.29 |
| Licence | GCC: GPL-3.0-or-later (the files used here carry the FSF's notice); binutils: GPL-3.0-or-later |

The patches here are derived from those files and are under the same licences.

## What `-march=xburst2` is

No new instructions: the instruction set is MIPS32 release 2. It is a description of the
processor for the optimiser:

| Part | In Ingenic's GCC 7.2 (`gcc/config/mips/`) | In `patches/gcc/14.3.0/0001-mips-xburst2-tuning.patch` |
|---|---|---|
| The CPU's name, its instruction set, "never use branch-likely" | `mips-cpus.def` line 177 | the same entry, at the end of the list (`MIPS_ISA_MIPS32R2` for Ingenic's `33`) |
| The list of CPUs for the `cpu` attribute; the include of the pipeline file | `mips.md` lines 72, 1151 | the same two lines |
| The pipeline: two pipes; arithmetic and branches on either, loads (2 cycles) and stores on the first | `xburst2.md`, whole file | the file as it is, but for an empty entry (`,,`) removed from its first list |
| `TUNE_XBURST2` | `mips.h` line 321 | the same |
| Costs: the defaults | `mips.c` line 1139 | the same, as the last entry of the table |
| Two instructions issued per cycle | `mips.c` line 15825 | the same (`mips_issue_rate`) |
| Scheduler look-ahead of 2 | `mips.c` line 15972 | the same (`mips_multipass_dfa_lookahead`) |
| A load and the int-to-double conversion that alone uses it are kept together, to become one `lwc1` | `mips.c` lines 24514-24553, 25274-25278 (`mips_macro_fusion_p`, `mips_can_fuse_lwc1_pair_p`) | the same rule, as the two scheduler hooks |
| The table of CPU names for the options | `mips-tables.opt` (generated) | generated again by GCC's own `genopt.sh` |

Not carried over: the option `-mmacro-fusion` and the general pair rule behind it
(`mips_can_fusiable_pair_check`; off by default in Ingenic's source, and Ingenic's GCC 12
has no such option); everything for MXU and MXA (Ingenic's vector extensions; a separate
piece of work, not needed for `-march=xburst2`); Ingenic's default-option headers
(`ingenic-sgxxlite-*.h`: Buildroot sets the float mode and NaN encoding).

binutils: GCC hands `-march=xburst2` to the assembler, so the assembler must know the name.
One line in its table of CPUs (Ingenic's binutils 2017.11, `gas/config/tc-mips.c` line
19286), to be added as a patch for Buildroot's binutils version. Ingenic's line also turns
the MSA instructions on for that name; here the name means MIPS32 release 2 and nothing
more, and MSA is asked for with `-mmsa` as in mainline.

## What is to be checked

- The same functions compiled with `-O2 -march=xburst2` by Ingenic's prebuilt GCC 12 and
  by this port, side by side.
- GCC's execution tests under an emulator.
- On a real XBurst2 processor: self-checking programs, and one benchmark built for
  `mips32r2`, `mips32r5` and `xburst2` with the same compiler, so that the tuning's worth
  is a measured number.
