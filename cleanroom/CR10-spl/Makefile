# SPDX-License-Identifier: GPL-2.0-or-later
# CR10: the boot slot choice of U-Boot's SPL on its GPL MMC path (spl_ota_slot.c). It is not
# built here: build.sh puts it into the U-Boot tree (common/spl/), which compiles it into the
# SPL. This Makefile only tests it on the build host against stand-in headers
# (host-tests/stubs/):
#   make test    the host tests (host-tests/test_cr10.py: builds and runs the C test programs
#                below, `make check` and `make size`)
#   make ctest   the C test programs alone
#   make check   the file compiled alone with -Wall -Wextra -Werror -Os (host cc)
#   make size    its size for MIPS32 (code, strings and data) against the 450-byte budget, if
#                a cross compiler is on PATH (see MIPS_CC)
CC ?= cc
T = host-tests
B = $(T)/build
STUBS = -I$(T)/stubs
WARN = -Wall -Wextra -Werror
TEST_CFLAGS = -O1 -g $(WARN) -fno-builtin $(STUBS) -I$(T) -DOCFS_HOST_MODEL \
	-include $(T)/host_config.h
SRC = spl_ota_slot.c
BUDGET = 450
MIPS_CC ?= $(shell command -v mipsel-linux-gnu-gcc >/dev/null 2>&1 && echo "mipsel-linux-gnu-gcc -march=mips32r2" || \
	{ command -v clang >/dev/null 2>&1 && echo "clang --target=mipsel-linux-gnu -march=mips32r2"; } || \
	{ command -v zig >/dev/null 2>&1 && echo "zig cc -target mipsel-freestanding-none -mcpu=mips32r2"; })
# as an SPL is built: no small-data section, no stack protector, no unwind tables
MIPS_CFLAGS = -Os -ffreestanding -G0 -fno-stack-protector -fno-asynchronous-unwind-tables \
	-fno-unwind-tables -ffunction-sections -fdata-sections
# The budget is checked for non-PIC code, as the SPL is built (CR10-answers.md, CR10-2: GCC 12.1,
# -Os -G 0 -fno-pic -mno-abicalls); PIC (-fpic -mabicalls) is printed for information only.
MIPS_NOPIC = -fno-pic -mno-abicalls
MIPS_PIC = -fpic -mabicalls

all: check

# test_ota: the command lines as addresses; test_ota_text: as the texts themselves
TESTS = $(B)/test_ota $(B)/test_ota_text

test:
	python3 -m unittest discover -s $(T)

tests: $(TESTS)

ctest: $(TESTS)
	$(B)/test_ota
	$(B)/test_ota_text

$(B):
	mkdir -p $(B)

TEST_DEPS = $(T)/test_ota.c $(SRC) $(T)/check.h $(T)/host_config.h $(wildcard $(T)/stubs/*.h)

$(B)/test_ota: $(TEST_DEPS) | $(B)
	$(CC) $(TEST_CFLAGS) -o $@ $(T)/test_ota.c $(SRC)

$(B)/test_ota_text: $(TEST_DEPS) | $(B)
	$(CC) $(TEST_CFLAGS) -DOCFS_ARGS_AS_TEXT -o $@ $(T)/test_ota.c $(SRC)

# The file alone, as the SPL would compile it (the stand-ins' invented addresses).
check: | $(B)
	$(CC) $(WARN) -Os -ffreestanding $(STUBS) -c -o $(B)/check_spl_ota_slot.o $(SRC)

# Code + strings + data + bss of the object (the command-line texts not included: with the
# stand-ins they are addresses). Fails when over the budget.
size: | $(B)
	@if [ -z "$(MIPS_CC)" ]; then echo "no MIPS cross compiler on PATH"; exit 0; fi; \
	$(MIPS_CC) $(WARN) $(MIPS_CFLAGS) $(MIPS_PIC) $(STUBS) -c -o $(B)/mips_pic.o $(SRC) 2>/dev/null && \
	{ size -A $(B)/mips_pic.o 2>/dev/null || llvm-size -A $(B)/mips_pic.o; } | \
	awk '$$1 ~ /^\.(text|rodata|data|sdata|bss|sbss)/ { total += $$2 } \
		END { printf "(for information, PIC -fpic -mabicalls: %d bytes)\n", total }'; \
	$(MIPS_CC) $(WARN) $(MIPS_CFLAGS) $(MIPS_NOPIC) $(STUBS) -c -o $(B)/mips_spl_ota_slot.o $(SRC) || exit 1; \
	{ size -A $(B)/mips_spl_ota_slot.o 2>/dev/null || llvm-size -A $(B)/mips_spl_ota_slot.o; } | \
	awk -v budget=$(BUDGET) -v cc="$(MIPS_CC)" ' \
		$$1 ~ /^\.(text|rodata|data|sdata|bss|sbss)/ && $$2 > 0 { print "  " $$1, $$2; total += $$2 } \
		END { printf "spl_ota_slot.c, %s -Os, non-PIC: %d bytes (budget %d)\n", cc, total, budget; \
		      exit total > budget }'

clean:
	rm -rf $(B)

.PHONY: all test tests ctest check size clean
