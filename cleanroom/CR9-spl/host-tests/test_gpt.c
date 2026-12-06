// SPDX-License-Identifier: GPL-2.0-or-later
/* OpenCreator from Scratch - CR9 host tests: CR-SPL-1, the partition lookup. */
#include "check.h"
#include "spl_gpt_partition.h"

int main(void)
{
	static const struct {
		const char *name;
		unsigned int offset, size;
	} want[] = {
		{ "uboot", 0, 2048 },
		{ "kernel", 2048, 16384 },
		{ "kernel2", 18432, 16384 },
		{ "rootfs", 34816, 409600 },
		{ "userdata", 444416, 0 },
	};
	static const char *const missing[] = {
		"", "kerne", "kernel3", "Kernel", "kernel ", " kernel", "boot", "userdat",
	};
	unsigned int i, offset, size;

	for (i = 0; i < sizeof(want) / sizeof(want[0]); i++) {
		/* both pointers */
		offset = size = 0xdeadbeef;
		CHECK(spl_get_built_in_gpt_partition(want[i].name, &offset, &size) == 0);
		CHECK_HEX(offset, want[i].offset);
		CHECK_HEX(size, want[i].size);
		/* only the offset */
		offset = 0xdeadbeef;
		CHECK(spl_get_built_in_gpt_partition(want[i].name, &offset, NULL) == 0);
		CHECK_HEX(offset, want[i].offset);
		/* only the size */
		size = 0xdeadbeef;
		CHECK(spl_get_built_in_gpt_partition(want[i].name, NULL, &size) == 0);
		CHECK_HEX(size, want[i].size);
		/* neither */
		CHECK(spl_get_built_in_gpt_partition(want[i].name, NULL, NULL) == 0);
	}

	/* a name that is not there: -1, nothing stored */
	for (i = 0; i < sizeof(missing) / sizeof(missing[0]); i++) {
		offset = size = 0xdeadbeef;
		CHECK(spl_get_built_in_gpt_partition(missing[i], &offset, &size) == -1);
		CHECK_HEX(offset, 0xdeadbeef);
		CHECK_HEX(size, 0xdeadbeef);
		CHECK(spl_get_built_in_gpt_partition(missing[i], NULL, NULL) == -1);
	}

	/* a null name (our choice: not found) */
	offset = size = 0xdeadbeef;
	CHECK(spl_get_built_in_gpt_partition(NULL, &offset, &size) == -1);
	CHECK_HEX(offset, 0xdeadbeef);
	CHECK_HEX(size, 0xdeadbeef);

	FINISH("CR-SPL-1 spl_gpt_partition");
}
