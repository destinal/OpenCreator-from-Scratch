/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR9 host tests: a stand-in for
 * <ddr/ddr_common.h>, written from the dirty room's answers (CR9-answers.md,
 * CR9-0 d): the types are an enumeration (LPDDR2 0, LPDDR3 1, DDR3 2, DDR2 3)
 * and DDR_CHIP_ID puts type at bit 6, vendor at bit 3 and capacity at bit 0,
 * ORed, vendor not masked. Like the real macro it does NOT parenthesise its
 * arguments, so a caller passing expressions is caught by the tests.
 */
#ifndef OCFS_STUB_DDR_COMMON_H
#define OCFS_STUB_DDR_COMMON_H

enum {
	TYPE_LPDDR2,
	TYPE_LPDDR3,
	TYPE_DDR3,
	TYPE_DDR2,
};

#define DDR_CHIP_ID(vendor, type, capacity) (type << 6 | vendor << 3 | capacity)

#endif
