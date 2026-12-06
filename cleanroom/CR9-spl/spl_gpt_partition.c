// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * OpenCreator from Scratch - written from the specification
 * cleanroom/CR9-spl.md, amendment CR-SPL-1; no vendor source was read.
 *
 * Looks a partition up by name in the table the build generates.
 */
#include <common.h>
#include "spl_gpt_partition.h"
#include "spl_gpt_tab_data.h"

int spl_get_built_in_gpt_partition(const char *name, unsigned int *offset,
				   unsigned int *size)
{
	unsigned int i;

	/*
	 * A null name finds nothing. Not done today (a null name would fault);
	 * no real call passes one (CR9-answers.md, CR9-1).
	 */
	if (!name)
		return -1;

	/*
	 * The table's length is the array's own: the generated table has no
	 * count and no end record (CR9-answers.md, CR9-0 a). A record without a
	 * name is passed over all the same (a harmless extra).
	 */
	for (i = 0; i < sizeof(partition_tab) / sizeof(partition_tab[0]); i++) {
		if (!partition_tab[i].name || strcmp(partition_tab[i].name, name))
			continue;
		if (offset)
			*offset = partition_tab[i].offset_sector;
		if (size)
			*size = partition_tab[i].size_sector;
		return 0;
	}
	return -1;
}
