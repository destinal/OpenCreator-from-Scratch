/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR9 host tests: a sample of the generated
 * common/spl/spl_gpt_tab_data.h. The record's type name and the partitions
 * are made up for the tests; the specification gives the array's name and the
 * three members only (QUESTIONS CR9-1). With OCFS_GPT_TERMINATED the table
 * ends with a record without a name, in case the real generator writes one.
 */
#ifndef OCFS_STUB_SPL_GPT_TAB_DATA_H
#define OCFS_STUB_SPL_GPT_TAB_DATA_H

struct ocfs_sample_partition {
	const char *name;
	unsigned int offset_sector;
	unsigned int size_sector;
};

static const struct ocfs_sample_partition partition_tab[] = {
	{ "uboot", 0, 2048 },
	{ "kernel", 2048, 16384 },
	{ "kernel2", 18432, 16384 },
	{ "rootfs", 34816, 409600 },
	{ "userdata", 444416, 0 },
#ifdef OCFS_GPT_TERMINATED
	{ 0, 0, 0 },
#endif
};

#endif
