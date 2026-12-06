// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * OpenCreator from Scratch - CR9 host tests: CR-SPL-4, the SoC information.
 * The EFUSE block is a model: the control register reads back what was
 * written; a read started through it is done on the third poll of the status
 * register and gives the two words set.
 */
#include "check.h"
#include "regmodel.h"
#include <ddr/ddr_common.h>

void read_socid(unsigned int *data);
int check_socid(unsigned int *ddr_id, char *chip_name);

#define EFUSE	0xb3480000

static unsigned int word[2], ctrl, polls, started;

static unsigned int on_read(unsigned int addr)
{
	if (addr == EFUSE)
		return ctrl;
	if (addr == EFUSE + 0x8)
		return started && ++polls >= 3 ? 0xa5a5a501 : 0xa5a5a500;
	/* data only after a completed read of two words from word 0x1a */
	if (addr == EFUSE + 0xc || addr == EFUSE + 0x10) {
		if (started && polls >= 3 && ctrl == 0x03410001)
			return word[(addr - EFUSE - 0xc) / 4];
		return 0xffffffff;
	}
	return 0;
}

static void on_write(unsigned int addr, unsigned int value)
{
	if (addr == EFUSE) {
		ctrl = value;
		if (value & 1) {
			started = 1;
			polls = 0;
		}
	}
}

/* The two fuse words for a 20-bit value stored twice from bit 24 of word 0. */
static void set_copies(unsigned int first, unsigned int second, unsigned int other)
{
	word[0] = (first & 0xff) << 24 | (other & 0x00ffffff);
	word[1] = (first >> 8 & 0xfff) | second << 12;
	reg_reset();
	reg_on_read = on_read;
	reg_on_write = on_write;
	ctrl = polls = started = 0;
}

/*
 * The DDR id as the dirty room's answers give DDR_CHIP_ID (CR9-answers.md,
 * CR9-0 d), written out here rather than taken from the stand-in macro: type
 * (DDR3 2, DDR2 3) at bit 6, vendor at bit 3 (not masked), capacity at bit 0.
 */
static unsigned int want_id(unsigned int vendor, unsigned int ddr3, unsigned int capacity)
{
	return (ddr3 ? 2U : 3U) << 6 | vendor << 3 | capacity;
}

static unsigned int make(unsigned int variant, unsigned int type, unsigned int vendor,
			 unsigned int capacity, unsigned int low7)
{
	return variant << 16 | type << 15 | vendor << 11 | capacity << 7 | low7;
}

int main(void)
{
	static const char *const names[] = {
		"X2600", "X2600E", "X2600M", "X2600H", "X2660", "X2670", "X2670M",
	};
	static const struct reg_event want[] = {
		{ 'W', EFUSE + 0x4, 0x04000000 },	/* read-adjust 4, read-strobe 0 */
		{ 'W', EFUSE + 0x0, 0x00000000 },
		{ 'W', EFUSE + 0x0, 0x03410000 },	/* word 0x1a, two words */
		{ 'R', EFUSE + 0x0, 0x03410000 },	/* start: read-modify-write */
		{ 'W', EFUSE + 0x0, 0x03410001 },
		{ 'R', EFUSE + 0x8, 0xa5a5a500 },
		{ 'R', EFUSE + 0x8, 0xa5a5a500 },
		{ 'R', EFUSE + 0x8, 0xa5a5a501 },	/* done */
		{ 'R', EFUSE + 0xc, 0x12345678 },
		{ 'R', EFUSE + 0x10, 0x9abcdef0 },
	};
	unsigned int data[2], id, v, variant, type, vendor, capacity, i, bit;
	char name[16];

	/* read_socid: the register sequence, and the two words */
	set_copies(0, 0, 0);
	word[0] = 0x12345678;
	word[1] = 0x9abcdef0;
	data[0] = data[1] = 0;
	read_socid(data);
	CHECK_HEX(data[0], 0x12345678);
	CHECK_HEX(data[1], 0x9abcdef0);
	CHECK_HEX(reg_log_len, sizeof(want) / sizeof(want[0]));
	for (i = 0; i < sizeof(want) / sizeof(want[0]) && i < reg_log_len; i++) {
		CHECK(reg_log[i].op == want[i].op);
		CHECK_HEX(reg_log[i].addr, want[i].addr);
		CHECK_HEX(reg_log[i].value, want[i].value);
	}

	/* the layout, with a value whose bits are easy to follow */
	set_copies(0x12345, 0x12345, 0);
	CHECK_HEX(word[0], 0x45000000);
	CHECK_HEX(word[1], 0x12345123);

	/* every variant, with every vendor, both types, every capacity */
	for (variant = 0; variant < 7; variant++)
		for (type = 0; type < 2; type++)
			for (vendor = 0; vendor < 16; vendor++)
				for (capacity = 0; capacity < 16; capacity++) {
					v = make(variant, type, vendor, capacity,
						 (vendor * 7 + capacity) & 0x7f);
					if (!v)
						continue;	/* zero is checked below */
					/* the 24 bits below the information do not count */
					set_copies(v, v, 0x00ffffff * (capacity & 1));
					id = 0xdeadbeef;
					memset(name, '#', sizeof(name));
					CHECK(check_socid(&id, name) == 0);
					CHECK_STR(name, names[variant]);
					CHECK_HEX(id, want_id(vendor, type, capacity));
				}

	/* check_socid reads the fuses the same way */
	set_copies(0x18a80, 0x18a80, 0);
	CHECK(check_socid(&id, name) == 0);
	CHECK_HEX(reg_log_len, sizeof(want) / sizeof(want[0]));
	for (i = 0; i < 8 && i < reg_log_len; i++) {
		CHECK(reg_log[i].op == want[i].op);
		CHECK_HEX(reg_log[i].addr, want[i].addr);
		CHECK_HEX(reg_log[i].value, want[i].value);
	}

	/*
	 * The dirty room's figures (CR9-answers.md, first point): a DDR3 SoC
	 * value that must give id 0x89 and a DDR2 one that must give 0xc9, i.e.
	 * vendor 1, capacity 1 (here on an X2600E).
	 */
	set_copies(0x18880, 0x18880, 0);	/* variant 1, DDR3, vendor 1, capacity 1 */
	id = 0;
	CHECK(check_socid(&id, name) == 0);
	CHECK_HEX(id, 0x89);
	CHECK_STR(name, "X2600E");
	set_copies(0x10880, 0x10880, 0);	/* variant 1, DDR2, vendor 1, capacity 1 */
	id = 0;
	CHECK(check_socid(&id, name) == 0);
	CHECK_HEX(id, 0xc9);
	/* the stand-in macro agrees with the answers' figures for plain arguments */
	vendor = 1;
	capacity = 1;
	type = TYPE_DDR3;
	CHECK_HEX(DDR_CHIP_ID(vendor, type, capacity), 0x89);
	type = TYPE_DDR2;
	CHECK_HEX(DDR_CHIP_ID(vendor, type, capacity), 0xc9);

	/* null pointers */
	v = make(1, 1, 3, 5, 0);
	set_copies(v, v, 0);
	CHECK(check_socid(NULL, NULL) == 0);
	set_copies(v, v, 0);
	id = 0xdeadbeef;
	CHECK(check_socid(&id, NULL) == 0);
	CHECK_HEX(id, want_id(3, 1, 5));
	set_copies(v, v, 0);
	memset(name, '#', sizeof(name));
	CHECK(check_socid(NULL, name) == 0);
	CHECK_STR(name, "X2600E");

	/* the two copies differ in one bit, each bit of each copy in turn */
	for (bit = 0; bit < 20; bit++) {
		set_copies(v ^ 1U << bit, v, 0);
		id = 0xdeadbeef;
		strcpy(name, "untouched");
		CHECK(check_socid(&id, name) == -1);
		CHECK_HEX(id, 0xdeadbeef);
		CHECK_STR(name, "untouched");
		set_copies(v, v ^ 1U << bit, 0);
		CHECK(check_socid(&id, name) == -1);
		CHECK_HEX(id, 0xdeadbeef);
		CHECK_STR(name, "untouched");
	}

	/* zero (blank fuses), with and without other bits in the first word */
	set_copies(0, 0, 0);
	CHECK(check_socid(&id, name) == -1);
	set_copies(0, 0, 0x00ffffff);
	CHECK(check_socid(&id, name) == -1);
	CHECK(check_socid(NULL, NULL) == -1);
	CHECK_HEX(id, 0xdeadbeef);
	CHECK_STR(name, "untouched");
	/* only the second copy zero, only the first copy zero */
	set_copies(v, 0, 0);
	CHECK(check_socid(&id, name) == -1);
	set_copies(0, v, 0);
	CHECK(check_socid(&id, name) == -1);

	/* unknown variants 7-15: -1, no name; the DDR id is stored all the same (QUESTIONS CR9-4) */
	for (variant = 7; variant < 16; variant++) {
		v = make(variant, 0, 9, 2, 1);
		set_copies(v, v, 0);
		id = 0xdeadbeef;
		strcpy(name, "untouched");
		CHECK(check_socid(&id, name) == -1);
		CHECK_STR(name, "untouched");
		CHECK_HEX(id, want_id(9, 0, 2));
		set_copies(v, v, 0);
		CHECK(check_socid(NULL, NULL) == -1);
	}

	FINISH("CR-SPL-4 check_socid");
}
