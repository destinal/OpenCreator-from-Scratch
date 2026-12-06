/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR9 host tests: a stand-in for <asm/io.h>.
 * With OCFS_HOST_MODEL the accesses go to the register model; without it
 * (the size measurement) they are plain volatile accesses.
 */
#ifndef OCFS_STUB_ASM_IO_H
#define OCFS_STUB_ASM_IO_H

#ifdef OCFS_HOST_MODEL
#include "regmodel.h"
#define readl(addr)		reg_read(addr)
#define writel(value, addr)	reg_write(value, addr)
#else
#define readl(addr)		(*(volatile unsigned int *)(unsigned long)(addr))
#define writel(value, addr)	(*(volatile unsigned int *)(unsigned long)(addr) = (value))
#endif

#endif
