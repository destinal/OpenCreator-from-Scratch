// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * OpenCreator from Scratch - CR9 host tests: CR-SPL-3, the clock set-up.
 * pllsetting.c is compiled twice: pll_init_a with the sample values, and
 * pll_init_b with MPLL's EN value 0. The clock unit is a model that records
 * every access: a divider or mux change is seen done on the fourth poll of CPCSR, a PLL
 * locks on the third poll after it is switched on (or never).
 */
#include "check.h"
#include "regmodel.h"
#include <asm/arch/cpm.h>

int pll_init_a(void);
int pll_init_b(void);

#define REG(off)	(CPM_BASE_STANDIN + (off))
#define CCCR		REG(CPM_CPCCR)
#define CCSR		REG(CPM_CPCSR)
#define APLL		REG(CPM_CPAPCR)
#define MPLL		REG(CPM_CPMPCR)
#define EPLL		REG(CPM_CPEPCR)

/* what the sample values make, worked out by hand from the specification's bit fields */
#define CCR_SAFE_WANT	0x55700000	/* sources 1,1,1,1; three change-enable bits; dividers 0 */
#define APLL_WANT	0x06409101	/* M 100, N 2, OD1 2, OD0 1, enable */
#define MPLL_WANT	0x03204901	/* M 50, N 1, OD1 1, OD0 1, enable */
#define EPLL_WANT	0x01905a01	/* M 25, N 1, OD1 3, OD0 2, enable */
#define CCR_DIVS_WANT	0x55773310	/* safe + PDIV 7, H2DIV 3, H0DIV 3, L2DIV 1, CDIV 0 */
#define CCR_FINAL_WANT	0x9a073310	/* sources 2,1,2,2; no change-enable; the dividers */

/* what the PLL registers hold before: two enabled with other fields set, one off */
#define APLL_BEFORE	0x0ab00701
#define MPLL_BEFORE	0x0cd00001
#define EPLL_BEFORE	0x00000000

/* the model */
static unsigned int pll_value[3], pll_polls[3], never_locks;	/* never_locks: a register or 0 */
static unsigned int cccr_writes, csr_polls;

/*
 * CPCSR by CPCCR write (1st, 2nd, 3rd) and poll: three polls that must not end
 * the wait, then the one that must. The fourth holds only the bits that wait
 * looks at, so a wait on the wrong bits reads on (and fails the count).
 */
static const unsigned int csr_busy[3][4] = {
	{ 0xf0000001, 0x70000000, 0xe0000004, 0xf0000000 },	/* step 1: muxes and dividers */
	{ 0xf0000004, 0x00000002, 0xf0000001, 0x00000000 },	/* dividers: busy flags only */
	{ 0x00000000, 0x30000007, 0xe0000000, 0xf0000007 },	/* sources: mux bits only */
};

static int pll_index(unsigned int addr)
{
	return addr == APLL ? 0 : addr == MPLL ? 1 : addr == EPLL ? 2 : -1;
}

static unsigned int on_read(unsigned int addr)
{
	int i = pll_index(addr);

	if (addr == CCSR) {
		if (cccr_writes >= 1 && cccr_writes <= 3 && csr_polls < 4)
			return csr_busy[cccr_writes - 1][csr_polls++];
		return 0x0fffffff;	/* after that: nothing a wait wants */
	}
	if (i >= 0) {
		unsigned int v = pll_value[i] & ~8U;

		if ((v & 1) && addr != never_locks && ++pll_polls[i] >= 3)
			v |= 8;
		return v;
	}
	return 0;
}

static void on_write(unsigned int addr, unsigned int value)
{
	int i = pll_index(addr);

	if (addr == CCCR) {
		cccr_writes++;
		csr_polls = 0;
	}
	if (i >= 0) {
		pll_value[i] = value;
		pll_polls[i] = 0;
	}
}

static void model_start(unsigned int never)
{
	reg_reset();
	reg_on_read = on_read;
	reg_on_write = on_write;
	pll_value[0] = APLL_BEFORE;
	pll_value[1] = MPLL_BEFORE;
	pll_value[2] = EPLL_BEFORE;
	pll_polls[0] = pll_polls[1] = pll_polls[2] = 0;
	cccr_writes = csr_polls = 0;
	never_locks = never;
}

/* walking the record */
static unsigned int pos;

static void want_write(unsigned int addr, unsigned int value)
{
	CHECK(pos < reg_log_len && reg_log[pos].op == 'W');
	if (pos < reg_log_len) {
		CHECK_HEX(reg_log[pos].addr, addr);
		CHECK_HEX(reg_log[pos].value, value);
		pos++;
	}
}

/* exactly n reads of addr, the next access */
static void want_reads(unsigned int addr, unsigned int n)
{
	unsigned int got = 0;

	while (pos < reg_log_len && reg_log[pos].op == 'R' && reg_log[pos].addr == addr) {
		got++;
		pos++;
	}
	CHECK_HEX(got, n);
}

static void want_cccr(unsigned int value)
{
	want_write(CCCR, value);
	want_reads(CCSR, 4);		/* three polls busy, the fourth done */
}

/* a PLL that locks: read, write with enable clear, write the value, three polls */
static void want_pll(unsigned int addr, unsigned int before, unsigned int value)
{
	want_reads(addr, 1);
	want_write(addr, before & ~1U);
	want_write(addr, value);
	want_reads(addr, 3);
}

int main(void)
{
	unsigned int polls;

	/* the sample values: the exact order of writes and waits */
	model_start(0);
	CHECK(pll_init_a() == 0);
	pos = 0;
	want_cccr(CCR_SAFE_WANT);
	/* "keeping the rest": the first write is the value read with only the enable bit cleared */
	want_pll(APLL, APLL_BEFORE, APLL_WANT);
	want_pll(MPLL, MPLL_BEFORE, MPLL_WANT);
	want_pll(EPLL, EPLL_BEFORE, EPLL_WANT);
	want_cccr(CCR_DIVS_WANT);
	want_cccr(CCR_FINAL_WANT);
	CHECK_HEX(pos, reg_log_len);	/* and nothing after */
	CHECK_HEX(pll_value[0], APLL_WANT);
	CHECK_HEX(pll_value[1], MPLL_WANT);
	CHECK_HEX(pll_value[2], EPLL_WANT);

	/* MPLL's EN value 0: its register is neither read nor written */
	model_start(0);
	CHECK(pll_init_b() == 0);
	pos = 0;
	want_cccr(CCR_SAFE_WANT);
	want_pll(APLL, APLL_BEFORE, APLL_WANT);
	want_pll(EPLL, EPLL_BEFORE, EPLL_WANT);
	want_cccr(CCR_DIVS_WANT);
	want_cccr(CCR_FINAL_WANT);
	CHECK_HEX(pos, reg_log_len);
	CHECK_HEX(pll_value[1], MPLL_BEFORE);
	for (pos = 0; pos < reg_log_len; pos++)
		if (reg_log[pos].addr == MPLL)
			break;
	CHECK_HEX(pos, reg_log_len);

	/* a PLL that never locks: given up after 65 535 polls, the rest still done */
	model_start(MPLL);
	CHECK(pll_init_a() == 0);
	pos = 0;
	want_cccr(CCR_SAFE_WANT);
	want_pll(APLL, APLL_BEFORE, APLL_WANT);
	want_reads(MPLL, 1);
	want_write(MPLL, MPLL_BEFORE & ~1U);
	want_write(MPLL, MPLL_WANT);
	polls = pos;
	while (pos < reg_log_len && reg_log[pos].op == 'R' && reg_log[pos].addr == MPLL)
		pos++;
	polls = pos - polls;
	CHECK_HEX(polls, 65535);	/* at most 65 535 polls, as today */
	want_pll(EPLL, EPLL_BEFORE, EPLL_WANT);
	want_cccr(CCR_DIVS_WANT);
	want_cccr(CCR_FINAL_WANT);
	CHECK_HEX(pos, reg_log_len);

	/* the same for the first and the last PLL */
	model_start(APLL);
	CHECK(pll_init_a() == 0);
	CHECK(reg_log_len > 60000 && reg_log_len < 70100);
	CHECK(reg_log[reg_log_len - 5].op == 'W');
	CHECK_HEX(reg_log[reg_log_len - 5].value, CCR_FINAL_WANT);
	model_start(EPLL);
	CHECK(pll_init_a() == 0);
	CHECK(reg_log_len > 60000 && reg_log_len < 70100);
	CHECK(reg_log[reg_log_len - 5].op == 'W');
	CHECK_HEX(reg_log[reg_log_len - 5].value, CCR_FINAL_WANT);

	FINISH("CR-SPL-3 pllsetting");
}
