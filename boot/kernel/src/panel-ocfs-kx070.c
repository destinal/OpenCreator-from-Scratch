// SPDX-License-Identifier: GPL-2.0-only
/*
 * OCFS: the Creator 5's 480 x 800 LVDS panel ("KX070") for Ingenic's fb_stage display driver
 * (X2600 SDK v5.0, module_drivers/drivers/video/fbdev/ingenic/fb_stage).
 *
 * The panel needs no initialisation sequence and no power pins of its own: it is powered with
 * the board, and its backlight is a separate GPIO (backlight_gpio0 in the device tree). So
 * this driver only hands the panel's timing to the display driver.
 *
 * Timing (facts from opencreator-os kernel/patches/0004, GPL-2.0, read from a running stock
 * printer): 31 MHz pixel clock, 480 x 800 visible, horizontal sync/back porch/front porch
 * 20/40/40, vertical 8/17/70 (580 x 895 in all, about 59.7 Hz), VESA 24-bit LVDS mapping,
 * all signal polarities 0. The SDK's X2600 LVDS clock table has a 31 MHz entry.
 */
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/fb.h>

#include "../ingenicfb.h"
#include "../jz_dsim.h"

static struct fb_videomode kx070_mode = {
	.name = "ocfs-kx070",
	.xres = 480,
	.yres = 800,
	.pixclock = KHZ2PICOS(31000),
	.hsync_len = 20,
	.left_margin = 40,	/* horizontal back porch */
	.right_margin = 40,	/* horizontal front porch */
	.vsync_len = 8,
	.upper_margin = 17,	/* vertical back porch */
	.lower_margin = 70,	/* vertical front porch */
	.sync = 0,
	.vmode = FB_VMODE_NONINTERLACED,
	.flag = 0,
};

static struct jzdsi_data kx070_lvds = {
	.modes = &kx070_mode,
	/* the LVDS clock is looked up by this value (kHz) in the SDK's table */
	.video_config.pixel_clock = 31000,
	.video_config.color_coding = COLOR_CODE_24BIT,
	.video_config.h_polarity = 0,
	.video_config.v_polarity = 0,
	.video_config.data_en_polarity = 0,
	.bpp_info = 24,
};

static struct tft_config kx070_tft = {
	.pix_clk_inv = 0,
	.de_dl = 0,
	.sync_dl = 0,
	.color_even = TFT_LCD_COLOR_EVEN_RGB,
	.color_odd = TFT_LCD_COLOR_ODD_RGB,
	.mode = TFT_LCD_MODE_PARALLEL_888,
};

static struct lcd_panel kx070_panel = {
	.name = "ocfs-kx070",
	.num_modes = 1,
	.modes = &kx070_mode,
	.dsi_pdata = &kx070_lvds,
	.lcd_type = LCD_TYPE_LVDS_VESA,
	.tft_config = &kx070_tft,
	.bpp = 32,
	.width = 480,
	.height = 800,
	.dither_enable = 0,
};

static int kx070_probe(struct platform_device *pdev)
{
	int ret = ingenicfb_register_panel(&kx070_panel);

	if (ret < 0)
		dev_err(&pdev->dev, "the display driver refused the panel: %d\n", ret);
	return ret;
}

static const struct of_device_id kx070_of_match[] = {
	{ .compatible = "ocfs,creator5-kx070" },
	{ }
};
MODULE_DEVICE_TABLE(of, kx070_of_match);

static struct platform_driver kx070_driver = {
	.probe = kx070_probe,
	.driver = {
		.name = "ocfs-kx070",
		.of_match_table = kx070_of_match,
	},
};
module_platform_driver(kx070_driver);

MODULE_DESCRIPTION("Creator 5 480x800 LVDS panel (OCFS)");
MODULE_LICENSE("GPL");
