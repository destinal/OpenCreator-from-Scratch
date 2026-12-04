// SPDX-License-Identifier: MIT
/* Serial port helpers shared by the OCFS board flashers (see serial.h). */
#include "serial.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdlib.h>
#include <string.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

static speed_t speed_of(unsigned baud)
{
	switch (baud) {
	case 9600: return B9600;
	case 19200: return B19200;
	case 38400: return B38400;
	case 57600: return B57600;
	case 115200: return B115200;
	case 230400: return B230400;
	case 460800: return B460800;
	case 921600: return B921600;
	default: return 0;
	}
}

int serial_open(const char *tty, unsigned baud, char parity)
{
	speed_t sp = speed_of(baud);
	if (!sp) {
		errno = EINVAL;
		return -1;
	}
	int fd = open(tty, O_RDWR | O_NOCTTY | O_NONBLOCK);
	if (fd < 0)
		return -1;
	struct termios t;
	if (tcgetattr(fd, &t) < 0) {
		close(fd);
		return -1;
	}
	cfmakeraw(&t);
	t.c_cflag &= ~(CSIZE | PARENB | PARODD | CSTOPB | CRTSCTS);
	t.c_cflag |= CS8 | CLOCAL | CREAD;
	if (parity == 'E')
		t.c_cflag |= PARENB;
	t.c_iflag &= ~(IXON | IXOFF | IXANY | INPCK);
	t.c_cc[VMIN] = 0;
	t.c_cc[VTIME] = 0;
	cfsetispeed(&t, sp);
	cfsetospeed(&t, sp);
	if (tcsetattr(fd, TCSANOW, &t) < 0) {
		close(fd);
		return -1;
	}
	tcflush(fd, TCIOFLUSH);
	return fd;
}

int serial_write(int fd, const void *buf, size_t len)
{
	const uint8_t *p = buf;
	while (len) {
		ssize_t n = write(fd, p, len);
		if (n < 0) {
			if (errno == EINTR)
				continue;
			if (errno == EAGAIN) {
				struct pollfd pf = {.fd = fd, .events = POLLOUT};
				poll(&pf, 1, 100);
				continue;
			}
			return -1;
		}
		p += n;
		len -= (size_t)n;
	}
	return 0;
}

int serial_read(int fd, void *buf, size_t len, int timeout_ms)
{
	struct pollfd pf = {.fd = fd, .events = POLLIN};
	int r = poll(&pf, 1, timeout_ms);
	if (r <= 0)
		return 0;
	ssize_t n = read(fd, buf, len);
	return n > 0 ? (int)n : 0;
}

int serial_read_all(int fd, void *buf, size_t len, int timeout_ms)
{
	uint8_t *p = buf;
	long long end = monotonic_ms() + timeout_ms;
	while (len) {
		long long left = end - monotonic_ms();
		if (left <= 0)
			return -1;
		int n = serial_read(fd, p, len, (int)left);
		p += n;
		len -= (size_t)n;
	}
	return 0;
}

void serial_flush_input(int fd)
{
	uint8_t junk[256];
	tcflush(fd, TCIFLUSH);
	while (serial_read(fd, junk, sizeof(junk), 0) > 0)
		;
}

void serial_drain(int fd) { tcdrain(fd); }

int scaled_ms(int ms)
{
	const char *s = getenv("OCFS_TIMEOUT_SCALE");
	int pct = s ? atoi(s) : 100;
	if (pct <= 0 || pct > 100)
		pct = 100;
	long long v = (long long)ms * pct / 100;
	return v < 1 ? 1 : (int)v;
}

long long monotonic_ms(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (long long)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

void sleep_ms(int ms)
{
	struct timespec t = {.tv_sec = ms / 1000, .tv_nsec = (long)(ms % 1000) * 1000000};
	while (nanosleep(&t, &t) < 0 && errno == EINTR)
		;
}
