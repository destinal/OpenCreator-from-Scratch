// SPDX-License-Identifier: GPL-2.0-only
/*
 * soc_mcu: OCFS's stand-in for the module of that name that OpenCreator's driver.sh and
 * OCFS's app_startup.sh load with `insmod soc_mcu.ko enable_jtag_debug=1` (clean-room part CR6,
 * cleanroom/CR6-soc-mcu.md).
 *
 * Nothing in OpenCreator, Kalico or its installer uses what such a module provides, so this
 * one only loads and accepts the parameter. A program that wants the X2600's RISC-V core uses
 * the kernel's remoteproc interface (Ingenic's SDK drivers) instead.
 */
#include <linux/init.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/moduleparam.h>

static int enable_jtag_debug;
module_param(enable_jtag_debug, int, 0444);
MODULE_PARM_DESC(enable_jtag_debug, "accepted for compatibility; OCFS's module does nothing with it");

static int __init soc_mcu_init(void)
{
	pr_info("soc_mcu: OCFS placeholder loaded (enable_jtag_debug=%d)\n", enable_jtag_debug);
	return 0;
}

static void __exit soc_mcu_exit(void)
{
}

module_init(soc_mcu_init);
module_exit(soc_mcu_exit);

MODULE_DESCRIPTION("OCFS soc_mcu placeholder: loads and accepts enable_jtag_debug");
MODULE_LICENSE("GPL");
