// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * OpenCreator from Scratch - written from the specification
 * cleanroom/CR9-spl.md, amendment CR-SPL-2; no vendor source was read.
 *
 * Replaces the placeholder "[mem-start ... mem-end]" of the built-in kernel
 * command line by the memory arguments for the RAM size found. No printf.
 */
#include <common.h>

/* The RAM size in megabytes; declared in no header (CR9-answers.md, CR9-0 b). */
unsigned int get_ddr_size(void);

/* The board's configuration header defines these; 0 means unused. */
#ifndef CONFIG_RMEM_MB
#define CONFIG_RMEM_MB 0
#endif
#ifndef CONFIG_RMEM_KB
#define CONFIG_RMEM_KB 0
#endif
#ifndef CONFIG_NMEM_MB
#define CONFIG_NMEM_MB 0
#endif
#ifndef CONFIG_NMEM_KB
#define CONFIG_NMEM_KB 0
#endif
#ifndef CONFIG_RTOS_SIZE_MB
#define CONFIG_RTOS_SIZE_MB 0
#endif
#ifndef CONFIG_RTOS_SIZE_KB
#define CONFIG_RTOS_SIZE_KB 0
#endif
#ifndef CONFIG_LCD_MEM_MB
#define CONFIG_LCD_MEM_MB 0
#endif
#ifndef CONFIG_LCD_MEM_KB
#define CONFIG_LCD_MEM_KB 0
#endif

#define MARK_START	"[mem-start"
#define MARK_END	"mem-end]"

#define LOW_MB		256	/* the first mem= covers at most this much */
/*
 * Where the RAM above LOW_MB is placed: the fixed 768 MB mark, whatever
 * the RAM size (confirmed: CR9-answers.md, CR9-2).
 */
#define HIGH_AT_MB	768

#if CONFIG_RMEM_KB || CONFIG_NMEM_KB || CONFIG_RTOS_SIZE_KB || CONFIG_LCD_MEM_KB
/*
 * Kilobytes: the _MB value times 1024 if set, else the _KB value, up to a
 * multiple of 4. Rounding is applied to the four regions only (confirmed:
 * CR9-answers.md, CR9-2); Linux's part and the high part are then
 * multiples of 4 anyway.
 */
#define UNIT		'K'
#define UNIT_SHIFT	10
#define PER_MB		1024U
#define REGION(mb, kb)	((((mb) ? (mb) * 1024U : (kb)) + 3U) & ~3U)
#else
#define UNIT		'M'
#define UNIT_SHIFT	20
#define PER_MB		1U
#define REGION(mb, kb)	((unsigned int)(mb))
#endif

/* The longest text: six arguments of at most 32 characters, five spaces. */
#define ARGS_MAX	200

static char *put_str(char *p, const char *s)
{
	while (*s)
		*p++ = *s++;
	return p;
}

static char *put_num(char *p, unsigned int v, unsigned int base)
{
	char digit[10];
	unsigned int n = 0;

	do {
		digit[n++] = "0123456789abcdef"[v % base];
		v /= base;
	} while (v);
	while (n)
		*p++ = digit[--n];
	return p;
}

/* One argument "<tag><size><unit>@0x<start in bytes>"; nothing for a size of 0. */
static char *put_arg(char *p, const char *first, const char *tag,
		     unsigned int size, unsigned int start)
{
	if (!size)
		return p;
	if (p != first)
		*p++ = ' ';
	p = put_str(p, tag);
	p = put_num(p, size, 10);
	*p++ = UNIT;
	p = put_str(p, "@0x");
	return put_num(p, start << UNIT_SHIFT, 16);
}

char *spl_board_process_mem_bootargs(char *cmdargs)
{
	static const struct {
		const char *tag;
		unsigned int size;
	} region[] = {
		{ "rmem=", REGION(CONFIG_RMEM_MB, CONFIG_RMEM_KB) },
		{ "nmem=", REGION(CONFIG_NMEM_MB, CONFIG_NMEM_KB) },
		{ "rtos_size=", REGION(CONFIG_RTOS_SIZE_MB, CONFIG_RTOS_SIZE_KB) },
		{ "lcd_mem=", REGION(CONFIG_LCD_MEM_MB, CONFIG_LCD_MEM_KB) },
	};
	char args[ARGS_MAX];
	char *start, *end, *p = args;
	unsigned int ram, low, at, i, len;

	/*
	 * A line without the placeholder (or with only one of its two markers)
	 * is returned unchanged. Today's file assumes the placeholder is there;
	 * the board's line always has it (CR9-answers.md, CR9-2).
	 */
	if (!cmdargs)
		return cmdargs;
	start = strstr(cmdargs, MARK_START);
	if (!start)
		return cmdargs;
	end = strstr(start + sizeof(MARK_START) - 1, MARK_END);
	if (!end)
		return cmdargs;
	end += sizeof(MARK_END) - 1;

	ram = get_ddr_size();
	low = (ram > LOW_MB ? LOW_MB : ram) * PER_MB;

	/*
	 * Linux gets what the four regions leave of the low part. Regions
	 * larger than the low part leave Linux nothing, and that mem= is then
	 * left out as any size of 0; today's file would wrap, but no OCFS
	 * configuration gets there (CR9-answers.md, CR9-2: keep this).
	 */
	at = low;
	for (i = 0; i < 4; i++)
		at = at > region[i].size ? at - region[i].size : 0;

	p = put_arg(p, args, "mem=", at, 0);
	for (i = 0; i < 4; i++) {
		p = put_arg(p, args, region[i].tag, region[i].size, at);
		at += region[i].size;
	}
	if (ram > LOW_MB)
		p = put_arg(p, args, "mem=", (ram - LOW_MB) * PER_MB,
			    HIGH_AT_MB * PER_MB);

	/*
	 * The rest of the line follows the new text directly. The text is
	 * never longer than the placeholder in the configurations used; if it
	 * were, the line would grow and the caller's buffer must have the room
	 * (CR9-answers.md, CR9-2).
	 */
	len = p - args;
	memmove(start + len, end, strlen(end) + 1);
	memcpy(start, args, len);
	return cmdargs;
}
