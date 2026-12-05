// SPDX-License-Identifier: MIT
/*
 * ISPCommand: flash the Creator 5's mainboard (GD32H737) through its ROM bootloader, which
 * speaks ST's USART bootloader protocol (ST application note AN3155). OCFS clean-room part
 * CR5 (cleanroom/CR5-isp.md with amendment A1, and the owner's decision of 2026-12-04 in
 * cleanroom/QUESTIONS.md Q7: the pins as the original drives them).
 *
 *   ISPCommand [-verbose] HEXFILE [TTY [BAUD]]      (defaults /dev/ttyS2 115200)
 *
 * BOOT0 is Linux GPIO 50, reset GPIO 49 (sysfs; OCFS_GPIO_SYSFS overrides /sys/class/gpio
 * for tests). Prints a line with "finished successfully" and exits 0 after the image was
 * written and read back; otherwise prints the reason and exits non-zero.
 *
 * The pins (A1). Into the bootloader, at the start of each of up to 3 attempts (1 s
 * between them): BOOT0 high, 500 ms, reset low, 500 ms, reset high, 500 ms, then 0x7F.
 * Out of it, after a success AND after a failure: BOOT0 low, 500 ms, reset low, 500 ms,
 * reset high, 500 ms; then both GPIOs are unexported (the pins keep their levels). So after
 * a failure the chip is restarted into whatever its flash then holds, and the message says
 * that it may be erased or partly written. A HEX file that is refused, or a port that cannot
 * be opened, ends the run before any pin is touched.
 */
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "ihex.h"
#include "serial.h"

#define GPIO_BOOT0 50
#define GPIO_RESET 49
#define ACK 0x79
#define NACK 0x1F
#define ATTEMPTS 3
#define STEP_MS 500        /* each step of the pin sequences is held this long */
#define BETWEEN_MS 1000    /* between attempts */
#define BLOCK 256

static int verbose;
static int fd = -1;
static const char *gpio_root = "/sys/class/gpio";

static void vlog(const char *fmt, ...)
{
	if (!verbose)
		return;
	va_list ap;
	va_start(ap, fmt);
	fputs("ISPCommand: ", stdout);
	vprintf(fmt, ap);
	fputc('\n', stdout);
	va_end(ap);
}

static void msg(const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	fputs("ISPCommand: ", stdout);
	vprintf(fmt, ap);
	fputc('\n', stdout);
	fflush(stdout);
	va_end(ap);
}

/* ---- GPIO through sysfs ---- */
static int write_file(const char *path, const char *text)
{
	FILE *f = fopen(path, "w");
	if (!f)
		return -1;
	int ok = fputs(text, f) >= 0;
	return (fclose(f) == 0 && ok) ? 0 : -1;
}

static int gpio_set(int n, int value)
{
	char path[256], num[16];
	struct stat st;
	snprintf(path, sizeof(path), "%s/gpio%d", gpio_root, n);
	if (stat(path, &st) < 0) {
		snprintf(num, sizeof(num), "%d\n", n);
		snprintf(path, sizeof(path), "%s/export", gpio_root);
		write_file(path, num);
		snprintf(path, sizeof(path), "%s/gpio%d", gpio_root, n);
		for (int i = 0; i < 20 && stat(path, &st) < 0; i++)
			sleep_ms(10);
	}
	snprintf(path, sizeof(path), "%s/gpio%d/direction", gpio_root, n);
	/* "high"/"low" set the direction and level at once, without a glitch */
	if (write_file(path, value ? "high" : "low") < 0) {
		msg("cannot drive GPIO %d (%s)", n, strerror(errno));
		return -1;
	}
	snprintf(path, sizeof(path), "%s/gpio%d/value", gpio_root, n);
	return write_file(path, value ? "1" : "0");
}

static void gpio_unexport(int n)
{
	char path[256], num[16];
	struct stat st;
	snprintf(path, sizeof(path), "%s/gpio%d", gpio_root, n);
	if (stat(path, &st) < 0)
		return;
	snprintf(num, sizeof(num), "%d\n", n);
	snprintf(path, sizeof(path), "%s/unexport", gpio_root);
	if (write_file(path, num) < 0)
		msg("cannot unexport GPIO %d (%s)", n, strerror(errno));
}

/* BOOT0 to the level given, then a reset pulse; every step held STEP_MS. */
static int reset_chip(int boot0)
{
	int rc = gpio_set(GPIO_BOOT0, boot0);
	sleep_ms(STEP_MS);
	if (gpio_set(GPIO_RESET, 0) < 0)
		rc = -1;
	sleep_ms(STEP_MS);
	if (gpio_set(GPIO_RESET, 1) < 0)
		rc = -1;
	sleep_ms(STEP_MS);
	return rc;
}

/* ---- AN3155 ---- */
static int get_byte(int timeout_ms)
{
	uint8_t b;
	return serial_read_all(fd, &b, 1, scaled_ms(timeout_ms)) == 0 ? b : -1;
}

static int wait_ack(int timeout_ms)
{
	int b = get_byte(timeout_ms);
	if (b == ACK)
		return 0;
	vlog(b < 0 ? "no answer" : "answer 0x%02x instead of ACK", b);
	return -1;
}

static int send(const uint8_t *b, size_t n) { return serial_write(fd, b, n); }

static int command(uint8_t cmd)
{
	uint8_t b[2] = {cmd, (uint8_t)~cmd};
	return (send(b, 2) == 0 && wait_ack(1000) == 0) ? 0 : -1;
}

static int send_address(uint32_t a)
{
	uint8_t b[5] = {(uint8_t)(a >> 24), (uint8_t)(a >> 16), (uint8_t)(a >> 8), (uint8_t)a, 0};
	b[4] = b[0] ^ b[1] ^ b[2] ^ b[3];
	return (send(b, 5) == 0 && wait_ack(1000) == 0) ? 0 : -1;
}

static int sync_bootloader(void)
{
	for (int i = 0; i < 2; i++) {
		uint8_t s = 0x7F;
		serial_flush_input(fd);
		send(&s, 1);
		int b = get_byte(1000);
		if (b == ACK)
			return 0;
		if (b == NACK) /* already synchronised from an earlier 0x7F */
			return 0;
	}
	return -1;
}

static int erase_cmd; /* 0x43 or 0x44, from Get */

static int cmd_get(void)
{
	uint8_t buf[64];
	if (command(0x00) < 0)
		return -1;
	int n = get_byte(1000);
	if (n < 0 || n + 1 > (int)sizeof(buf) || serial_read_all(fd, buf, (size_t)n + 1, scaled_ms(1000)) < 0)
		return -1;
	if (wait_ack(1000) < 0)
		return -1;
	erase_cmd = 0;
	for (int i = 1; i <= n; i++) {
		if (buf[i] == 0x44)
			erase_cmd = 0x44;
		else if (buf[i] == 0x43 && !erase_cmd)
			erase_cmd = 0x43;
	}
	vlog("bootloader version %d.%d, erase command 0x%02x", buf[0] >> 4, buf[0] & 15, erase_cmd);
	return erase_cmd ? 0 : -1;
}

static int cmd_get_version(void)
{
	uint8_t b[3];
	if (command(0x01) < 0 || serial_read_all(fd, b, 3, scaled_ms(1000)) < 0 || wait_ack(1000) < 0)
		return -1;
	return 0;
}

static int cmd_get_id(void)
{
	uint8_t b[8];
	if (command(0x02) < 0)
		return -1;
	int n = get_byte(1000);
	if (n < 0 || n + 1 > (int)sizeof(b) || serial_read_all(fd, b, (size_t)n + 1, scaled_ms(1000)) < 0)
		return -1;
	if (wait_ack(1000) < 0)
		return -1;
	vlog("product id 0x%02x%02x", b[0], n >= 1 ? b[1] : 0);
	return 0;
}

static int cmd_mass_erase(void)
{
	if (command((uint8_t)erase_cmd) < 0)
		return -1;
	if (erase_cmd == 0x44) {
		uint8_t b[3] = {0xFF, 0xFF, 0x00};
		send(b, 3);
	} else {
		uint8_t b[2] = {0xFF, 0x00};
		send(b, 2);
	}
	return wait_ack(120000); /* a whole-chip erase takes a while */
}

static int cmd_write(uint32_t addr, const uint8_t *data, size_t n)
{
	uint8_t frame[BLOCK + 2];
	if (command(0x31) < 0 || send_address(addr) < 0)
		return -1;
	frame[0] = (uint8_t)(n - 1);
	uint8_t x = frame[0];
	for (size_t i = 0; i < n; i++) {
		frame[1 + i] = data[i];
		x ^= data[i];
	}
	frame[1 + n] = x;
	if (send(frame, n + 2) < 0)
		return -1;
	return wait_ack(2000);
}

static int cmd_read(uint32_t addr, uint8_t *data, size_t n)
{
	if (command(0x11) < 0 || send_address(addr) < 0)
		return -1;
	uint8_t b[2] = {(uint8_t)(n - 1), (uint8_t)~(n - 1)};
	if (send(b, 2) < 0 || wait_ack(1000) < 0)
		return -1;
	return serial_read_all(fd, data, n, scaled_ms(2000));
}

static int blank(const uint8_t *p, size_t n)
{
	for (size_t i = 0; i < n; i++)
		if (p[i] != 0xFF)
			return 0;
	return 1;
}

/* One attempt: 0 done, -1 failed (reason printed). */
static int attempt(const struct ihex_image *img)
{
	if (reset_chip(1) < 0)
		return -1;
	if (sync_bootloader() < 0) {
		msg("no answer from the bootloader");
		return -1;
	}
	if (cmd_get() < 0 || cmd_get_version() < 0 || cmd_get_id() < 0) {
		msg("the bootloader did not answer Get/Get Version/Get ID");
		return -1;
	}
	msg("erasing");
	if (cmd_mass_erase() < 0) {
		msg("erase failed");
		return -1;
	}
	/* blocks on the image's own 256-byte grid; padding to a multiple of 4 with 0xFF */
	uint32_t start = img->base & ~3u;
	uint32_t end = img->base + img->size;
	uint8_t buf[BLOCK], back[BLOCK];
	msg("writing %u bytes at 0x%08x", img->size, img->base);
	for (uint32_t a = start; a < end; a += BLOCK) {
		size_t n = end - a < BLOCK ? end - a : BLOCK;
		n = (n + 3) & ~(size_t)3;
		memset(buf, 0xFF, sizeof(buf));
		for (size_t i = 0; i < n; i++)
			if (a + i >= img->base && a + i < end)
				buf[i] = img->data[a + i - img->base];
		if (blank(buf, n))
			continue; /* erased already */
		if (cmd_write(a, buf, n) < 0) {
			msg("write failed at 0x%08x", a);
			return -1;
		}
	}
	msg("verifying");
	for (uint32_t a = start; a < end; a += BLOCK) {
		size_t n = end - a < BLOCK ? end - a : BLOCK;
		n = (n + 3) & ~(size_t)3;
		memset(buf, 0xFF, sizeof(buf));
		for (size_t i = 0; i < n; i++)
			if (a + i >= img->base && a + i < end)
				buf[i] = img->data[a + i - img->base];
		if (blank(buf, n))
			continue;
		if (cmd_read(a, back, n) < 0) {
			msg("read back failed at 0x%08x", a);
			return -1;
		}
		for (size_t i = 0; i < n; i++)
			if (back[i] != buf[i]) {
				msg("verify failed at 0x%08x", a + (uint32_t)i);
				return -1;
			}
	}
	return 0;
}

static void usage(void)
{
	fprintf(stderr, "usage: ISPCommand [-verbose] HEXFILE [TTY [BAUD]]\n");
	exit(2);
}

int main(int argc, char **argv)
{
	const char *args[3] = {NULL, "/dev/ttyS2", "115200"};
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
	if (getenv("OCFS_GPIO_SYSFS"))
		gpio_root = getenv("OCFS_GPIO_SYSFS");
	setvbuf(stdout, NULL, _IOLBF, 0);

	/* the file is read and checked before the chip is touched */
	struct ihex_image img;
	char err[256];
	if (ihex_load(args[0], &img, err, sizeof(err)) < 0) {
		msg("refused: %s", err);
		return 1;
	}
	msg("%s: %u bytes at 0x%08x", args[0], img.size, img.base);

	fd = serial_open(args[1], (unsigned)baud, 'E');
	if (fd < 0) {
		msg("cannot open %s: %s", args[1], strerror(errno));
		return 1;
	}
	int done = 0;
	for (int i = 1; i <= ATTEMPTS && !done; i++) {
		if (i > 1) {
			sleep_ms(BETWEEN_MS);
			msg("attempt %d of %d", i, ATTEMPTS);
		}
		done = attempt(&img) == 0;
	}
	ihex_free(&img);
	close(fd);
	/* out of the bootloader, as the original does after a success and after a failure:
	 * BOOT0 low and a reset start what the flash holds; then the GPIOs are given back */
	int started = reset_chip(0) == 0;
	gpio_unexport(GPIO_RESET);
	gpio_unexport(GPIO_BOOT0);
	if (done) {
		if (!started)
			msg("written and verified, but the reset into the firmware failed");
		msg("finished successfully");
		return 0;
	}
	msg("failed after %d attempts; the chip was reset with BOOT0 low and may be erased or "
	    "partly written: flash it again", ATTEMPTS);
	return 1;
}
