// SPDX-License-Identifier: MIT
/*
 * IAPCommand: flash the Creator 5's eBoard, heaterBoard or levelBoard through the boot stage
 * resident in each chip. OCFS clean-room part CR4 (cleanroom/CR4-iap.md).
 *
 *   IAPCommand [-verbose] HEXFILE TTY [BAUD]          (BAUD default 115200; 8E1)
 *
 * UNVERIFIED: the wire format below is the dirty room's expectation and the owner's
 * decision (cleanroom/QUESTIONS.md Q4), not yet a recorded exchange with a board:
 * XMODEM-1K. The board sends 'C'; each frame is STX, block number (from 1, mod 256), its
 * complement, 1024 bytes, CRC-16/XMODEM (poly 0x1021, init 0) high byte first. The payload is
 * the HEX file's image from its lowest address, the last frame padded with 0xFF. ACK takes
 * the next frame, NAK (or 'C') repeats it, up to 10 times; CAN aborts. EOT ends the transfer.
 * The program never sends 'A' (that would release the board into its application).
 *
 * Prints a line with "STM32Write: success" and exits 0 once the board acknowledged every
 * frame and the EOT; otherwise prints the reason, exits 1, and prints none of the strings the
 * callers look for. Gives up within 60 s when the board does not answer.
 */
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ihex.h"
#include "serial.h"

#define SOH_1K 0x02 /* STX */
#define EOT 0x04
#define ACK 0x06
#define NAK 0x15
#define CAN 0x18
#define CRC_REQ 'C'
#define FRAME 1024
#define RETRIES 10
#define WAIT_C_MS 30000   /* for the board's first 'C' */
#define REPLY_MS 5000     /* for the answer to one frame */
#define STALL_MS 20000    /* no progress at all for this long: give up */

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

static int wait_for_c(int fd)
{
	long long end = monotonic_ms() + scaled_ms(WAIT_C_MS);
	uint8_t buf[64];
	for (;;) {
		long long left = end - monotonic_ms();
		if (left <= 0)
			return -1;
		int n = serial_read(fd, buf, sizeof(buf), (int)left);
		for (int i = 0; i < n; i++) {
			if (buf[i] == CRC_REQ)
				return 0;
			if (verbose)
				msg("board says 0x%02x ('%c')", buf[i], buf[i] >= 32 && buf[i] < 127 ? buf[i] : '.');
		}
	}
}

/*
 * The board's answer to what we just sent: ACK, NAK, CAN, or -1 for none in time. Before the
 * first frame is acknowledged, a repeated 'C' means the board did not take it: a NAK.
 */
static int first_frame = 1;

static int reply(int fd)
{
	uint8_t b;
	long long end = monotonic_ms() + scaled_ms(REPLY_MS);
	for (;;) {
		long long left = end - monotonic_ms();
		if (left <= 0)
			return -1;
		if (serial_read(fd, &b, 1, (int)left) != 1)
			continue;
		if (b == ACK || b == NAK || b == CAN)
			return b;
		if (b == CRC_REQ && first_frame)
			return NAK; /* the board is still asking: send again */
		/* anything else is noise: keep waiting */
	}
}

static void cancel(int fd)
{
	uint8_t c[3] = {CAN, CAN, CAN};
	serial_write(fd, c, sizeof(c));
	serial_drain(fd);
}

static int send_and_wait(int fd, const uint8_t *buf, size_t len, const char *what, long long *progress)
{
	for (int t = 0; t <= RETRIES; t++) {
		if (monotonic_ms() - *progress > scaled_ms(STALL_MS)) {
			msg("no answer from the board for %d s (%s)", STALL_MS / 1000, what);
			return -1;
		}
		if (serial_write(fd, buf, len) < 0) {
			msg("write error: %s", strerror(errno));
			return -1;
		}
		int r = reply(fd);
		if (r == ACK) {
			first_frame = 0;
			*progress = monotonic_ms();
			return 0;
		}
		if (r == CAN) {
			msg("the board cancelled the transfer (%s)", what);
			return -2;
		}
		if (verbose)
			msg("%s: %s, sending again", what, r == NAK ? "NAK" : "no answer");
	}
	msg("%s: no ACK after %d tries", what, RETRIES + 1);
	return -1;
}

static void usage(void)
{
	fprintf(stderr, "usage: IAPCommand [-verbose] HEXFILE TTY [BAUD]\n");
	exit(2);
}

int main(int argc, char **argv)
{
	const char *args[3] = {NULL, NULL, "115200"};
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
	if (nargs < 2)
		usage();
	char *endp;
	unsigned long baud = strtoul(args[2], &endp, 10);
	if (*endp || !baud)
		usage();
	setvbuf(stdout, NULL, _IOLBF, 0);

	struct ihex_image img;
	char err[256];
	if (ihex_load(args[0], &img, err, sizeof(err)) < 0) {
		msg("refused: %s", err);
		return 1;
	}
	unsigned frames = (img.size + FRAME - 1) / FRAME;
	msg("%s: %u bytes at 0x%08x, %u frames", args[0], img.size, img.base, frames);

	int fd = serial_open(args[1], (unsigned)baud, 'E');
	if (fd < 0) {
		msg("cannot open %s: %s", args[1], strerror(errno));
		ihex_free(&img);
		return 1;
	}
	msg("waiting for the board's boot stage on %s", args[1]);
	if (wait_for_c(fd) < 0) {
		msg("no transfer request from the board within %d s", WAIT_C_MS / 1000);
		ihex_free(&img);
		return 1;
	}

	uint8_t frame[3 + FRAME + 2];
	long long progress = monotonic_ms();
	int rc = 0;
	for (unsigned i = 0; i < frames && rc == 0; i++) {
		uint32_t off = i * FRAME;
		uint32_t n = img.size - off < FRAME ? img.size - off : FRAME;
		frame[0] = SOH_1K;
		frame[1] = (uint8_t)(i + 1);
		frame[2] = (uint8_t)~(i + 1);
		memset(frame + 3, 0xFF, FRAME);
		memcpy(frame + 3, img.data + off, n);
		uint16_t crc = crc16_xmodem(frame + 3, FRAME);
		frame[3 + FRAME] = (uint8_t)(crc >> 8);
		frame[4 + FRAME] = (uint8_t)crc;
		char what[32];
		snprintf(what, sizeof(what), "frame %u of %u", i + 1, frames);
		rc = send_and_wait(fd, frame, sizeof(frame), what, &progress);
		if (verbose && rc == 0)
			msg("%s sent", what);
	}
	if (rc == 0) {
		uint8_t e = EOT;
		rc = send_and_wait(fd, &e, 1, "end of transfer", &progress);
	}
	ihex_free(&img);
	if (rc != 0) {
		if (rc == -1)
			cancel(fd);
		msg("flashing failed; the board stays in its boot stage");
		return 1;
	}
	msg("STM32Write: success (%u frames)", frames);
	return 0;
}
