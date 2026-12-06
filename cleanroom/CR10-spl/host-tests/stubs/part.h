/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR10 host tests: a stand-in for U-Boot's
 * <part.h>: the block device record, with block_read as U-Boot's GPL part.h
 * declares it (it returns the number of blocks read; mmc_spl.c returns 0 on
 * any failure). Members spl_ota_slot.c does not use are cut down.
 */
#ifndef OCFS_STUB_PART_H
#define OCFS_STUB_PART_H

typedef struct block_dev_desc {
	int if_type;
	int dev;
	lbaint_t lba;
	unsigned long blksz;
	unsigned long (*block_read)(int dev, lbaint_t start, lbaint_t blkcnt,
				    void *buffer);
	unsigned long (*block_write)(int dev, lbaint_t start, lbaint_t blkcnt,
				     const void *buffer);
	void *priv;
} block_dev_desc_t;

#endif
