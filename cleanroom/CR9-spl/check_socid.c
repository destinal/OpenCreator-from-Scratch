// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * OpenCreator from Scratch - written from the specification
 * cleanroom/CR9-spl.md, amendment CR-SPL-4; no vendor source was read.
 *
 * Reads the SoC information from the X2600's EFUSE block and decodes the
 * chip variant and the DDR chip it carries.
 */
#include <common.h>
#include <asm/io.h>
#include <ddr/ddr_common.h>

#define EFUSE_BASE	0xb3480000
#define EFUSE_CTRL	(EFUSE_BASE + 0x0)
#define EFUSE_CFG	(EFUSE_BASE + 0x4)
#define EFUSE_STATE	(EFUSE_BASE + 0x8)
#define EFUSE_DATA(n)	(EFUSE_BASE + 0xc + 4 * (n))

#define CTRL_RDEN	(1U << 0)
#define CTRL_LENGTH(n)	((unsigned int)((n) - 1) << 16)	/* words to read */
#define CTRL_ADDR(a)	((unsigned int)(a) << 21)	/* word address */
#define CFG_RD_ADJ(x)	((unsigned int)(x) << 24)
#define CFG_RD_STROBE(x) ((unsigned int)(x) << 16)
#define STATE_RD_DONE	(1U << 0)

#define SOCINFO_WORD	0x1a
#define SOCINFO_WORDS	2

void read_socid(unsigned int *data)
{
	writel(CFG_RD_ADJ(4) | CFG_RD_STROBE(0), EFUSE_CFG);
	writel(0, EFUSE_CTRL);
	writel(CTRL_ADDR(SOCINFO_WORD) | CTRL_LENGTH(SOCINFO_WORDS), EFUSE_CTRL);
	/* The start bit by read-modify-write (CR9-answers.md, CR9-4). */
	writel(readl(EFUSE_CTRL) | CTRL_RDEN, EFUSE_CTRL);
	/* No limit on this wait, as today (CR9-answers.md, CR9-4). */
	while (!(readl(EFUSE_STATE) & STATE_RD_DONE))
		;
	data[0] = readl(EFUSE_DATA(0));
	data[1] = readl(EFUSE_DATA(1));
}

int check_socid(unsigned int *ddr_id, char *chip_name)
{
	static const char names[][8] = {
		"X2600", "X2600E", "X2600M", "X2600H", "X2660", "X2670", "X2670M",
	};
	unsigned int data[2], first, value, variant, vendor, type, capacity;

	read_socid(data);

	/*
	 * 40 bits from bit 24 of word 0, the lowest bit first: the first copy
	 * is word 0's bits 24-31 (its bits 0-7) and word 1's bits 0-11 (its
	 * bits 8-19); the second copy, the one used, is word 1's bits 12-31
	 * (confirmed: CR9-answers.md, CR9-4).
	 */
	first = (data[0] >> 24) | ((data[1] & 0xfff) << 8);
	value = data[1] >> 12;
	if (first != value || !value)
		return -1;

	/*
	 * DDR_CHIP_ID does not parenthesise its arguments, so they are plain
	 * variables (CR9-answers.md, first point). Stored before the variant
	 * is looked at, so an unknown variant still gives the DDR id
	 * (confirmed: CR9-answers.md, CR9-4).
	 */
	vendor = (value >> 11) & 0xf;
	type = (value >> 15) & 1 ? TYPE_DDR3 : TYPE_DDR2;
	capacity = (value >> 7) & 0xf;
	if (ddr_id)
		*ddr_id = DDR_CHIP_ID(vendor, type, capacity);

	variant = value >> 16;
	if (variant >= sizeof(names) / sizeof(names[0]))
		return -1;
	if (chip_name)
		strcpy(chip_name, names[variant]);
	return 0;
}
