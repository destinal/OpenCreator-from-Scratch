/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR9 host tests: a stand-in for
 * <ddr/ddr_common.h>. The three definitions are INVENTED for the tests (the
 * tree's header was not read; QUESTIONS CR9-4); the tests check only that the
 * three decoded fields reach DDR_CHIP_ID in the right places.
 */
#ifndef OCFS_STUB_DDR_COMMON_H
#define OCFS_STUB_DDR_COMMON_H

#define TYPE_DDR2	0x51
#define TYPE_DDR3	0x52
#define DDR_CHIP_ID(vendor, type, capacity) \
	(((unsigned int)(vendor) << 16) | ((unsigned int)(type) << 8) | (unsigned int)(capacity))

#endif
