# SPDX-License-Identifier: MIT
# CR8: cmd_pwm and cmd_jpeg_display. Built by build.sh's rootfs stage (Buildroot package
# ocfs-cleanroom) against the target's libjpeg (libjpeg-turbo or libjpeg 9), with CC, CFLAGS
# and LDFLAGS given on the command line; a plain `make` builds for the host (needs libjpeg's
# headers). Installs both into $(DESTDIR)$(BINDIR).
CC ?= cc
CFLAGS ?= -O2
DESTDIR ?=
PREFIX ?= /usr
BINDIR ?= $(PREFIX)/bin
JPEG_LIBS ?= -ljpeg
OCFS_CFLAGS = -Wall -Wextra

all: cmd_pwm cmd_jpeg_display

cmd_pwm: cmd_pwm.c
	$(CC) $(CFLAGS) $(OCFS_CFLAGS) $(LDFLAGS) -o $@ cmd_pwm.c

cmd_jpeg_display: cmd_jpeg_display.c
	$(CC) $(CFLAGS) $(OCFS_CFLAGS) $(LDFLAGS) -o $@ cmd_jpeg_display.c $(JPEG_LIBS)

install: all
	install -d $(DESTDIR)$(BINDIR)
	install -m 0755 cmd_pwm $(DESTDIR)$(BINDIR)/cmd_pwm
	install -m 0755 cmd_jpeg_display $(DESTDIR)$(BINDIR)/cmd_jpeg_display

test:
	python3 -m unittest discover -s host-tests

clean:
	rm -f cmd_pwm cmd_jpeg_display

.PHONY: all install test clean
