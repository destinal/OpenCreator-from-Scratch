# The toolchain: mainline GCC with Ingenic's XBurst2 tuning

**State (2026-12-05): built.** Buildroot builds GCC 14.3.0 with this port, binutils 2.44
and glibc 2.42 (`OCFS_TC=own ./build.sh rootfs`); the root file system has been built
with it, and its code has run correctly on a real XBurst2 (below). The stages outside
Buildroot (python-hf, the screen, the camera streamer, Moonraker's two compiled packages)
use the same compiler. (docs/plan.md, Q57.)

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

## The port compiled alone, and its code beside Ingenic's (2026-12-05)

GCC 14.3.0 with the patch builds as a cross compiler proper (`make all-gcc`, configured as
Ingenic's GCC 12 is: `--with-arch=xburst2 --with-abi=32 --with-float=hard --with-nan=2008
--with-fp-32=64 --with-odd-spreg-32=yes --with-madd4=no`). Its default output says
`.module arch=xburst2`, `fp=64`, `.nan 2008`, and is the same as with `-march=xburst2`.
(A build machine whose own g++ defaults to C++20 or later needs `CXX='g++ -std=gnu++17'`
for GCC 14's own sources.)

`tests/tune.c` at `-O2`, instruction lines that differ, function by function:

| Function | port: xburst2 against mips32r2 | Ingenic 12: xburst2 against mips32r2 | port xburst2 against Ingenic 12 xburst2 |
|---|---|---|---|
| sum_mix | 2 | 2 | 0: identical |
| int_to_double_sum | 14 | 11 | 11 |
| dot | 11 | 17 | 10 (same instructions, other order and registers) |
| count_if | 17 | 4 | 13 |
| walk | 0 | 0 | 0: identical |
| saxpy_i | 0 | 0 | 0: identical |
| isqrt | 28 | 50 | 48 |
| axpby | 6 | 16 | 16 (same instructions) |
| interp | 12 | 29 | 90 |

So the tuning is in force (the port's xburst2 code differs from its mips32r2 code where
Ingenic's does), three functions come out identical to Ingenic's compiler, and the rest
differ as two GCC versions two years apart differ (the port's mips32r2 code differs from
Ingenic 12's mips32r2 code in 131 lines of the first seven functions). In
`int_to_double_sum` the port loads straight into the FPU register (`lwc1`; the pair rule's
case), where Ingenic's 12 goes through an integer register.

## Measured on a real XBurst2 (2026-12-05)

An X2000E board (two XBurst2 cores; not the Creator 5's X2600), in a recovery Linux run from
RAM, kernel 6.6. `tests/bench.c` built with Ingenic's own GCC 12.1 (static, o32, 64-bit FPU
mode, 2008 NaN), three passes, best of three in milliseconds. Every row of every pass gave
the expected result.

| Kernel | mips32r2 | mips32r5 | xburst2 | xburst2 -O3 | xburst2 -mmsa -O3 |
|---|---|---|---|---|---|
| sum_mix | 18.0 | 19.2 | 19.2 | 19.3 | 18.7 |
| int_to_double | 24.9 | 24.9 | 24.8 | 24.8 | 24.9 |
| dot | 39.1 | 39.7 | 39.5 | 39.3 | 39.7 |
| count_if | 36.0 | 29.5 | 38.5 | 38.4 | 35.9 |
| walk | 90.2 | 96.5 | 97.4 | 94.7 | 97.3 |
| saxpy_i | 26.8 | 30.0 | 30.4 | 30.0 | 13.1 |
| isqrt | 121.6 | 112.2 | 119.1 | 119.1 | 123.5 |

What it says: on these kernels Ingenic's XBurst2 tuning is not faster than plain MIPS32r2
code from the same compiler; MSA code runs, and is 2.3 times faster on the one kernel GCC
vectorises.

### The port on the same board

The same board and method, the program with two more kernels (`axpby`, `interp`), built
with OCFS's own toolchain (GCC 14.3.0 with this port, binutils 2.44, glibc 2.42, built from
source by Buildroot) and again with Ingenic's GCC 12.1. All 243 rows of the nine programs'
three passes gave the expected result: code from the port, its assembler and its C library
computes right on a real XBurst2. Best of three, milliseconds:

| Kernel | port r2 | port r5 | **port xburst2** | Ingenic r2 | **Ingenic xburst2** | port xburst2 -O3 -mmsa | Ingenic xburst2 -O3 -mmsa |
|---|---|---|---|---|---|---|---|
| sum_mix | 17.9 | 19.1 | 19.2 | 17.9 | 19.1 | 18.7 | 18.7 |
| int_to_double | 24.9 | 24.9 | 21.6 | 24.9 | 24.9 | 21.5 | 24.9 |
| dot | 39.8 | 39.3 | 39.5 | 39.0 | 39.0 | 39.8 | 38.8 |
| count_if | 36.0 | 36.3 | 29.2 | 36.8 | 38.4 | 29.5 | 36.0 |
| walk | 101.8 | 90.1 | 93.5 | 89.0 | 91.1 | 93.6 | 91.9 |
| saxpy_i | 27.3 | 28.3 | 29.0 | 29.1 | 29.0 | 11.5 | 10.1 |
| isqrt | 123.7 | 122.9 | 119.4 | 116.7 | 119.2 | 120.2 | 123.5 |
| axpby | 72.2 | 72.1 | 73.2 | 71.3 | 73.1 | 63.5 | 63.5 |
| interp | 96.5 | 109.2 | 95.5 | 110.2 | 101.3 | 103.0 | 103.8 |

The port's xburst2 code is level with or ahead of Ingenic's GCC 12 xburst2 code on every
kernel but one (`walk`, 3 % behind): `int_to_double` 13 % faster (the load straight into
the FPU register), `count_if` 24 %, `interp` 6 %. MSA: 2.5 to 2.9 times on `saxpy_i`,
13 % on `axpby`; OCFS builds nothing with `-mmsa` today. Small kernels on another XBurst2
chip than the printer's: a measure of the compiler, not of the printer.
