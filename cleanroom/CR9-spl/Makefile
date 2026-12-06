# SPDX-License-Identifier: GPL-2.0-or-later
# CR9: four small files of U-Boot's SPL. They are not built here: build.sh puts them into
# the U-Boot tree, which compiles them into the SPL. This Makefile only tests them on the
# build host against stand-in headers (host-tests/stubs/):
#   make test    the host tests (host-tests/test_cr9.py: builds and runs the C test programs
#                below and `make check`)
#   make ctest   the C test programs alone
#   make check   each file compiled alone with -Wall -Wextra -Werror -Os (host cc)
#   make size    text sizes for MIPS, if a cross compiler is on PATH (see MIPS_CC)
CC ?= cc
T = host-tests
B = $(T)/build
STUBS = -I$(T)/stubs
WARN = -Wall -Wextra -Werror
TEST_CFLAGS = -O1 -g $(WARN) -fno-builtin $(STUBS) -I$(T) -DOCFS_HOST_MODEL
SRCS = spl_gpt_partition.c spl_auto_args_mem.c pllsetting.c check_socid.c
MIPS_CC ?= $(shell command -v mipsel-linux-gnu-gcc >/dev/null 2>&1 && echo mipsel-linux-gnu-gcc || \
	{ command -v zig >/dev/null 2>&1 && echo "zig cc -target mipsel-freestanding-none"; })

# spl_auto_args_mem.c once per set of configuration constants: name, then the constants
MEM_none =
MEM_rmem16 = -DCONFIG_RMEM_MB=16
MEM_allmb = -DCONFIG_RMEM_MB=16 -DCONFIG_NMEM_MB=8 -DCONFIG_RTOS_SIZE_MB=4 -DCONFIG_LCD_MEM_MB=2
MEM_kb = -DCONFIG_RMEM_MB=16 -DCONFIG_NMEM_KB=1022 -DCONFIG_RTOS_SIZE_KB=4096 -DCONFIG_LCD_MEM_KB=1
MEM_lcdkb = -DCONFIG_LCD_MEM_KB=4096
MEM_big = -DCONFIG_RMEM_MB=200 -DCONFIG_NMEM_MB=100
MEM_long = $(MEM_allmb)
MEM_gap = -DCONFIG_RMEM_MB=16 -DCONFIG_LCD_MEM_MB=2
MEM_kbodd = -DCONFIG_RMEM_KB=4097 -DCONFIG_RTOS_SIZE_KB=2
MEM_c5 = -DCONFIG_RMEM_MB=16 -DCONFIG_RTOS_SIZE_MB=4
MEM_SETS = none rmem16 allmb kb lcdkb big long gap kbodd c5
MEM_OBJS = $(MEM_SETS:%=$(B)/mem_%.o)

all: check

TESTS = $(B)/test_gpt $(B)/test_gpt_term $(B)/test_mem $(B)/test_pll $(B)/test_socid

test:
	python3 -m unittest discover -s $(T)

tests: $(TESTS)

ctest: $(TESTS)
	$(B)/test_gpt
	$(B)/test_gpt_term
	$(B)/test_mem
	$(B)/test_pll
	$(B)/test_socid

$(B):
	mkdir -p $(B)

$(B)/mem_%.o: spl_auto_args_mem.c | $(B)
	$(CC) $(TEST_CFLAGS) $(MEM_$*) -Dspl_board_process_mem_bootargs=mem_$* -c -o $@ $<

$(B)/pll_a.o: pllsetting.c $(T)/stubs/generated/pll_reg_values.h | $(B)
	$(CC) $(TEST_CFLAGS) -Dpll_init=pll_init_a -c -o $@ pllsetting.c

$(B)/pll_b.o: pllsetting.c $(T)/stubs/generated/pll_reg_values.h | $(B)
	$(CC) $(TEST_CFLAGS) -DOCFS_PLL_SET_B -Dpll_init=pll_init_b -c -o $@ pllsetting.c

$(B)/test_gpt: $(T)/test_gpt.c spl_gpt_partition.c $(T)/check.h $(T)/stubs/spl_gpt_tab_data.h | $(B)
	$(CC) $(TEST_CFLAGS) -o $@ $(T)/test_gpt.c spl_gpt_partition.c

$(B)/test_gpt_term: $(T)/test_gpt.c spl_gpt_partition.c $(T)/check.h $(T)/stubs/spl_gpt_tab_data.h | $(B)
	$(CC) $(TEST_CFLAGS) -DOCFS_GPT_TERMINATED -o $@ $(T)/test_gpt.c spl_gpt_partition.c

$(B)/test_mem: $(T)/test_mem.c $(MEM_OBJS) $(T)/check.h
	$(CC) $(TEST_CFLAGS) -o $@ $(T)/test_mem.c $(MEM_OBJS)

$(B)/test_pll: $(T)/test_pll.c $(B)/pll_a.o $(B)/pll_b.o $(T)/stubs/regmodel.c $(T)/check.h
	$(CC) $(TEST_CFLAGS) -o $@ $(T)/test_pll.c $(B)/pll_a.o $(B)/pll_b.o $(T)/stubs/regmodel.c

$(B)/test_socid: $(T)/test_socid.c check_socid.c $(T)/stubs/regmodel.c $(T)/check.h | $(B)
	$(CC) $(TEST_CFLAGS) -o $@ $(T)/test_socid.c check_socid.c $(T)/stubs/regmodel.c

# Each file alone, as the SPL would compile it (registers as plain memory accesses).
check: | $(B)
	for f in $(SRCS); do \
		$(CC) -Wall -Wextra -Werror -Os -ffreestanding $(STUBS) -c -o $(B)/check_$${f%.c}.o $$f || exit 1; \
	done

size: | $(B)
	@if [ -z "$(MIPS_CC)" ]; then echo "no MIPS cross compiler on PATH"; exit 0; fi; \
	echo "$(MIPS_CC) -Os (stand-in headers; registers as plain memory accesses)"; \
	for f in $(SRCS); do \
		$(MIPS_CC) -Wall -Wextra -Os -ffreestanding -fno-pic $(STUBS) \
			-c -o $(B)/mips_$${f%.c}.o $$f || exit 1; \
	done; \
	size $(B)/mips_*.o 2>/dev/null || llvm-size $(B)/mips_*.o

clean:
	rm -rf $(B)

.PHONY: all test tests ctest check size clean
