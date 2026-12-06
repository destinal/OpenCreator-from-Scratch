// SPDX-License-Identifier: GPL-2.0-or-later
/* OpenCreator from Scratch - CR9 host tests: the register model. */
#include <stdio.h>
#include <stdlib.h>
#include "regmodel.h"

struct reg_event reg_log[REG_LOG_MAX];
unsigned int reg_log_len;
unsigned int (*reg_on_read)(unsigned int addr);
void (*reg_on_write)(unsigned int addr, unsigned int value);

static void record(char op, unsigned int addr, unsigned int value)
{
	if (reg_log_len >= REG_LOG_MAX) {
		/* a wait that never ends: fail instead of hanging the test */
		fprintf(stderr, "FAIL: more than %d register accesses (a wait without end?)\n",
			REG_LOG_MAX);
		exit(1);
	}
	reg_log[reg_log_len].op = op;
	reg_log[reg_log_len].addr = addr;
	reg_log[reg_log_len].value = value;
	reg_log_len++;
}

void reg_reset(void)
{
	reg_log_len = 0;
	reg_on_read = 0;
	reg_on_write = 0;
}

unsigned int reg_read(unsigned int addr)
{
	unsigned int value = reg_on_read ? reg_on_read(addr) : 0;

	record('R', addr, value);
	return value;
}

void reg_write(unsigned int value, unsigned int addr)
{
	record('W', addr, value);
	if (reg_on_write)
		reg_on_write(addr, value);
}
