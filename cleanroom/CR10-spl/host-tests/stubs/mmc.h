/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR10 host tests: a stand-in for U-Boot's
 * <mmc.h>: struct mmc with its block device record (as in U-Boot's GPL
 * mmc.h, the record is a member, block_dev). The members before it are a few
 * placeholders; spl_ota_slot.c uses block_dev only.
 */
#ifndef OCFS_STUB_MMC_H
#define OCFS_STUB_MMC_H

#include <part.h>

struct mmc {
	char name[32];
	void *priv;
	uint has_init;
	uint read_bl_len;
	u64 capacity;
	block_dev_desc_t block_dev;
};

#endif
