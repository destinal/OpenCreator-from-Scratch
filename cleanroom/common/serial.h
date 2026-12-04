/* SPDX-License-Identifier: MIT */
/* Serial port helpers shared by the OCFS board flashers (CR4, CR5). */
#ifndef OCFS_SERIAL_H
#define OCFS_SERIAL_H

#include <stddef.h>
#include <stdint.h>

/* Open TTY raw at BAUD, 8 data bits, PARITY 'N' or 'E', 1 stop bit, no flow control. */
int serial_open(const char *tty, unsigned baud, char parity);
int serial_write(int fd, const void *buf, size_t len);
/* Read up to LEN bytes, waiting at most TIMEOUT_MS for the first; returns the count. */
int serial_read(int fd, void *buf, size_t len, int timeout_ms);
/* Read exactly LEN bytes within TIMEOUT_MS in total; returns 0, or -1 on timeout. */
int serial_read_all(int fd, void *buf, size_t len, int timeout_ms);
void serial_flush_input(int fd);
void serial_drain(int fd);

/* Timeouts scaled by OCFS_TIMEOUT_SCALE (percent, for tests; default 100). */
int scaled_ms(int ms);
long long monotonic_ms(void);
void sleep_ms(int ms);

#endif
