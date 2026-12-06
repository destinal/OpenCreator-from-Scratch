/* SPDX-License-Identifier: GPL-2.0-or-later */
/* OpenCreator from Scratch - CR10 host tests: counting checks (as CR9's). */
#ifndef OCFS_CR10_CHECK_H
#define OCFS_CR10_CHECK_H

#include <stdio.h>
#include <string.h>

static int checks, failures;

#define CHECK(cond) do { \
	checks++; \
	if (!(cond)) { \
		failures++; \
		printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
	} \
} while (0)

#define CHECK_STR(got, want) do { \
	checks++; \
	if (strcmp((got), (want))) { \
		failures++; \
		printf("FAIL %s:%d: got \"%s\", want \"%s\"\n", __FILE__, __LINE__, (got), (want)); \
	} \
} while (0)

#define CHECK_HEX(got, want) do { \
	checks++; \
	if ((unsigned int)(got) != (unsigned int)(want)) { \
		failures++; \
		printf("FAIL %s:%d: %s: got 0x%x, want 0x%x\n", __FILE__, __LINE__, #got, \
		       (unsigned int)(got), (unsigned int)(want)); \
	} \
} while (0)

#define FINISH(name) do { \
	printf("%s: %d checks, %d failed\n", (name), checks, failures); \
	return failures ? 1 : 0; \
} while (0)

#endif
