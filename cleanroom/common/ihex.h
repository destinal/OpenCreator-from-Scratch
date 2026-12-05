/* SPDX-License-Identifier: MIT */
/* Intel HEX reader shared by the OCFS board flashers (CR4 IAPCommand, CR5 ISPCommand). */
#ifndef OCFS_IHEX_H
#define OCFS_IHEX_H

#include <stddef.h>
#include <stdint.h>

#define IHEX_MAX_IMAGE (16u << 20) /* refuse files spanning more than 16 MiB */

struct ihex_image {
	uint32_t base;  /* lowest address with data */
	uint32_t first; /* address of the file's first data record (CR4 lays its frames from it) */
	uint32_t size;  /* from base to the end of the highest data byte */
	uint8_t *data;  /* size bytes; addresses without data are 0xFF */
	uint8_t *used;  /* size flags: 1 where the file gave a byte */
};

/*
 * Read an Intel HEX file: records 00 (data), 01 (end), 02 (extended segment address),
 * 04 (extended linear address); 03 and 05 (start addresses) are accepted and ignored.
 * Every record's checksum is checked. Returns 0, or -1 with a message in err.
 */
int ihex_load(const char *path, struct ihex_image *img, char *err, size_t errlen);
void ihex_free(struct ihex_image *img);

#endif
