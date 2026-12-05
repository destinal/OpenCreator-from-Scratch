// SPDX-License-Identifier: GPL-2.0-only
/*
 * soc_mcu: OCFS's module of that name. OpenCreator's driver.sh and OCFS's app_startup.sh load
 * it with `insmod soc_mcu.ko enable_jtag_debug=1` (clean-room part CR6,
 * cleanroom/CR6-soc-mcu.md with amendment A1).
 *
 * At load, when enable_jtag_debug is non-zero, it does what a stock printer's module does
 * (A1 item 2), through kernel interfaces:
 *   - pins PB00-PB03 to function 2 (taken to be the RISC-V core's debug port), with the
 *     SDK's jzgpio_set_func();
 *   - clears bit 31 of the register at 0x12200FE0 in the X2600's core clock unit.
 * It takes no interrupt, registers no /dev/mcu and no virtual UART (A1 items 1 and 3).
 * Unloading undoes nothing, as on stock.
 */
#include <linux/bits.h>
#include <linux/init.h>
#include <linux/io.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/moduleparam.h>

#include <soc/gpio.h>

#define CORE_CLK_REG 0x12200FE0
#define CORE_CLK_BIT BIT(31)
#define JTAG_PINS (BIT(0) | BIT(1) | BIT(2) | BIT(3)) /* PB00..PB03 */

static int enable_jtag_debug;
module_param(enable_jtag_debug, int, 0444);
MODULE_PARM_DESC(enable_jtag_debug, "non-zero: PB00-PB03 to function 2, bit 31 of 0x12200FE0 cleared");

static int __init soc_mcu_init(void)
{
	void __iomem *reg;
	int ret;

	if (!enable_jtag_debug) {
		pr_info("soc_mcu: loaded, enable_jtag_debug=0: nothing changed\n");
		return 0;
	}

	ret = jzgpio_set_func(GPIO_PORT_B, GPIO_FUNC_2, JTAG_PINS);
	if (ret) {
		pr_err("soc_mcu: cannot set PB00-PB03 to function 2 (%d)\n", ret);
		return ret;
	}

	reg = ioremap(CORE_CLK_REG, 4);
	if (!reg) {
		pr_err("soc_mcu: cannot map 0x%08x\n", CORE_CLK_REG);
		return -ENOMEM;
	}
	writel(readl(reg) & ~CORE_CLK_BIT, reg);
	iounmap(reg);

	pr_info("soc_mcu: loaded, enable_jtag_debug=%d: PB00-PB03 function 2, 0x%08x bit 31 cleared\n",
		enable_jtag_debug, CORE_CLK_REG);
	return 0;
}

static void __exit soc_mcu_exit(void)
{
}

module_init(soc_mcu_init);
module_exit(soc_mcu_exit);

MODULE_DESCRIPTION("OCFS soc_mcu: the RISC-V core's debug pins and clock bit, as the stock module sets them");
MODULE_LICENSE("GPL");
