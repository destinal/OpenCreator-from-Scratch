/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR9 host tests: a sample of the generated
 * <generated/pll_reg_values.h>. The numbers are made up for the tests (they
 * are not a board's); OCFS_PLL_SET_B is the same with MPLL not in use.
 */
#ifndef OCFS_STUB_PLL_REG_VALUES_H
#define OCFS_STUB_PLL_REG_VALUES_H

#define APLL_M_VALUE	100
#define APLL_N_VALUE	2
#define APLL_OD0_VALUE	1
#define APLL_OD1_VALUE	2
#define APLL_EN_VALUE	1

#define MPLL_M_VALUE	50
#define MPLL_N_VALUE	1
#define MPLL_OD0_VALUE	1
#define MPLL_OD1_VALUE	1
#ifdef OCFS_PLL_SET_B
#define MPLL_EN_VALUE	0
#else
#define MPLL_EN_VALUE	1
#endif

#define EPLL_M_VALUE	25
#define EPLL_N_VALUE	1
#define EPLL_OD0_VALUE	2
#define EPLL_OD1_VALUE	3
#define EPLL_EN_VALUE	1

#define CDIV_REG_VALUE		0
#define L2DIV_REG_VALUE		1
#define H0DIV_REG_VALUE		3
#define H2DIV_REG_VALUE		3
#define PDIV_REG_VALUE		7

#define SEL_SRC_REG_VALUE	2
#define SEL_CPLL_REG_VALUE	1
#define SEL_H0PLL_REG_VALUE	2
#define SEL_H2PLL_REG_VALUE	2

#endif
