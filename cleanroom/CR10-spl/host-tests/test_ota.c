// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * OpenCreator from Scratch - CR10 host tests: spl_ota_load_kernel() against a
 * recording fake block device, a fake partition table (CR9's lookup is
 * replaced by a settable one), a fake spl_parse_image_header() and fakes of
 * puts, hang and flush_cache_all. Every read, parse, flush and hang is
 * recorded in order, and each run is checked against the exact sequence the
 * specification gives.
 */
#include <setjmp.h>
#include "check.h"	/* stdio before the stand-ins rename puts */
#include <common.h>
#include <spl.h>
#include <mmc.h>
#include "spl_gpt_partition.h"

char *spl_ota_load_kernel(struct mmc *mmc);
void flush_cache_all(void);

unsigned char ocfs_ram[8192];
struct spl_image_info spl_image;

#define TEXT	((unsigned char *)CONFIG_SYS_TEXT_BASE)
#define HEADER	(TEXT - 64)
#define ARGS1	((char *)CONFIG_SYS_SPL_ARGS_ADDR)
#define ARGS2	((char *)CONFIG_SYS_SPL_ARGS_ADDR2)
#define LOAD	0x80f00000u	/* a target address: recorded, never written */

/* --- the partition table (OCFS's names; CR9's sample sector numbers) --- */
static struct {
	const char *name;
	unsigned int offset;
	int present;
} parts[] = {
	{ "xboot", 0, 1 },
	{ "kernel", 2048, 1 },
	{ "rootfs", 18432, 1 },
	{ "kernel2", 428032, 1 },
	{ "rootfs2", 444416, 1 },
	{ "ota", 854016, 1 },
	{ "usershare", 856064, 1 },
	{ "userdata", 1904640, 1 },
};
enum { P_KERNEL = 1, P_KERNEL2 = 3, P_OTA = 5, NPARTS = 8 };
#define SEC_KERNEL	2048u
#define SEC_KERNEL2	428032u
#define SEC_OTA		854016u

int spl_get_built_in_gpt_partition(const char *name, unsigned int *offset,
				   unsigned int *size)
{
	int i;

	for (i = 0; i < NPARTS; i++) {
		if (!parts[i].present || strcmp(parts[i].name, name))
			continue;
		if (offset)
			*offset = parts[i].offset;
		if (size)
			*size = 16384;
		return 0;
	}
	return -1;
}

/* --- the recording --- */
struct ev {
	char kind;		/* R read, P parse, F flush, H hang */
	unsigned long start, count;
	const void *buf;
	int marker;		/* P: the first byte of the header given */
};
static struct ev evs[32];
static int nev, nreads, fail_read, bad_dev;
static unsigned char ota_sector[512];
static char out[256];
static jmp_buf hung_jb;
static u32 next_size, next_load;

static struct ev *add(char kind)
{
	struct ev *e = &evs[nev < 31 ? nev++ : 31];

	memset(e, 0, sizeof(*e));
	e->kind = kind;
	return e;
}

static int in_ram(const void *p)
{
	return (const unsigned char *)p >= ocfs_ram &&
	       (const unsigned char *)p + 512 <= ocfs_ram + sizeof(ocfs_ram);
}

/* The eMMC: the ota sector as the test sets it; each kernel's first sector
 * filled with its own marker byte (1 = kernel, 2 = kernel2). */
static unsigned long fake_read(int dev, lbaint_t start, lbaint_t blkcnt, void *buf)
{
	struct ev *e = add('R');

	e->start = start;
	e->count = blkcnt;
	e->buf = buf;
	if (dev != 0)
		bad_dev = 1;
	if (++nreads == fail_read)
		return 0;	/* as mmc_spl.c on a failure; nothing written */
	if (blkcnt == 1 && in_ram(buf)) {
		if (start == SEC_OTA)
			memcpy(buf, ota_sector, 512);
		else if (start == SEC_KERNEL)
			memset(buf, 1, 512);
		else if (start == SEC_KERNEL2)
			memset(buf, 2, 512);
		else
			memset(buf, 0xee, 512);
	}
	return blkcnt;
}

void spl_parse_image_header(const struct image_header *header)
{
	struct ev *e = add('P');

	e->buf = header;
	e->marker = in_ram(header) ? *(const unsigned char *)header : -1;
	spl_image.size = next_size;
	spl_image.load_addr = next_load;
}

void flush_cache_all(void)
{
	add('F');
}

void ocfs_puts(const char *s)
{
	strncat(out, s, sizeof(out) - strlen(out) - 1);
}

void ocfs_hang(void)
{
	add('H');
	longjmp(hung_jb, 1);
}

/* --- running and checking --- */
static void reset(void)
{
	int i;

	for (i = 0; i < NPARTS; i++)
		parts[i].present = 1;
	memset(ota_sector, 0, sizeof(ota_sector));
	fail_read = 0;
	next_size = 0x300040;	/* a 3 MiB kernel and its 64-byte header */
	next_load = LOAD - 64;
}

static char *run(void)
{
	static struct mmc mmc;

	memset(&mmc, 0, sizeof(mmc));
	mmc.block_dev.block_read = fake_read;
	nev = nreads = bad_dev = 0;
	out[0] = 0;
	memset(&spl_image, 0, sizeof(spl_image));
	/* stale memory: an earlier "ota:kernel2" where the ota sector goes */
	memset(ocfs_ram, 0x5a, sizeof(ocfs_ram));
	memcpy(TEXT, "ota:kernel2", 11);
	if (setjmp(hung_jb))
		return NULL;
	return spl_ota_load_kernel(&mmc);
}

static int same_args(const char *got, const char *want)
{
#ifdef OCFS_ARGS_AS_TEXT
	return got && !strcmp(got, want);
#else
	return got == want;
#endif
}

/* Reads only of the ota sector and the two kernel slots, never of U-Boot
 * proper (sector 82) or anything else; always device 0. */
static void check_sectors(void)
{
	int i;

	CHECK(!bad_dev);
	for (i = 0; i < nev; i++)
		if (evs[i].kind == 'R')
			CHECK(evs[i].start == SEC_OTA || evs[i].start == SEC_KERNEL ||
			      evs[i].start == SEC_KERNEL2);
}

/* the ota sector read, as the first event: 1 sector to the text base */
static int check_ota_read(void)
{
	CHECK(nev >= 1 && evs[0].kind == 'R');
	CHECK_HEX(evs[0].start, SEC_OTA);
	CHECK_HEX(evs[0].count, 1);
	CHECK(evs[0].buf == TEXT);
	return 1;
}

/* A whole boot of slot 1 or 2: [ota read], header read, parse, image read,
 * flush, nothing else; the slot's command line returned; nothing printed. */
static void check_boot(const char *what, char *got, int slot, int ota_read)
{
	unsigned long sec = slot == 2 ? SEC_KERNEL2 : SEC_KERNEL;
	unsigned long want_count = (next_size + 511) / 512;
	int k = 0;

	checks++;
	if (!same_args(got, slot == 2 ? ARGS2 : ARGS1)) {
		failures++;
		printf("FAIL %s: not slot %d's command line\n", what, slot);
	}
	CHECK_STR(out, "");
	check_sectors();
	if (ota_read)
		k = check_ota_read();
	CHECK(nev == k + 4);
	if (nev != k + 4) {
		printf("     (%s: %d events)\n", what, nev);
		return;
	}
	CHECK(evs[k].kind == 'R');
	CHECK_HEX(evs[k].start, sec);
	CHECK_HEX(evs[k].count, 1);
	CHECK(evs[k].buf == HEADER);
	CHECK(evs[k + 1].kind == 'P');
	CHECK(evs[k + 1].buf == HEADER);
	CHECK(evs[k + 1].marker == slot);
	CHECK(evs[k + 2].kind == 'R');
	CHECK_HEX(evs[k + 2].start, sec);
	CHECK_HEX(evs[k + 2].count, want_count);
	CHECK(evs[k + 2].buf == (void *)(unsigned long)next_load);
	CHECK(evs[k + 3].kind == 'F');
}

static void check_stop(const char *what, char *got, const char *line, int last_read_start)
{
	checks++;
	if (got) {
		failures++;
		printf("FAIL %s: returned instead of stopping\n", what);
	}
	CHECK_STR(out, line);
	CHECK(nev >= 1 && evs[nev - 1].kind == 'H');
	check_sectors();
	if (last_read_start >= 0) {
		int i, last = -1;

		for (i = 0; i < nev; i++)
			if (evs[i].kind == 'R')
				last = i;
		CHECK(last >= 0 && evs[last].start == (unsigned long)last_read_start);
	}
	{
		int i;

		for (i = 0; i < nev; i++)
			CHECK(evs[i].kind != 'F');
	}
}

static void set_ota(const void *bytes, size_t n, int fill)
{
	memset(ota_sector, fill, sizeof(ota_sector));
	memcpy(ota_sector, bytes, n);
}

int main(void)
{
	static const struct {
		const char *text;
		size_t len;	/* bytes put at the sector's start (the rest: fill) */
		int fill;
		int slot;
	} flags[] = {
		/* the flag, then anything: only the prefix is compared */
		{ "ota:kernel2", 11, 0, 2 },
		{ "ota:kernel2", 11, 0xff, 2 },
		{ "ota:kernel2\n", 12, 0, 2 },
		{ "ota:kernel2 old", 15, 0, 2 },
		/* "ota:kernel20" begins with the flag: second slot (prefix rule) */
		{ "ota:kernel20", 12, 0, 2 },
		/* anything else: first slot */
		{ "", 0, 0, 1 },		/* zeros */
		{ "", 0, 0xff, 1 },		/* erased */
		{ "ota:kernel", 10, 0, 1 },	/* the flag cut short */
		{ "ota:kernel", 10, 0xff, 1 },
		{ "ota:kernel\n", 11, 0, 1 },
		{ "ota:kernel3", 11, 0, 1 },	/* the last byte differs */
		{ "ota:kernel1", 11, 0, 1 },
		{ "ota:kernel", 11, 0, 1 },	/* "ota:kernel" and a NUL */
		{ "OTA:kernel2", 11, 0, 1 },
		{ "ota:Kernel2", 11, 0, 1 },
		{ "ota: kernel2", 12, 0, 1 },
		{ " ota:kernel2", 12, 0, 1 },
		{ "xta:kernel2", 11, 0, 1 },
		{ "kernel2", 7, 0, 1 },
		{ "ota:", 4, 0, 1 },
		{ "ota:kernel", 10, '2' + 1, 1 },
	};
	static const u32 sizes[] = { 64, 511, 512, 513, 1024, 0x300040, 0x400040, 0x80000 };
	unsigned int i;
	char *got;

	/* 1. the flag decides the slot */
	for (i = 0; i < sizeof(flags) / sizeof(flags[0]); i++) {
		reset();
		set_ota(flags[i].text, flags[i].len, flags[i].fill);
		got = run();
		check_boot(flags[i].text, got, flags[i].slot, 1);
	}

	/* 2. no ota partition: first slot, the sector not read */
	reset();
	set_ota("ota:kernel2", 11, 0);
	parts[P_OTA].present = 0;
	got = run();
	check_boot("no ota partition", got, 1, 0);

	/* 3. the ota read fails: first slot, even though the memory where the
	 * sector goes still holds "ota:kernel2" (run() puts it there) */
	reset();
	set_ota("ota:kernel2", 11, 0);
	fail_read = 1;
	got = run();
	check_boot("failed ota read", got, 1, 1);

	/* 4. the chosen kernel partition missing: one line naming it, stop;
	 * no fall-back to the other slot */
	reset();
	parts[P_KERNEL].present = 0;
	got = run();
	check_stop("kernel missing", got, "kernel: cannot load\n", SEC_OTA);
	CHECK(nev == 2);	/* the ota read, the hang */

	reset();
	set_ota("ota:kernel2", 11, 0);
	parts[P_KERNEL2].present = 0;
	got = run();
	check_stop("kernel2 missing", got, "kernel2: cannot load\n", SEC_OTA);
	CHECK(nev == 2);

	/* the other slot missing does not matter */
	reset();
	set_ota("ota:kernel2", 11, 0);
	parts[P_KERNEL].present = 0;
	got = run();
	check_boot("slot 2, kernel missing", got, 2, 1);

	reset();
	parts[P_KERNEL2].present = 0;
	got = run();
	check_boot("slot 1, kernel2 missing", got, 1, 1);

	/* no ota partition and no kernel: the line names "kernel" */
	reset();
	parts[P_OTA].present = 0;
	parts[P_KERNEL].present = 0;
	got = run();
	check_stop("no ota, no kernel", got, "kernel: cannot load\n", -1);
	CHECK(nev == 1);

	/* 5. the load: 1 header sector to text base - 64, then
	 * ceil(size / 512) sectors to load_addr (the header's own sector too) */
	for (i = 0; i < sizeof(sizes) / sizeof(sizes[0]); i++) {
		reset();
		next_size = sizes[i];
		got = run();
		check_boot("sizes, slot 1", got, 1, 1);
		reset();
		set_ota("ota:kernel2", 11, 0);
		next_size = sizes[i];
		got = run();
		check_boot("sizes, slot 2", got, 2, 1);
	}
	/* no uImage magic: spl_parse_image_header takes the data for U-Boot
	 * (512 KiB to the text base); loaded as it says, as today */
	reset();
	next_size = 512 * 1024;
	next_load = (u32)(unsigned long)TEXT;
	got = run();
	check_boot("not a uImage", got, 1, 1);
	CHECK_HEX(evs[3].count, 1024);

	/* 6. read errors of the kernel: one line, stop, no flush, no fall-back
	 * (our reading; the specification allows it) */
	reset();
	fail_read = 2;		/* the header */
	got = run();
	check_stop("kernel header read fails", got, "kernel: cannot load\n", SEC_KERNEL);
	CHECK(nev == 3);	/* ota read, header read, hang: no parse */

	reset();
	set_ota("ota:kernel2", 11, 0);
	fail_read = 3;		/* the image */
	got = run();
	check_stop("kernel2 image read fails", got, "kernel2: cannot load\n", SEC_KERNEL2);
	CHECK(nev == 5);	/* ota, header, parse, image, hang */

	reset();
	parts[P_OTA].present = 0;
	fail_read = 1;		/* no ota partition: the header is the first read */
	got = run();
	check_stop("header read fails, no ota", got, "kernel: cannot load\n", SEC_KERNEL);
	CHECK(nev == 2);

	FINISH("CR10 spl_ota_slot");
}
