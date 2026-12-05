# SPDX-License-Identifier: MIT
# CR4 IAPCommand. Built by build.sh's rootfs stage (Buildroot package ocfs-cleanroom), which
# passes CC/CFLAGS/LDFLAGS and the install variables below; a plain `make` builds for the host.
CC ?= cc
CFLAGS ?= -O2
DESTDIR ?=
OCFS_USERSHARE ?= /usr/share/ocfs/seed/usershare
CONTROL = $(OCFS_USERSHARE)/PROGRAM/control/0.0.1
COMMON = ../common
OCFS_CFLAGS = -I$(COMMON) -Wall -Wextra

all: IAPCommand

IAPCommand: iapcommand.c $(COMMON)/ihex.c $(COMMON)/serial.c $(COMMON)/ihex.h $(COMMON)/serial.h
	$(CC) $(CFLAGS) $(OCFS_CFLAGS) $(LDFLAGS) -o $@ iapcommand.c $(COMMON)/ihex.c $(COMMON)/serial.c

install: IAPCommand
	install -d $(DESTDIR)$(CONTROL)
	install -m 0755 IAPCommand $(DESTDIR)$(CONTROL)/IAPCommand

test:
	python3 -m unittest discover -s host-tests

clean:
	rm -f IAPCommand

.PHONY: all install test clean
