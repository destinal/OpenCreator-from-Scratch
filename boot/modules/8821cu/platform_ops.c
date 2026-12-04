// SPDX-License-Identifier: GPL-2.0-only
/*
 * OCFS: the Wi-Fi module's power pin for the RTL8821CU driver (morrownr/8821cu-20210916).
 *
 * This file replaces the driver's platform/platform_ops.c, whose two power hooks are empty.
 * The driver calls platform_wifi_power_on() before it registers with USB and
 * platform_wifi_power_off() after it leaves.
 *
 * On the Creator 5 the Wi-Fi module's supply is switched by a GPIO, and OpenCreator loads the
 * driver as `insmod 8821cu.ko power_on=PB07`. So this file adds that parameter: an Ingenic pin
 * name (port letter A-E and a pin number 0-31, "PB07" or "pb7"), or a Linux GPIO number. The
 * pin is driven to power_on_level (default 1, high) and the driver waits power_on_delay_ms
 * for the module to come up on USB. Without the parameter nothing is switched, as before.
 *
 * Written for OCFS from the parameter's documented use (OpenCreator's driver.sh); the active
 * level high is an assumption (opencreator-os docs/printer-facts.md).
 */
#include <linux/module.h>
#include <linux/moduleparam.h>
#include <linux/gpio.h>
#include <linux/delay.h>
#include <linux/ctype.h>
#include <linux/kernel.h>

static char *power_on;
module_param(power_on, charp, 0444);
MODULE_PARM_DESC(power_on, "GPIO that powers the Wi-Fi module: an Ingenic pin name (PB07) or a GPIO number");

static int power_on_level = 1;
module_param(power_on_level, int, 0444);
MODULE_PARM_DESC(power_on_level, "level that switches the module on (1 high, 0 low)");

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
