// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * OpenCreator from Scratch - CR9 host tests: CR-SPL-2, the memory arguments.
 * spl_auto_args_mem.c is compiled once per set of configuration constants
 * (the Makefile renames its function to mem_<set>).
 */
#include "check.h"

char *mem_none(char *);		/* all constants 0 */
char *mem_rmem16(char *);	/* CONFIG_RMEM_MB 16 */
char *mem_allmb(char *);	/* RMEM 16, NMEM 8, RTOS 4, LCD 2 (MB) */
char *mem_kb(char *);		/* RMEM_MB 16, NMEM_KB 1022, RTOS_KB 4096, LCD_KB 1 */
char *mem_lcdkb(char *);	/* only CONFIG_LCD_MEM_KB 4096 */
char *mem_big(char *);		/* RMEM_MB 200, NMEM_MB 100: more than 256 MB */
char *mem_long(char *);		/* as mem_allmb: used with a short placeholder */
char *mem_gap(char *);		/* RMEM_MB 16, LCD_MEM_MB 2: nmem and rtos_size 0 */
char *mem_kbodd(char *);	/* RMEM_KB 4097, RTOS_SIZE_KB 2 */
char *mem_c5(char *);		/* the Creator 5's: RMEM_MB 16, RTOS_SIZE_MB 4 */

static unsigned int ddr_mb;

unsigned int get_ddr_size(void)
{
	return ddr_mb;
}

#define PH "[mem-start                                                                    mem-end]"

/* Runs fn on line with the given RAM size; checks the result and the returned pointer. */
static void run(char *(*fn)(char *), unsigned int mb, const char *line, const char *want)
{
	char buf[600];
	char *got;

	memset(buf, '#', sizeof(buf));
	strcpy(buf + 8, line);
	ddr_mb = mb;
	got = fn(buf + 8);
	CHECK(got == buf + 8);
	CHECK_STR(buf + 8, want);
	/* nothing before the line is touched */
	CHECK(!memcmp(buf, "########", 8));
}

int main(void)
{
	/* the specification's two examples */
	run(mem_none, 256, PH, "mem=256M@0x0");
	run(mem_rmem16, 512, PH, "mem=240M@0x0 rmem=16M@0xf000000 mem=256M@0x30000000");

	/* text before and after the placeholder is kept */
	run(mem_none, 256, "console=ttyS0,115200n8 " PH " root=/dev/mmcblk0p7 rw rootwait",
	    "console=ttyS0,115200n8 mem=256M@0x0 root=/dev/mmcblk0p7 rw rootwait");
	run(mem_rmem16, 512, "a=1 " PH " b=2",
	    "a=1 mem=240M@0x0 rmem=16M@0xf000000 mem=256M@0x30000000 b=2");
	run(mem_none, 256, "a=1 " PH, "a=1 mem=256M@0x0");
	run(mem_none, 256, PH " b=2", "mem=256M@0x0 b=2");
	/* the shortest placeholder, and one with text of its own between the markers */
	run(mem_none, 64, "x [mem-startmem-end] y", "x mem=64M@0x0 y");
	run(mem_none, 128, "x [mem-start mem=1M@0x0 anything mem-end] y", "x mem=128M@0x0 y");

	/* smaller and larger RAM, megabytes */
	run(mem_none, 64, PH, "mem=64M@0x0");
	run(mem_none, 128, PH, "mem=128M@0x0");
	run(mem_none, 257, PH, "mem=256M@0x0 mem=1M@0x30000000");
	run(mem_none, 512, PH, "mem=256M@0x0 mem=256M@0x30000000");
	run(mem_none, 1024, PH, "mem=256M@0x0 mem=768M@0x30000000");
	run(mem_rmem16, 128, PH, "mem=112M@0x0 rmem=16M@0x7000000");
	run(mem_rmem16, 256, PH, "mem=240M@0x0 rmem=16M@0xf000000");

	/* all four regions, stacked in the order rmem, nmem, rtos_size, lcd_mem */
	run(mem_allmb, 256, PH,
	    "mem=226M@0x0 rmem=16M@0xe200000 nmem=8M@0xf200000 rtos_size=4M@0xfa00000 "
	    "lcd_mem=2M@0xfe00000");
	run(mem_allmb, 512, "q " PH " r",
	    "q mem=226M@0x0 rmem=16M@0xe200000 nmem=8M@0xf200000 rtos_size=4M@0xfa00000 "
	    "lcd_mem=2M@0xfe00000 mem=256M@0x30000000 r");

	/*
	 * kilobytes: one _KB constant is set, so everything is in K.
	 * rmem 16 MB = 16384 K; nmem 1022 K -> 1024 K; rtos 4096 K; lcd 1 K -> 4 K.
	 * Linux: 262144 - 16384 - 1024 - 4096 - 4 = 240636 K, ends at 0xeaff000.
	 */
	run(mem_kb, 256, PH,
	    "mem=240636K@0x0 rmem=16384K@0xeaff000 nmem=1024K@0xfaff000 "
	    "rtos_size=4096K@0xfbff000 lcd_mem=4K@0xffff000");
	run(mem_kb, 512, "a " PH " z",
	    "a mem=240636K@0x0 rmem=16384K@0xeaff000 nmem=1024K@0xfaff000 "
	    "rtos_size=4096K@0xfbff000 lcd_mem=4K@0xffff000 mem=262144K@0x30000000 z");
	run(mem_kb, 64, PH,
	    "mem=44028K@0x0 rmem=16384K@0x2aff000 nmem=1024K@0x3aff000 "
	    "rtos_size=4096K@0x3bff000 lcd_mem=4K@0x3fff000");

	/* kilobytes with regions of size 0 left out */
	run(mem_lcdkb, 256, PH, "mem=258048K@0x0 lcd_mem=4096K@0xfc00000");
	run(mem_lcdkb, 1024, PH,
	    "mem=258048K@0x0 lcd_mem=4096K@0xfc00000 mem=786432K@0x30000000");

	/*
	 * The Creator 5's constants and its 78-character placeholder, with the
	 * dirty room's result for 256 MB (CR9-answers.md, CR9-2).
	 */
	run(mem_c5, 256, "console=ttyS2 [mem-start"
	    "------------------------------------------------------------"
	    "mem-end] rootwait",
	    "console=ttyS2 mem=236M@0x0 rmem=16M@0xec00000 rtos_size=4M@0xfc00000 rootwait");
	run(mem_c5, 512, PH,
	    "mem=236M@0x0 rmem=16M@0xec00000 rtos_size=4M@0xfc00000 mem=256M@0x30000000");

	/* regions of size 0 between two that are set: left out, the next one stacks directly */
	run(mem_gap, 256, PH, "mem=238M@0x0 rmem=16M@0xee00000 lcd_mem=2M@0xfe00000");
	run(mem_gap, 384, PH,
	    "mem=238M@0x0 rmem=16M@0xee00000 lcd_mem=2M@0xfe00000 mem=128M@0x30000000");
	/* kilobytes from _KB values only: 4097 K -> 4100 K, 2 K -> 4 K */
	run(mem_kbodd, 256, PH, "mem=258040K@0x0 rmem=4100K@0xfbfe000 rtos_size=4K@0xffff000");

	/* no placeholder, or half of one: the line comes back unchanged */
	run(mem_rmem16, 512, "console=ttyS0 root=/dev/ram0", "console=ttyS0 root=/dev/ram0");
	run(mem_rmem16, 512, "", "");
	run(mem_rmem16, 512, "a [mem-start b", "a [mem-start b");
	run(mem_rmem16, 512, "a mem-end] b", "a mem-end] b");
	run(mem_rmem16, 512, "a mem-end] [mem-start b", "a mem-end] [mem-start b");
	CHECK(mem_none(NULL) == NULL);

	/*
	 * Not in the specification (QUESTIONS CR9-2): regions larger than the
	 * low 256 MB leave Linux nothing; its mem= is left out.
	 */
	run(mem_big, 256, PH, "rmem=200M@0x0 nmem=100M@0xc800000");
	run(mem_big, 512, PH, "rmem=200M@0x0 nmem=100M@0xc800000 mem=256M@0x30000000");

	/* Not in the specification either: new text longer than the placeholder; the line grows. */
	run(mem_long, 512, "q [mem-startmem-end] r",
	    "q mem=226M@0x0 rmem=16M@0xe200000 nmem=8M@0xf200000 rtos_size=4M@0xfa00000 "
	    "lcd_mem=2M@0xfe00000 mem=256M@0x30000000 r");

	FINISH("CR-SPL-2 spl_auto_args_mem");
}
