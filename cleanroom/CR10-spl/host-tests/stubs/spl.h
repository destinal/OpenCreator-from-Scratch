/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR10 host tests: a stand-in for U-Boot's
 * <spl.h>: the global spl_image and spl_parse_image_header(), as U-Boot's
 * GPL spl.h declares them.
 */
#ifndef OCFS_STUB_SPL_H
#define OCFS_STUB_SPL_H

struct image_header;

struct spl_image_info {
	const char *name;
	u8 os;
	u32 load_addr;
	u32 entry_point;
	u32 size;
	u32 flags;
};

extern struct spl_image_info spl_image;

void spl_parse_image_header(const struct image_header *header);

#endif
