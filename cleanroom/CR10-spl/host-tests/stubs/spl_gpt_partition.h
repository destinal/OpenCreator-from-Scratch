/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR10 host tests: a stand-in for the tree's
 * common/spl/spl_gpt_partition.h, the prototype as cleanroom/CR9-answers.md
 * (CR9-0 a) gives it. The function is CR9's spl_gpt_partition.c; the tests
 * use a fake of it with a settable table.
 */
#ifndef OCFS_STUB_SPL_GPT_PARTITION_H
#define OCFS_STUB_SPL_GPT_PARTITION_H

int spl_get_built_in_gpt_partition(const char *name, unsigned int *offset,
				   unsigned int *size);

#endif
