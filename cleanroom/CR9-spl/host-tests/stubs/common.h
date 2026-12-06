/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR9 host tests: a stand-in for U-Boot's
 * <common.h>, written for these tests. It declares only what the four files
 * use (the C library's string functions, as U-Boot's own lib/string.c has them).
 */
#ifndef OCFS_STUB_COMMON_H
#define OCFS_STUB_COMMON_H

#include <stddef.h>

char *strstr(const char *, const char *);
char *strcpy(char *, const char *);
int strcmp(const char *, const char *);
size_t strlen(const char *);
void *memcpy(void *, const void *, size_t);
void *memmove(void *, const void *, size_t);

#endif
