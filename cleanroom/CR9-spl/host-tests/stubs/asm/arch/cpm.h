/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR9 host tests: a stand-in for <asm/arch/cpm.h>.
 * The five offsets and the base are INVENTED for the tests (the tree's header
 * was not read); only that the five names differ matters here. Like the real
 * one (CR9-answers.md, CR9-0 b) it defines cpm_inl/cpm_outl over readl/writel
 * and does not include <asm/io.h>: the user must.
 */
#ifndef OCFS_STUB_CPM_H
#define OCFS_STUB_CPM_H

#define CPM_BASE_STANDIN	0xb0000000

#define CPM_CPCCR	0x00
#define CPM_CPAPCR	0x10
#define CPM_CPMPCR	0x14
#define CPM_CPEPCR	0x18
#define CPM_CPCSR	0xd4

#define cpm_inl(off)		readl(CPM_BASE_STANDIN + (off))
#define cpm_outl(value, off)	writel(value, CPM_BASE_STANDIN + (off))

#endif
