/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * OpenCreator from Scratch - CR10 host tests: a stand-in for U-Boot's
 * <common.h>, written for these tests. It declares only what spl_ota_slot.c
 * uses (puts, hang, the small integer types) and, as the
 * real one does through the board's configuration header, the CONFIG_
 * constants. Their values are INVENTED here (the specification names them but
 * gives no addresses); a host test overrides them (host-tests/host_config.h).
 */
#ifndef OCFS_STUB_COMMON_H
#define OCFS_STUB_COMMON_H

#include <stddef.h>	/* NULL */

typedef unsigned char u8;
typedef unsigned int u32;
typedef unsigned long long u64;
typedef unsigned int uint;
typedef unsigned short ushort;
typedef unsigned long ulong;
/* block numbers: an unsigned long here (invented; the real type is configured) */
typedef unsigned long lbaint_t;

#ifdef OCFS_HOST_MODEL
/* on the host, the test's own versions (the C library has a puts of its own) */
#define puts ocfs_puts
#define hang ocfs_hang
#endif

void puts(const char *s);
/* not returning, as the real one (CR10-answers.md, CR10-4) */
void hang(void) __attribute__((noreturn));
/* flush_cache_all() is NOT declared here: the real common.h does not declare it
 * (CR10-answers.md, CR10-4), so the file must declare it itself. */

/* The names come from the specification; the addresses are invented. */
#ifndef CONFIG_SPL_OTA_NAME
#define CONFIG_SPL_OTA_NAME		"ota"
#endif
#ifndef CONFIG_SPL_OS_NAME
#define CONFIG_SPL_OS_NAME		"kernel"
#endif
#ifndef CONFIG_SPL_OS_NAME2
#define CONFIG_SPL_OS_NAME2		"kernel2"
#endif
#ifndef CONFIG_SYS_TEXT_BASE
#define CONFIG_SYS_TEXT_BASE		0x80100000
#endif
#ifndef CONFIG_SYS_SPL_ARGS_ADDR
#define CONFIG_SYS_SPL_ARGS_ADDR	0x80004000
#endif
#ifndef CONFIG_SYS_SPL_ARGS_ADDR2
#define CONFIG_SYS_SPL_ARGS_ADDR2	0x80004400
#endif

#endif
