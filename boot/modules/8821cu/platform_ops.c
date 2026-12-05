// SPDX-License-Identifier: GPL-2.0-only
/*
 * OCFS: the Wi-Fi module's power pin for the RTL8821CU driver (morrownr/8821cu-20210916).
 *
 * This file replaces the driver's platform/platform_ops.c, whose two power hooks are empty.
 * The driver calls platform_wifi_power_on() before it registers with USB and
 * platform_wifi_power_off() after it leaves.
 *
 * OpenCreator loads the driver as `insmod 8821cu.ko power_on=PB07`, and so did FlashForge's
 * start-up script. FlashForge's own build of the driver has no such parameter: the kernel
 * ignores it ("unknown parameter"), and nothing on a stock printer drives PB07 (its device
 * tree does not name it either). The Wi-Fi module is powered without it. So by default this
 * file accepts the parameter and leaves the pin alone, as the stock printer does
 * (docs/flashforge-modules.md).
 *
 * To switch a supply pin anyway (another board), also give power_on_level=1 (high) or 0 (low):
 * the pin given in power_on (an Ingenic pin name, port letter A-E and a number 0-31, "PB07" or
 * "pb7", or a Linux GPIO number) is then driven to that level, and the driver waits
 * power_on_delay_ms for the module to come up on USB.
 *
 * Written for OCFS.
 */
#include <linux/module.h>
#include <linux/moduleparam.h>
#include <linux/gpio.h>
#include <linux/delay.h>
#include <linux/ctype.h>
#include <linux/kernel.h>

static char *power_on;
module_param(power_on, charp, 0444);
MODULE_PARM_DESC(power_on, "GPIO that powers the Wi-Fi module: an Ingenic pin name (PB07) or a GPIO number; only driven with power_on_level");

static int power_on_level = -1;
module_param(power_on_level, int, 0444);
MODULE_PARM_DESC(power_on_level, "-1 (default): leave the power_on pin alone, as stock; 1 or 0: drive it to that level");

static int power_on_delay_ms = 50;
module_param(power_on_delay_ms, int, 0444);
MODULE_PARM_DESC(power_on_delay_ms, "wait after switching the module on, in ms");

static int power_gpio = -1;

/* "PB07", "pb7" -> 32 * port + pin; "39" -> 39; else -EINVAL */
static int ocfs_pin_to_gpio(const char *s)
{
	unsigned int port, pin;

	if (!s || !*s)
		return -EINVAL;
	if (tolower(s[0]) == 'p' && isalpha(s[1])) {
		port = tolower(s[1]) - 'a';
		if (port > 4 || kstrtouint(s + 2, 10, &pin) || pin > 31)
			return -EINVAL;
		return port * 32 + pin;
	}
	if (kstrtouint(s, 0, &pin))
		return -EINVAL;
	return pin;
}

int platform_wifi_power_on(void)
{
	int gpio, ret;

	if (!power_on || !*power_on)
		return 0;
	if (power_on_level < 0) {
		pr_info("8821cu: power_on=%s noted, pin left alone (as stock; power_on_level=1 drives it)\n",
			power_on);
		return 0;
	}
	gpio = ocfs_pin_to_gpio(power_on);
	if (gpio < 0) {
		pr_err("8821cu: power_on=%s is not a pin name or GPIO number\n", power_on);
		return gpio;
	}
	ret = gpio_request(gpio, "wifi-power");
	if (ret) {
		pr_err("8821cu: power_on=%s (gpio %d) cannot be claimed: %d\n", power_on, gpio, ret);
		return ret;
	}
	ret = gpio_direction_output(gpio, !!power_on_level);
	if (ret) {
		gpio_free(gpio);
		return ret;
	}
	power_gpio = gpio;
	if (power_on_delay_ms > 0)
		msleep(power_on_delay_ms);
	pr_info("8821cu: Wi-Fi module powered by %s (gpio %d, level %d)\n", power_on, gpio, !!power_on_level);
	return 0;
}

void platform_wifi_power_off(void)
{
	if (power_gpio < 0)
		return;
	gpio_set_value(power_gpio, !power_on_level);
	gpio_free(power_gpio);
	power_gpio = -1;
}
