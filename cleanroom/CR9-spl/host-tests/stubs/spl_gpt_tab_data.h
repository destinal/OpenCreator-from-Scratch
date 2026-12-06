/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR9 host tests: a sample of the generated
 * common/spl/spl_gpt_tab_data.h, in the form the dirty room's answers give
 * (CR9-answers.md, CR9-0 a): struct mmc_partition_data, a static (not const)
 * array, one record per partition, nothing else. The partition names are
 * OCFS's; the sector numbers are made up for the tests. With
 * OCFS_GPT_TERMINATED the table ends with a record without a name, which the
 * real generator does not write (the lookup's guard against it is an extra).
 */
#ifndef OCFS_STUB_SPL_GPT_TAB_DATA_H
#define OCFS_STUB_SPL_GPT_TAB_DATA_H

struct mmc_partition_data {
	const char *name;
	unsigned int offset_sector;
	unsigned int size_sector;
};

static struct mmc_partition_data partition_tab[] = {
	{ "xboot", 0, 2048 },
	{ "kernel", 2048, 16384 },
	{ "rootfs", 18432, 409600 },
	{ "kernel2", 428032, 16384 },
	{ "rootfs2", 444416, 409600 },
	{ "ota", 854016, 2048 },
	{ "usershare", 856064, 1048576 },
	{ "userdata", 1904640, 0 },
#ifdef OCFS_GPT_TERMINATED
	{ 0, 0, 0 },
#endif
};

#endif
