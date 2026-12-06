/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR9 host tests: a register model. Every read and
 * write is recorded; a test supplies what a read returns and what a write does.
 */
#ifndef OCFS_STUB_REGMODEL_H
#define OCFS_STUB_REGMODEL_H

struct reg_event {
	char op;		/* 'R' or 'W' */
	unsigned int addr;
	unsigned int value;
};

#define REG_LOG_MAX 400000

extern struct reg_event reg_log[REG_LOG_MAX];
extern unsigned int reg_log_len;
extern unsigned int (*reg_on_read)(unsigned int addr);
extern void (*reg_on_write)(unsigned int addr, unsigned int value);

void reg_reset(void);
unsigned int reg_read(unsigned int addr);
void reg_write(unsigned int value, unsigned int addr);

#endif
