// SPDX-License-Identifier: MIT
/*
 * cmd_jpeg_display FILE.jpg: draw a JPEG centred on the frame buffer's visible area, without
 * blanking first (OCFS clean-room part CR8, cleanroom/CR8-cmd-tools.md with amendment A2;
 * OpenCreator's bootlogo.sh and OCFS's boot logo script call it).
 *
 * A picture of W x H has its top-left corner at ((xres - W) / 2, (yres - H) / 2), each
 * division rounded toward zero; a larger picture is cropped evenly on both sides. Pixels
 * outside the picture are left as they were.
 *
 * The whole picture is decoded before anything is drawn, so a broken file leaves the screen
 * as it was. Exit 0 when drawn; 1 for a missing, unreadable or non-JPEG file or a usage error;
 * 2 when the frame buffer cannot be used.
 *
 * A 32-bit pixel's fourth byte is 0xFF whatever the frame buffer says of an alpha field (the
 * specification: B,G,R,A with alpha 0xFF; OCFS's kernel reports no alpha field, length 0):
 * every bit of the pixel that is not red, green or blue is set.
 *
 * Environment (for tests): OCFS_FB (default /dev/fb0); OCFS_FB_GEOM=WxH when OCFS_FB is a
 * plain file (32 bpp B,G,R,A, no offset), WxH,noalpha for one that reports no alpha field.
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

#include <jpeglib.h>

struct err {
	struct jpeg_error_mgr mgr;
	jmp_buf jump;
	char text[JMSG_LENGTH_MAX];
};

static void on_error(j_common_ptr cinfo)
{
	struct err *e = (struct err *)cinfo->err;
	(*cinfo->err->format_message)(cinfo, e->text);
	longjmp(e->jump, 1);
}

static void quiet(j_common_ptr cinfo, int level) { (void)cinfo; (void)level; }

static uint32_t chan(uint32_t v8, const struct fb_bitfield *f)
{
	if (!f->length)
		return 0;
	unsigned len = f->length > 8 ? 8 : f->length;
	return (v8 >> (8 - len)) << f->offset;
}

int main(int argc, char **argv)
{
	if (argc != 2 || !strcmp(argv[1], "-h") || !strcmp(argv[1], "--help")) {
		fprintf(argc == 2 ? stdout : stderr, "usage: cmd_jpeg_display FILE.jpg\n");
		return argc == 2 ? 0 : 1;
	}
	const char *file = argv[1];

	/* decode the whole picture first */
	FILE *in = fopen(file, "rb");
	if (!in) {
		fprintf(stderr, "cmd_jpeg_display: %s: %s\n", file, strerror(errno));
		return 1;
	}
	struct jpeg_decompress_struct cinfo;
	struct err jerr;
	unsigned char *rgb = NULL;
	cinfo.err = jpeg_std_error(&jerr.mgr);
	jerr.mgr.error_exit = on_error;
	jerr.mgr.emit_message = quiet;
	if (setjmp(jerr.jump)) {
		fprintf(stderr, "cmd_jpeg_display: %s: not a usable JPEG (%s)\n", file, jerr.text);
		jpeg_destroy_decompress(&cinfo);
		fclose(in);
		free(rgb);
		return 1;
	}
	jpeg_create_decompress(&cinfo);
	jpeg_stdio_src(&cinfo, in);
	jpeg_read_header(&cinfo, TRUE);
	cinfo.out_color_space = JCS_RGB;
	jpeg_start_decompress(&cinfo);
	unsigned w = cinfo.output_width, h = cinfo.output_height;
	size_t stride = (size_t)w * 3;
	rgb = malloc(stride * h);
	if (!rgb) {
		fprintf(stderr, "cmd_jpeg_display: out of memory\n");
		return 1;
	}
	while (cinfo.output_scanline < h) {
		JSAMPROW row = rgb + stride * cinfo.output_scanline;
		jpeg_read_scanlines(&cinfo, &row, 1);
	}
	jpeg_finish_decompress(&cinfo);
	jpeg_destroy_decompress(&cinfo);
	fclose(in);

	/* the frame buffer */
	const char *path = getenv("OCFS_FB");
	const char *geom = getenv("OCFS_FB_GEOM");
	if (!path)
		path = "/dev/fb0";
	int fd = open(path, O_RDWR);
	if (fd < 0) {
		fprintf(stderr, "cmd_jpeg_display: %s: %s\n", path, strerror(errno));
		return 2;
	}
	struct fb_var_screeninfo var;
	struct fb_fix_screeninfo fix;
	unsigned line_length;
	size_t maplen;
	if (ioctl(fd, FBIOGET_VSCREENINFO, &var) == 0 && ioctl(fd, FBIOGET_FSCREENINFO, &fix) == 0) {
		line_length = fix.line_length;
		maplen = fix.smem_len;
	} else {
		unsigned gw = 480, gh = 800;
		if (!geom || sscanf(geom, "%ux%u", &gw, &gh) != 2) {
			fprintf(stderr, "cmd_jpeg_display: %s is not a frame buffer\n", path);
			return 2;
		}
		memset(&var, 0, sizeof(var));
		var.xres = var.xres_virtual = gw;
		var.yres = var.yres_virtual = gh;
		var.bits_per_pixel = 32;
		var.red = (struct fb_bitfield){16, 8, 0};
		var.green = (struct fb_bitfield){8, 8, 0};
		var.blue = (struct fb_bitfield){0, 8, 0};
		var.transp = (struct fb_bitfield){24, 8, 0};
		if (strstr(geom, "noalpha")) /* as OCFS's kernel reports it: rgba 8/16,8/8,8/0,0/0 */
			var.transp = (struct fb_bitfield){0, 0, 0};
		line_length = gw * 4;
		maplen = (size_t)line_length * gh;
	}
	unsigned bpp = var.bits_per_pixel / 8;
	if (bpp != 4 && bpp != 2) {
		fprintf(stderr, "cmd_jpeg_display: %u bits per pixel not supported\n", var.bits_per_pixel);
		return 2;
	}
	uint8_t *fb = mmap(NULL, maplen, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	close(fd);
	if (fb == MAP_FAILED) {
		fprintf(stderr, "cmd_jpeg_display: mmap %s: %s\n", path, strerror(errno));
		return 2;
	}
	/* centred: where the picture's corner goes on the screen, or what is cropped from it
	 * (C's division rounds toward zero, as the specification asks) */
	int ox = ((int)var.xres - (int)w) / 2, oy = ((int)var.yres - (int)h) / 2;
	unsigned sx = ox < 0 ? (unsigned)-ox : 0, sy = oy < 0 ? (unsigned)-oy : 0; /* in the picture */
	unsigned dx = ox > 0 ? (unsigned)ox : 0, dy = oy > 0 ? (unsigned)oy : 0;   /* on the screen */
	unsigned cw = w < var.xres ? w : var.xres, ch = h < var.yres ? h : var.yres;
	size_t origin = (size_t)(var.yoffset + dy) * line_length + (size_t)(var.xoffset + dx) * bpp;
	if (origin + (size_t)(ch ? ch - 1 : 0) * line_length + (size_t)cw * bpp > maplen) {
		fprintf(stderr, "cmd_jpeg_display: visible area outside the frame buffer memory\n");
		return 2;
	}
	int bgra = bpp == 4 && var.red.offset == 16 && var.green.offset == 8 && var.blue.offset == 0 &&
		   var.red.length == 8 && var.green.length == 8 && var.blue.length == 8;
	/* 32 bpp: the rest of the pixel (the fourth byte) is 0xFF, with or without an alpha
	 * field; 16 bpp: the alpha field, if there is one */
	uint32_t alpha = bpp == 4 ? ~(chan(0xff, &var.red) | chan(0xff, &var.green) | chan(0xff, &var.blue))
				  : chan(0xff, &var.transp);
	for (unsigned y = 0; y < ch; y++) {
		const unsigned char *src = rgb + stride * (y + sy) + (size_t)sx * 3;
		uint8_t *dst = fb + origin + (size_t)y * line_length;
		if (bgra) {
			uint32_t *d = (uint32_t *)dst;
			for (unsigned x = 0; x < cw; x++, src += 3)
				d[x] = alpha | (uint32_t)src[0] << 16 | (uint32_t)src[1] << 8 | src[2];
		} else {
			for (unsigned x = 0; x < cw; x++, src += 3) {
				uint32_t v = chan(src[0], &var.red) | chan(src[1], &var.green) |
					     chan(src[2], &var.blue) | alpha;
				if (bpp == 4)
					((uint32_t *)dst)[x] = v;
				else
					((uint16_t *)dst)[x] = (uint16_t)v;
			}
		}
	}
	free(rgb);
	munmap(fb, maplen);
	return 0;
}
