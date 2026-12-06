/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR10 host tests: the configuration constants for
 * a test build (included before everything else with -include).
 *
 * The text base must be host memory, since the code reads the ota sector
 * there and compares it: it is placed in the test's array ocfs_ram. The two
 * command lines are tested in two forms: with OCFS_ARGS_AS_TEXT as the texts
 * themselves, which is this board's form (CR10-answers.md, CR10-1: string
 * literals, root mmcblk0p2 and mmcblk0p4; the rest of each text is made up
 * here), and by default as addresses (the stand-in common.h's invented
 * values), the form other boards use; the file's cast suits both.
 */
#ifndef OCFS_HOST_CONFIG_H
#define OCFS_HOST_CONFIG_H

extern unsigned char ocfs_ram[8192];
#define CONFIG_SYS_TEXT_BASE		((unsigned long)(ocfs_ram + 4096))

#ifdef OCFS_ARGS_AS_TEXT
#define CONFIG_SYS_SPL_ARGS_ADDR	"console=ttyS2,115200n8 root=/dev/mmcblk0p2 rw"
#define CONFIG_SYS_SPL_ARGS_ADDR2	"console=ttyS2,115200n8 root=/dev/mmcblk0p4 rw"
#else
#define CONFIG_SYS_SPL_ARGS_ADDR	0x80004000UL
#define CONFIG_SYS_SPL_ARGS_ADDR2	0x80004400UL
#endif

#endif
