// SPDX-License-Identifier: MIT
/*
 * ocfs-regread: read one hardware register through /dev/mem, for OCFS's on-target tests.
 *
 *   devmem ADDRESS [WIDTH]        WIDTH 8, 16 or 32 (default 32); prints 0x%08X (or 0x%02X,
 *                                 0x%04X), the form BusyBox's devmem prints
 *
 * It is installed as /usr/libexec/ocfs-tests/devmem, a folder that only ocfs-run-tests puts
 * on the PATH. It only reads: a third argument (a value to write) is refused with exit 1, so
 * nothing that expects a writing devmem can change memory through it (rootfs/README.md, "No
 * devmem"). The page is mapped read-only.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

int main(int argc, char **argv)
{
	unsigned long long addr;
	unsigned long width = 32;
	char *end;
	long page;
	off_t base;
	size_t off, len;
	volatile uint8_t *map;
	int fd;

	if (argc == 4) {
		fprintf(stderr, "devmem: this is OCFS's test reader: it does not write\n");
		return 1;
	}
	if (argc < 2 || argc > 3) {
		fprintf(stderr, "usage: devmem ADDRESS [WIDTH]   (read only; WIDTH 8, 16 or 32)\n");
		return 1;
	}
	errno = 0;
	addr = strtoull(argv[1], &end, 0);
	if (errno || *end || end == argv[1]) {
		fprintf(stderr, "devmem: bad address '%s'\n", argv[1]);
		return 1;
	}
	if (argc == 3) {
		width = strtoul(argv[2], &end, 0);
		if (*end || (width != 8 && width != 16 && width != 32)) {
			fprintf(stderr, "devmem: bad width '%s'\n", argv[2]);
			return 1;
		}
	}
	if (addr & (width / 8 - 1)) {
		fprintf(stderr, "devmem: address not aligned to %lu bits\n", width);
		return 1;
	}
	page = sysconf(_SC_PAGESIZE);
	off = (size_t)(addr & (unsigned long long)(page - 1));
	base = (off_t)(addr - off);
	len = (size_t)page;

	fd = open("/dev/mem", O_RDONLY | O_SYNC);
	if (fd < 0) {
		fprintf(stderr, "devmem: /dev/mem: %s\n", strerror(errno));
		return 1;
	}
	map = mmap(NULL, len, PROT_READ, MAP_SHARED, fd, base);
	if (map == MAP_FAILED) {
		fprintf(stderr, "devmem: mmap 0x%llx: %s\n", addr, strerror(errno));
		close(fd);
		return 1;
	}
	switch (width) {
	case 8:  printf("0x%02X\n", *(volatile uint8_t *)(map + off)); break;
	case 16: printf("0x%04X\n", *(volatile uint16_t *)(map + off)); break;
	default: printf("0x%08X\n", *(volatile uint32_t *)(map + off)); break;
	}
	munmap((void *)map, len);
	close(fd);
	return 0;
}
