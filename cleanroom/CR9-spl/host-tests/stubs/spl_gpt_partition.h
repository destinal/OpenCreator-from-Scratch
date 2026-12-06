/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR9 host tests: a stand-in for the tree's
 * common/spl/spl_gpt_partition.h, the prototype as the specification gives it.
 */
#ifndef OCFS_STUB_SPL_GPT_PARTITION_H
#define OCFS_STUB_SPL_GPT_PARTITION_H

int spl_get_built_in_gpt_partition(const char *name, unsigned int *offset,
				   unsigned int *size);

#endif
