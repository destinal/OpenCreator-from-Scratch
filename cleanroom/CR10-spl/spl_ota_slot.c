// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * OpenCreator from Scratch - written from the specification
 * cleanroom/CR10-spl.md; no vendor source was read.
 *
 * This program is free software; you can redistribute it and/or modify it
 * under the terms of the GNU General Public License as published by the Free
 * Software Foundation; either version 2 of the License, or (at your option)
 * any later version.
 *
 * The boot slot of the OTA configuration on U-Boot's own MMC path: the first
 * sector of the "ota" partition chooses between the two kernel partitions, the
 * chosen kernel is loaded, and the matching command line is returned.
 * Called by spl_mmc_load_image() once mmc_init() has succeeded (OCFS patch
 * 0001). On purpose there is no fall-back to the other slot, no retry, no
 * boot counter and no read of U-Boot proper.
 */
#include <common.h>
#include <spl.h>
#include <mmc.h>
#include "spl_gpt_partition.h"

char *spl_ota_load_kernel(struct mmc *mmc);
/*
 * Defined by the CPU code (writes back and invalidates both caches) but
 * declared in no header this file may include (CR10-answers.md, CR10-4).
 */
void flush_cache_all(void);

/* The flag: "ota:" and the second slot's name; the name itself is its tail. */
static const char ota_flag[] = "ota:" CONFIG_SPL_OS_NAME2;
#define FLAG_LEN	(sizeof(ota_flag) - 1)
#define SLOT2_NAME	(ota_flag + 4)

char *spl_ota_load_kernel(struct mmc *mmc)
{
	block_dev_desc_t *dev = &mmc->block_dev;
	const unsigned char *flag = (const unsigned char *)CONFIG_SYS_TEXT_BASE;
	/* the uImage header (64 bytes) is read to just below the text base */
	void *header = (void *)(CONFIG_SYS_TEXT_BASE - 64);
	const char *name = CONFIG_SPL_OS_NAME;
	/* the text itself on this board, an address on others: the cast suits
	 * both (CR10-answers.md, CR10-1) */
	char *args = (char *)CONFIG_SYS_SPL_ARGS_ADDR;
	unsigned int start, i;
	unsigned long count;

	/*
	 * Second slot only when the ota partition exists, its first sector was
	 * read, and the sector begins with the flag; only the flag's bytes are
	 * compared. A failed read counts as "first slot" (today's code does not
	 * look at the read's result; the specification asks for this reading).
	 */
	if (!spl_get_built_in_gpt_partition(CONFIG_SPL_OTA_NAME, &start, NULL) &&
	    dev->block_read(0, start, 1, (void *)flag) == 1) {
		for (i = 0; i < FLAG_LEN && flag[i] == (unsigned char)ota_flag[i]; i++)
			;
		if (i == FLAG_LEN) {
			name = SLOT2_NAME;
			args = (char *)CONFIG_SYS_SPL_ARGS_ADDR2;
		}
	}

	/*
	 * The chosen partition missing, or a failed read of it: one line naming
	 * the partition, then stop. Stopping on a read error is allowed by the
	 * specification and confirmed (CR10-answers.md, CR10-3; today's code goes
	 * on with whatever the memory holds). One text serves both cases, to keep
	 * within the size budget.
	 */
	if (spl_get_built_in_gpt_partition(name, &start, NULL) ||
	    dev->block_read(0, start, 1, header) != 1)
		goto stop;
	spl_parse_image_header(header);
	count = (spl_image.size + 511) / 512;
	if (dev->block_read(0, start, count,
			    (void *)(unsigned long)spl_image.load_addr) != count)
		goto stop;
	flush_cache_all();
	return args;

stop:
	puts(name);
	puts(": cannot load\n");
	hang();
}
