// SPDX-License-Identifier: MIT
/* Intel HEX reader shared by the OCFS board flashers (see ihex.h). */
#include "ihex.h"

#include <ctype.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct rec {
	uint32_t addr;
	uint32_t len;
	uint8_t bytes[255];
};

static int fail(char *err, size_t errlen, const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(err, errlen, fmt, ap);
	va_end(ap);
	return -1;
}

static int hexval(int c)
{
	if (c >= '0' && c <= '9')
		return c - '0';
	c = tolower(c);
	if (c >= 'a' && c <= 'f')
		return c - 'a' + 10;
	return -1;
}

static int byte_at(const char *s, size_t i)
{
	int h = hexval((unsigned char)s[2 * i]), l = hexval((unsigned char)s[2 * i + 1]);
	return (h < 0 || l < 0) ? -1 : (h << 4 | l);
}

int ihex_load(const char *path, struct ihex_image *img, char *err, size_t errlen)
{
	memset(img, 0, sizeof(*img));
	FILE *f = fopen(path, "r");
	if (!f)
		return fail(err, errlen, "%s: cannot open", path);

	struct rec *recs = NULL;
	size_t nrec = 0, cap = 0;
	uint32_t upper = 0, lo = UINT32_MAX, hi = 0, first = 0;
	int ended = 0, rc = -1;
	char line[1024];
	unsigned lineno = 0;

	while (fgets(line, sizeof(line), f)) {
		lineno++;
		size_t n = strlen(line);
		while (n && (line[n - 1] == '\n' || line[n - 1] == '\r' || line[n - 1] == ' ' || line[n - 1] == '\t'))
			line[--n] = 0;
		if (n == 0)
			continue;
		if (ended) {
			fail(err, errlen, "%s:%u: data after the end record", path, lineno);
			goto out;
		}
		if (line[0] != ':' || n < 11 || (n - 1) % 2) {
			fail(err, errlen, "%s:%u: not an Intel HEX record", path, lineno);
			goto out;
		}
		const char *s = line + 1;
		size_t nbytes = (n - 1) / 2;
		uint8_t b[260];
		if (nbytes > sizeof(b)) {
			fail(err, errlen, "%s:%u: record too long", path, lineno);
			goto out;
		}
		unsigned sum = 0;
		for (size_t i = 0; i < nbytes; i++) {
			int v = byte_at(s, i);
			if (v < 0) {
				fail(err, errlen, "%s:%u: bad hex digit", path, lineno);
				goto out;
			}
			b[i] = (uint8_t)v;
			sum += (unsigned)v;
		}
		unsigned len = b[0];
		if (nbytes != len + 5u) {
			fail(err, errlen, "%s:%u: length does not match the record", path, lineno);
			goto out;
		}
		if (sum & 0xff) {
			fail(err, errlen, "%s:%u: bad checksum", path, lineno);
			goto out;
		}
		uint32_t off = (uint32_t)b[1] << 8 | b[2];
		switch (b[3]) {
		case 0x00: {
			if (len == 0)
				break;
			uint64_t a = (uint64_t)upper + off;
			if (a + len > 0x100000000ull) {
				fail(err, errlen, "%s:%u: data beyond 4 GiB", path, lineno);
				goto out;
			}
			if (nrec == cap) {
				cap = cap ? cap * 2 : 256;
				struct rec *r = realloc(recs, cap * sizeof(*recs));
				if (!r) {
					fail(err, errlen, "out of memory");
					goto out;
				}
				recs = r;
			}
			if (nrec == 0)
				first = (uint32_t)a;
			recs[nrec].addr = (uint32_t)a;
			recs[nrec].len = len;
			memcpy(recs[nrec].bytes, b + 4, len);
			nrec++;
			if (a < lo)
				lo = (uint32_t)a;
			if (a + len > hi)
				hi = (uint32_t)(a + len);
			break;
		}
		case 0x01:
			ended = 1;
			break;
		case 0x02:
			if (len != 2) {
				fail(err, errlen, "%s:%u: bad segment address record", path, lineno);
				goto out;
			}
			upper = ((uint32_t)b[4] << 8 | b[5]) << 4;
			break;
		case 0x04:
			if (len != 2) {
				fail(err, errlen, "%s:%u: bad linear address record", path, lineno);
				goto out;
			}
			upper = ((uint32_t)b[4] << 8 | b[5]) << 16;
			break;
		case 0x03:
		case 0x05:
			break;
		default:
			fail(err, errlen, "%s:%u: unknown record type %02x", path, lineno, b[3]);
			goto out;
		}
	}
	if (ferror(f)) {
		fail(err, errlen, "%s: read error", path);
		goto out;
	}
	if (!ended) {
		fail(err, errlen, "%s: no end record (file cut short?)", path);
		goto out;
	}
	if (nrec == 0) {
		fail(err, errlen, "%s: no data", path);
		goto out;
	}
	if (hi - lo > IHEX_MAX_IMAGE) {
		fail(err, errlen, "%s: data spans more than 16 MiB", path);
		goto out;
	}
	img->base = lo;
	img->first = first;
	img->size = hi - lo;
	img->data = malloc(img->size);
	img->used = calloc(img->size, 1);
	if (!img->data || !img->used) {
		fail(err, errlen, "out of memory");
		ihex_free(img);
		goto out;
	}
	memset(img->data, 0xff, img->size);
	for (size_t i = 0; i < nrec; i++) {
		uint32_t o = recs[i].addr - lo;
		for (uint32_t k = 0; k < recs[i].len; k++) {
			if (img->used[o + k] && img->data[o + k] != recs[i].bytes[k]) {
				fail(err, errlen, "%s: two different values for address 0x%08x", path,
				     recs[i].addr + k);
				ihex_free(img);
				goto out;
			}
			img->data[o + k] = recs[i].bytes[k];
			img->used[o + k] = 1;
		}
	}
	rc = 0;
out:
	free(recs);
	fclose(f);
	return rc;
}

void ihex_free(struct ihex_image *img)
{
	free(img->data);
	free(img->used);
	img->data = img->used = NULL;
	img->size = 0;
}
