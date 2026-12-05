# SPDX-License-Identifier: MIT
# CR5 ISPCommand. Built by build.sh's rootfs stage (Buildroot package ocfs-cleanroom), which
# passes CC/CFLAGS/LDFLAGS and the install variables below; a plain `make` builds for the host.
CC ?= cc
CFLAGS ?= -O2
DESTDIR ?=
OCFS_USERSHARE ?= /usr/share/ocfs/seed/usershare
CONTROL = $(OCFS_USERSHARE)/PROGRAM/control/0.0.1
COMMON = ../common
OCFS_CFLAGS = -I$(COMMON) -Wall -Wextra

all: ISPCommand

ISPCommand: ispcommand.c $(COMMON)/ihex.c $(COMMON)/serial.c $(COMMON)/ihex.h $(COMMON)/serial.h
	$(CC) $(CFLAGS) $(OCFS_CFLAGS) $(LDFLAGS) -o $@ ispcommand.c $(COMMON)/ihex.c $(COMMON)/serial.c

install: ISPCommand
	install -d $(DESTDIR)$(CONTROL)
	install -m 0755 ISPCommand $(DESTDIR)$(CONTROL)/ISPCommand

test:
	python3 -m unittest discover -s host-tests

clean:
	rm -f ISPCommand

.PHONY: all install test clean
