// SPDX-License-Identifier: MIT
/*
 * IAPCommand: flash the Creator 5's eBoard, heaterBoard or levelBoard through the boot stage
 * resident in each chip. OCFS clean-room part CR4 (cleanroom/CR4-iap.md, amendments A1, A2).
 *
 *   IAPCommand [-verbose] HEXFILE [TTY [BAUD]]       (defaults /dev/ttyS5, 115200; 8N1)
 *
 * Session (A1): wait 1 s; show what the board sends (its banner) until it pauses; send 'C'
 * and expect 0x06 (0x07: the board declines, exit 0 without a success string), 4 attempts;
 * then one 1030-byte frame per 1 KiB block: 0x01, block number (low 8 bits), valid length
 * (16 bits, little-endian), 1024 data bytes padded with 0xFF, CRC-16/XMODEM of the 1024 bytes
 * (little-endian). 0x06 takes the next frame; anything else or nothing sends it again, up to
 * 3 waits. Then "sendFileSuccessful", EOT, and "STM32Write: success" if the board answers
 * 0x06. Exit 0 once every frame was acknowledged. No GPIO; never sends 'A'.
 *
 * The image (A2) is the address range from the file's first data record to the end of its
 * highest data; every byte no record wrote is 0xFF, so a gap in the file is sent as 0xFF and
 * the bytes after it land where they belong (the frames carry no address). The HEX file is
 * checked before the port is opened. Refused: a bad record, a file without data, a data record
 * below the first data record's address, an image longer than 512 KiB.
 */
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ihex.h"
#include "serial.h"

#define FRAME_START 0x01
#define EOT 0x04
#define ACK 0x06
#define DECLINE 0x07
#define CONNECT 'C'
#define BLOCK 1024
#define FRAME (4 + BLOCK + 2)
#define CONNECT_TRIES 4
#define FRAME_WAITS 3
#define REPLY_MS 5000
#define MAX_IMAGE (512u << 10) /* more than any of the three chips holds */

static int verbose;

static void msg(const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	fputs("IAPCommand: ", stdout);
	vprintf(fmt, ap);
	fputc('\n', stdout);
	fflush(stdout);
	va_end(ap);
}

static uint16_t crc16_xmodem(const uint8_t *p, size_t n)
{
	uint16_t crc = 0;
	while (n--) {
		crc ^= (uint16_t)(*p++) << 8;
		for (int i = 0; i < 8; i++)
			crc = (crc & 0x8000) ? (uint16_t)(crc << 1 ^ 0x1021) : (uint16_t)(crc << 1);
	}
	return crc;
}

/* Show the board's banner: up to 3 s for the first byte, then until 20 ms of silence. */
static void drain(int fd)
{
	uint8_t buf[256];
	int n = serial_read(fd, buf, sizeof(buf), scaled_ms(3000));
	if (n <= 0)
		return;
	fputs("IAPCommand: board: ", stdout);
	do {
		for (int i = 0; i < n; i++) {
			uint8_t c = buf[i];
			if (c >= 32 && c < 127)
				putchar(c);
			else if (c != '\r' && c != '\n')
				printf("<%02x>", c);
		}
		n = serial_read(fd, buf, sizeof(buf), 20);
	} while (n > 0);
	putchar('\n');
	fflush(stdout);
}

/* One byte from the board within REPLY_MS, or -1. */
static int reply(int fd)
{
	uint8_t b;
	return serial_read_all(fd, &b, 1, scaled_ms(REPLY_MS)) == 0 ? b : -1;
}

static void usage(void)
{
	fprintf(stderr, "usage: IAPCommand [-verbose] HEXFILE [TTY [BAUD]]\n");
	exit(2);
}

int main(int argc, char **argv)
{
	const char *args[3] = {NULL, "/dev/ttyS5", "115200"};
	int nargs = 0;
	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "-verbose") || !strcmp(argv[i], "--verbose"))
			verbose = 1;
		else if (!strcmp(argv[i], "-h") || !strcmp(argv[i], "--help"))
			usage();
		else if (nargs < 3)
			args[nargs++] = argv[i];
		else
			usage();
	}
	if (nargs < 1)
		usage();
	char *endp;
	unsigned long baud = strtoul(args[2], &endp, 10);
	if (*endp || !baud)
		usage();
	setvbuf(stdout, NULL, _IOLBF, 0);

	/* the file, checked before the port is touched */
	struct ihex_image img;
	char err[256];
	if (ihex_load(args[0], &img, err, sizeof(err)) < 0) {
		msg("refused: %s", err);
		return 1;
	}
	if (img.base < img.first) {
		msg("refused: %s has data at 0x%08x, below its first data record (0x%08x)",
		    args[0], img.base, img.first);
		ihex_free(&img);
		return 1;
	}
	if (img.size > MAX_IMAGE) {
		msg("refused: %s holds %u bytes from 0x%08x; the longest image is %u",
		    args[0], img.size, img.base, MAX_IMAGE);
		ihex_free(&img);
		return 1;
	}
	uint32_t unwritten = 0;
	for (uint32_t i = 0; i < img.size; i++)
		unwritten += !img.used[i];
	unsigned frames = (img.size + BLOCK - 1) / BLOCK;
	msg("%s: %u bytes from 0x%08x, %u frames", args[0], img.size, img.base, frames);
	if (unwritten)
		msg("%u bytes inside the image have no record: sent as 0xFF", unwritten);

	int fd = serial_open(args[1], (unsigned)baud, 'N');
	if (fd < 0) {
		msg("cannot open %s: %s", args[1], strerror(errno));
		ihex_free(&img);
		return 1;
	}
	sleep_ms(scaled_ms(1000));
	drain(fd);

	/* connect */
	int r = -1;
	for (int t = 1; t <= CONNECT_TRIES; t++) {
		uint8_t c = CONNECT;
		serial_flush_input(fd);
		serial_write(fd, &c, 1);
		r = reply(fd);
		if (r == ACK || r == DECLINE)
			break;
		if (verbose)
			msg(r < 0 ? "connect %d: no answer" : "connect %d: answer 0x%02x", t, r);
	}
	if (r == DECLINE) {
		msg("the board declined the upload; nothing written");
		ihex_free(&img);
		return 0;
	}
	if (r != ACK) {
		msg("the board did not answer (%d tries)", CONNECT_TRIES);
		ihex_free(&img);
		return 1;
	}

	/* frames */
	uint8_t frame[FRAME];
	for (unsigned i = 0; i < frames; i++) {
		uint32_t off = i * BLOCK;
		uint32_t n = img.size - off < BLOCK ? img.size - off : BLOCK;
		frame[0] = FRAME_START;
		frame[1] = (uint8_t)i;
		frame[2] = (uint8_t)n;
		frame[3] = (uint8_t)(n >> 8);
		memset(frame + 4, 0xFF, BLOCK);
		memcpy(frame + 4, img.data + off, n);
		uint16_t crc = crc16_xmodem(frame + 4, BLOCK);
		frame[4 + BLOCK] = (uint8_t)crc;
		frame[5 + BLOCK] = (uint8_t)(crc >> 8);
		int ok = 0;
		for (int w = 1; w <= FRAME_WAITS && !ok; w++) {
			if (serial_write(fd, frame, sizeof(frame)) < 0) {
				msg("write error: %s", strerror(errno));
				break;
			}
			r = reply(fd);
			ok = r == ACK;
			if (!ok && verbose)
				msg(r < 0 ? "frame %u: no answer" : "frame %u: answer 0x%02x", i, r);
		}
		if (!ok) {
			msg("frame %u of %u not acknowledged; giving up", i + 1, frames);
			ihex_free(&img);
			return 1;
		}
		if (verbose)
			msg("frame %u of %u acknowledged", i + 1, frames);
	}
	ihex_free(&img);

	msg("sendFileSuccessful (%u frames)", frames);
	uint8_t e = EOT;
	serial_write(fd, &e, 1);
	if (reply(fd) == ACK)
		msg("STM32Write: success");
	else
		msg("no answer to the end of transfer (the frames were all acknowledged)");
	return 0;
}
