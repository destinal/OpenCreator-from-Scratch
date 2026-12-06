// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * OpenCreator from Scratch - written from the specification
 * cleanroom/CR9-spl.md, amendment CR-SPL-3; no vendor source was read.
 *
 * Sets the three PLLs and the clock dividers and sources of the X2600 from
 * the values the build generates.
 */
#include <common.h>
#include <asm/io.h>		/* cpm.h's macros need it; cpm.h does not include it */
#include <asm/arch/cpm.h>
#include <generated/pll_reg_values.h>

/* A PLL's control register */
#define PLL_EN		(1U << 0)
#define PLL_LOCKED	(1U << 3)
#define PLL_OD0(x)	((unsigned int)(x) << 8)
#define PLL_OD1(x)	((unsigned int)(x) << 11)
#define PLL_N(x)	((unsigned int)(x) << 14)
#define PLL_M(x)	((unsigned int)(x) << 20)

/* CPCCR */
#define CCR_CDIV(x)	((unsigned int)(x) << 0)
#define CCR_L2DIV(x)	((unsigned int)(x) << 4)
#define CCR_H0DIV(x)	((unsigned int)(x) << 8)
#define CCR_H2DIV(x)	((unsigned int)(x) << 12)
#define CCR_PDIV(x)	((unsigned int)(x) << 16)
#define CCR_CE_ALL	(7U << 20)	/* change enable: CPU, AHB0, AHB2/peripherals */
#define CCR_SEL_H2(x)	((unsigned int)(x) << 24)
#define CCR_SEL_H0(x)	((unsigned int)(x) << 26)
#define CCR_SEL_CPU(x)	((unsigned int)(x) << 28)
#define CCR_SEL_SRC(x)	((unsigned int)(x) << 30)

/* CPCSR */
#define CSR_BUSY	(7U << 0)	/* a divider change is under way */
#define CSR_MUX_OK	(0xfU << 28)	/* the four muxes have switched */

/* Every source select at 1: the external oscillator's path. */
#define CCR_SAFE	(CCR_SEL_SRC(1) | CCR_SEL_CPU(1) | CCR_SEL_H0(1) | \
			 CCR_SEL_H2(1) | CCR_CE_ALL)

/*
 * The generated values are field values, shifted into place here and not
 * masked (confirmed: CR9-answers.md, CR9-0 c and CR9-3).
 */
#define CCR_DIVS	(CCR_CDIV(CDIV_REG_VALUE) | CCR_L2DIV(L2DIV_REG_VALUE) | \
			 CCR_H0DIV(H0DIV_REG_VALUE) | CCR_H2DIV(H2DIV_REG_VALUE) | \
			 CCR_PDIV(PDIV_REG_VALUE))
#define CCR_SOURCES	(CCR_SEL_SRC(SEL_SRC_REG_VALUE) | \
			 CCR_SEL_CPU(SEL_CPLL_REG_VALUE) | \
			 CCR_SEL_H0(SEL_H0PLL_REG_VALUE) | \
			 CCR_SEL_H2(SEL_H2PLL_REG_VALUE))

/*
 * "Enable" of the five values: _EN_VALUE is 0 or 1 and only PLLs whose
 * _EN_VALUE is 1 are written, so the enable bit is 1 here (CR9-answers.md,
 * CR9-0 c).
 */
#define PLL_VALUE(P)	(PLL_EN |PLL_M(P##_M_VALUE) | PLL_N(P##_N_VALUE) | \
			 PLL_OD1(P##_OD1_VALUE) | PLL_OD0(P##_OD0_VALUE))

#define LOCK_POLLS	65535	/* at most this many polls, as today (CR9-answers.md, CR9-3) */

/*
 * Writes CPCCR and waits for the status. Only the wait for a PLL's lock is
 * bounded; this one has no limit, as today (CR9-answers.md, CR9-3).
 */
static void cpccr_set(unsigned int value, unsigned int mask, unsigned int want)
{
	cpm_outl(value, CPM_CPCCR);
	while ((cpm_inl(CPM_CPCSR) & mask) != want)
		;
}

/* Off, then on with the new values; a PLL that never locks is left behind. */
static void pll_set(unsigned int reg, unsigned int value)
{
	unsigned int polls = LOCK_POLLS;

	cpm_outl(cpm_inl(reg) & ~PLL_EN, reg);
	cpm_outl(value, reg);
	while (!(cpm_inl(reg) & PLL_LOCKED) && --polls)
		;
}

/*
 * Known difference from today's SPL (console only): today prints four lines
 * here, the A, M and E PLL control registers and the final CPCCR (and one on
 * a lock time-out). This file prints nothing, to save bytes; the owner may
 * decide later (CR9-answers.md, CR9-3).
 */
int pll_init(void)
{
	/* 1. the safe default: the oscillator everywhere, no division */
	cpccr_set(CCR_SAFE, CSR_MUX_OK | CSR_BUSY, CSR_MUX_OK);

	/* 2. the PLLs that are in use */
	if (APLL_EN_VALUE)
		pll_set(CPM_CPAPCR, PLL_VALUE(APLL));
	if (MPLL_EN_VALUE)
		pll_set(CPM_CPMPCR, PLL_VALUE(MPLL));
	if (EPLL_EN_VALUE)
		pll_set(CPM_CPEPCR, PLL_VALUE(EPLL));

	/* 3. the dividers first, the sources second */
	cpccr_set(CCR_SAFE | CCR_DIVS, CSR_BUSY, 0);
	cpccr_set(CCR_SOURCES | CCR_DIVS, CSR_MUX_OK, CSR_MUX_OK);

	return 0;
}
