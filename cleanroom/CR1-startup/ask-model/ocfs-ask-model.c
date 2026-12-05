// SPDX-License-Identifier: MIT
/*
 * ocfs-ask-model: ask once, on the touchscreen, which printer this is (OCFS first boot,
 * cleanroom/CR1-startup.md and QUESTIONS.md Q1). Prints Creator5 or Creator5Pro and exits 0.
 *
 * The screen is drawn as an 800x480 landscape picture. A portrait frame buffer (480x800)
 * gets it a quarter turn counter-clockwise, as OpenCreator's boot frames are stored. Touch
 * coordinates are taken as landscape (the Goodix driver's x 0..800, y 0..480). A choice is
 * confirmed by a second touch anywhere, so a mirrored touch panel cannot pick the wrong
 * model unnoticed. There is no timeout: the program waits until someone answers.
 *
 * Environment (for tests): OCFS_FB (default /dev/fb0), OCFS_FB_GEOM=WxH when OCFS_FB is a
 * plain file (32 bpp B,G,R,A), OCFS_TOUCH=PATH to read input events from one file instead of
 * every /dev/input/event*.
 */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/input.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define LW 800
#define LH 480
#define CONFIRM_MS 10000
#define SETTLE_MS 200

static uint32_t canvas[LW * LH]; /* 0xRRGGBB */

/* Our own 5x7 capitals: 35 cells per glyph, row by row, '#' set. */
static const struct { char c; const char *rows; } font[] = {
	{'A', ".###.#...##...#######...##...##...#"},
	{'B', "####.#...##...#####.#...##...#####."},
	{'C', ".###.#...##....#....#....#...#.###."},
	{'D', "####.#...##...##...##...##...#####."},
	{'E', "######....#....####.#....#....#####"},
	{'F', "######....#....####.#....#....#...."},
	{'G', ".###.#...##....#.####...##...#.####"},
	{'H', "#...##...##...#######...##...##...#"},
	{'I', ".###...#....#....#....#....#...###."},
	{'J', "..###...#....#....#....#.#..#..##.."},
	{'K', "#...##..#.#.#..##...#.#..#..#.#...#"},
	{'L', "#....#....#....#....#....#....#####"},
	{'M', "#...###.###.#.##.#.##...##...##...#"},
	{'N', "#...##...###..##.#.##..###...##...#"},
	{'O', ".###.#...##...##...##...##...#.###."},
	{'P', "####.#...##...#####.#....#....#...."},
	{'Q', ".###.#...##...##...##.#.##..#..##.#"},
	{'R', "####.#...##...#####.#.#..#..#.#...#"},
	{'S', ".#####....#.....###.....#....#####."},
	{'T', "#####..#....#....#....#....#....#.."},
	{'U', "#...##...##...##...##...##...#.###."},
	{'V', "#...##...##...##...##...#.#.#...#.."},
	{'W', "#...##...##...##.#.##.#.##.#.#.#.#."},
	{'X', "#...##...#.#.#...#...#.#.#...##...#"},
	{'Y', "#...##...#.#.#...#....#....#....#.."},
	{'Z', "#####....#...#...#...#...#....#####"},
	{'0', ".###.#...##..###.#.###..##...#.###."},
	{'1', "..#...##....#....#....#....#...###."},
	{'2', ".###.#...#....#...#...#...#...#####"},
	{'3', "####.....#....#.###.....#....#####."},
	{'4', "...#...##..#.#.#..#.#####...#....#."},
	{'5', "######....####.....#....##...#.###."},
	{'6', ".###.#....#....####.#...##...#.###."},
	{'7', "#####....#...#...#...#....#....#..."},
	{'8', ".###.#...##...#.###.#...##...#.###."},
	{'9', ".###.#...##...#.####....#....#.###."},
	{'?', ".###.#...#....#...#...#.........#.."},
	{'.', "................................#.."},
	{'-', "................###................"},
	{',', "...........................#...#..."},
};

static const char *glyph(char c)
{
	for (size_t i = 0; i < sizeof(font) / sizeof(font[0]); i++)
		if (font[i].c == c)
			return font[i].rows;
	return NULL; /* space and anything else: blank */
}

static void fill(int x0, int y0, int w, int h, uint32_t rgb)
{
	for (int y = y0; y < y0 + h; y++)
		for (int x = x0; x < x0 + w; x++)
			if (x >= 0 && x < LW && y >= 0 && y < LH)
				canvas[y * LW + x] = rgb;
}

static int text_width(const char *s, int scale) { return (int)strlen(s) * 6 * scale - scale; }

static void text(int x, int y, const char *s, int scale, uint32_t rgb)
{
	for (; *s; s++, x += 6 * scale) {
		const char *g = glyph(*s);
		if (!g)
			continue;
		for (int r = 0; r < 7; r++)
			for (int c = 0; c < 5; c++)
				if (g[r * 5 + c] == '#')
					fill(x + c * scale, y + r * scale, scale, scale, rgb);
	}
}

static void text_centred(int cx, int y, const char *s, int scale, uint32_t rgb)
{
	text(cx - text_width(s, scale) / 2, y, s, scale, rgb);
}

/* ---- frame buffer ---- */
static uint8_t *fbmem;
static struct fb_var_screeninfo var;
static unsigned line_length;

static int fb_open(void)
{
	const char *path = getenv("OCFS_FB");
	const char *geom = getenv("OCFS_FB_GEOM");
	if (!path)
		path = "/dev/fb0";
	int fd = open(path, O_RDWR);
	if (fd < 0) {
		fprintf(stderr, "ocfs-ask-model: %s: %s\n", path, strerror(errno));
		return -1;
	}
	struct fb_fix_screeninfo fix;
	if (ioctl(fd, FBIOGET_VSCREENINFO, &var) == 0 && ioctl(fd, FBIOGET_FSCREENINFO, &fix) == 0) {
		line_length = fix.line_length;
	} else {
		unsigned w = 480, h = 800;
		if (geom && sscanf(geom, "%ux%u", &w, &h) != 2) {
			fprintf(stderr, "ocfs-ask-model: bad OCFS_FB_GEOM\n");
			return -1;
		}
		memset(&var, 0, sizeof(var));
		var.xres = var.xres_virtual = w;
		var.yres = var.yres_virtual = h;
		var.bits_per_pixel = 32;
		var.red.offset = 16; var.red.length = 8;
		var.green.offset = 8; var.green.length = 8;
		var.blue.offset = 0; var.blue.length = 8;
		var.transp.offset = 24; var.transp.length = 8;
		line_length = w * 4;
	}
	if (var.bits_per_pixel != 32 && var.bits_per_pixel != 16) {
		fprintf(stderr, "ocfs-ask-model: %u bits per pixel not supported\n", var.bits_per_pixel);
		return -1;
	}
	size_t size = (size_t)line_length * (var.yoffset + var.yres);
	fbmem = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (!geom)
		ioctl(fd, FBIOBLANK, FB_BLANK_UNBLANK); /* harmless if it fails */
	close(fd);
	if (fbmem == MAP_FAILED) {
		fprintf(stderr, "ocfs-ask-model: mmap: %s\n", strerror(errno));
		return -1;
	}
	return 0;
}

static uint32_t chan(uint32_t v8, const struct fb_bitfield *f)
{
	if (!f->length)
		return 0;
	return (v8 >> (8 - (f->length > 8 ? 8 : f->length))) << f->offset;
}

static void fb_show(void)
{
	int portrait = var.xres < var.yres;
	for (unsigned py = 0; py < var.yres; py++) {
		uint8_t *row = fbmem + (size_t)(py + var.yoffset) * line_length +
			       (size_t)var.xoffset * (var.bits_per_pixel / 8);
		for (unsigned px = 0; px < var.xres; px++) {
			int lx, ly;
			if (portrait) { /* a quarter turn counter-clockwise */
				lx = LW - 1 - (int)py;
				ly = (int)px;
			} else {
				lx = (int)px;
				ly = (int)py;
			}
			uint32_t rgb = (lx >= 0 && lx < LW && ly >= 0 && ly < LH) ? canvas[ly * LW + lx] : 0;
			uint32_t v = chan((rgb >> 16) & 0xff, &var.red) | chan((rgb >> 8) & 0xff, &var.green) |
				     chan(rgb & 0xff, &var.blue) | chan(0xff, &var.transp);
			if (var.bits_per_pixel == 32)
				((uint32_t *)row)[px] = v;
			else
				((uint16_t *)row)[px] = (uint16_t)v;
		}
	}
	msync(fbmem, (size_t)line_length * (var.yoffset + var.yres), MS_SYNC);
}

/* ---- screens ---- */
#define BG 0x151A22
#define FG 0xF5F2EC
#define MUTED 0x9AA3B0
#define BUTTON 0x2C333E
#define EDGE 0x4A90D9

static const char *models[2] = {"Creator5", "Creator5Pro"};

static void draw_choice(void)
{
	fill(0, 0, LW, LH, BG);
	text_centred(LW / 2, 36, "WHICH PRINTER IS THIS?", 4, FG);
	text_centred(LW / 2, 90, "TOUCH ONE. ASKED ONCE, AT FIRST START.", 2, MUTED);
	for (int i = 0; i < 2; i++) {
		int x = i ? 410 : 40;
		fill(x, 150, 350, 290, EDGE);
		fill(x + 4, 154, 342, 282, BUTTON);
		text_centred(x + 175, i ? 240 : 270, "CREATOR 5", 5, FG);
		if (i)
			text_centred(x + 175, 300, "PRO", 5, FG);
	}
	fb_show();
}

static void draw_confirm(int m)
{
	fill(0, 0, LW, LH, BG);
	text_centred(LW / 2, 120, m ? "CREATOR 5 PRO" : "CREATOR 5", 6, FG);
	text_centred(LW / 2, 260, "TOUCH ANYWHERE TO CONFIRM", 3, FG);
	text_centred(LW / 2, 330, "OR WAIT 10 SECONDS TO CHOOSE AGAIN", 2, MUTED);
	fb_show();
}

/* ---- touch ---- */
#define MAXDEV 16
static struct pollfd pfd[MAXDEV];
static int ndev;
static int maxx[MAXDEV], maxy[MAXDEV];
/* bytes of an event not yet complete (only a test file is read in pieces) */
static unsigned char part[MAXDEV][sizeof(struct input_event)];
static size_t partlen[MAXDEV];

static int bit(const unsigned long *a, int n) { return (a[n / (8 * sizeof(long))] >> (n % (8 * sizeof(long)))) & 1; }

static void add_dev(const char *path, int must)
{
	if (ndev >= MAXDEV)
		return;
	int fd = open(path, O_RDONLY | O_NONBLOCK);
	if (fd < 0) {
		if (must)
			fprintf(stderr, "ocfs-ask-model: %s: %s\n", path, strerror(errno));
		return;
	}
	unsigned long ev[(EV_MAX + 1 + 8 * sizeof(long) - 1) / (8 * sizeof(long))] = {0};
	int mx = LW, my = LH;
	if (ioctl(fd, EVIOCGBIT(0, sizeof(ev)), ev) >= 0) {
		if (!bit(ev, EV_ABS)) {
			close(fd);
			return;
		}
		struct input_absinfo a;
		if (ioctl(fd, EVIOCGABS(ABS_MT_POSITION_X), &a) == 0 && a.maximum > 0)
			mx = a.maximum;
		else if (ioctl(fd, EVIOCGABS(ABS_X), &a) == 0 && a.maximum > 0)
			mx = a.maximum;
		if (ioctl(fd, EVIOCGABS(ABS_MT_POSITION_Y), &a) == 0 && a.maximum > 0)
			my = a.maximum;
		else if (ioctl(fd, EVIOCGABS(ABS_Y), &a) == 0 && a.maximum > 0)
			my = a.maximum;
	}
	pfd[ndev].fd = fd;
	pfd[ndev].events = POLLIN;
	maxx[ndev] = mx;
	maxy[ndev] = my;
	ndev++;
}

static void touch_open(void)
{
	const char *one = getenv("OCFS_TOUCH");
	if (one) {
		add_dev(one, 1);
		return;
	}
	DIR *d = opendir("/dev/input");
	struct dirent *e;
	while (d && (e = readdir(d))) {
		if (strncmp(e->d_name, "event", 5))
			continue;
		char p[300];
		snprintf(p, sizeof(p), "/dev/input/%s", e->d_name);
		add_dev(p, 0);
	}
	if (d)
		closedir(d);
}

static long long now_ms(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (long long)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

/*
 * Wait for a tap (press then release) whose press came after SINCE; up to TIMEOUT ms
 * (-1: forever). Returns 1 with the landscape position, 0 on timeout.
 */
static int wait_tap(long long since, int timeout, int *lx, int *ly)
{
	static int x = -1, y = -1, down;
	static long long down_at;
	long long end = timeout < 0 ? -1 : now_ms() + timeout;
	for (;;) {
		int wait = -1;
		if (end >= 0) {
			wait = (int)(end - now_ms());
			if (wait <= 0)
				return 0;
		}
		if (ndev == 0) { /* no touch device: wait (no timeout means forever) */
			if (wait < 0)
				pause();
			else
				usleep((useconds_t)wait * 1000);
			continue;
		}
		if (poll(pfd, (nfds_t)ndev, wait) <= 0)
			continue;
		for (int i = 0; i < ndev; i++) {
			if (!(pfd[i].revents & (POLLIN | POLLHUP)))
				continue;
			struct input_event ev[32];
			unsigned char *raw = (unsigned char *)ev;
			memcpy(raw, part[i], partlen[i]);
			ssize_t n = read(pfd[i].fd, raw + partlen[i], sizeof(ev) - partlen[i]);
			if (n <= 0) {
				if (n == 0 || (errno != EAGAIN && errno != EINTR)) {
					/* a closed device or the end of a test file: stop watching it */
					if (n == 0 && getenv("OCFS_TOUCH")) {
						usleep(50000);
						continue;
					}
					pfd[i].events = 0;
				}
				continue;
			}
			size_t have = partlen[i] + (size_t)n, whole = have / sizeof(ev[0]);
			partlen[i] = have - whole * sizeof(ev[0]);
			memcpy(part[i], raw + whole * sizeof(ev[0]), partlen[i]);
			for (size_t k = 0; k < whole; k++) {
				int rel = 0;
				if (ev[k].type == EV_ABS) {
					if (ev[k].code == ABS_MT_POSITION_X || ev[k].code == ABS_X)
						x = ev[k].value * LW / (maxx[i] ? maxx[i] : LW);
					else if (ev[k].code == ABS_MT_POSITION_Y || ev[k].code == ABS_Y)
						y = ev[k].value * LH / (maxy[i] ? maxy[i] : LH);
					else if (ev[k].code == ABS_MT_TRACKING_ID) {
						if (ev[k].value >= 0 && !down) {
							down = 1;
							down_at = now_ms();
						} else if (ev[k].value < 0 && down)
							rel = 1;
					}
				} else if (ev[k].type == EV_KEY && ev[k].code == BTN_TOUCH) {
					if (ev[k].value && !down) {
						down = 1;
						down_at = now_ms();
					} else if (!ev[k].value && down)
						rel = 1;
				}
				if (rel) {
					down = 0;
					if (down_at >= since && x >= 0 && y >= 0) {
						*lx = x;
						*ly = y;
						return 1;
					}
				}
			}
		}
	}
}

int main(int argc, char **argv)
{
	(void)argv;
	if (argc > 1) {
		fprintf(stderr, "usage: ocfs-ask-model   (prints Creator5 or Creator5Pro)\n");
		return 1;
	}
	if (fb_open() < 0)
		return 2;
	touch_open();
	if (ndev == 0)
		fprintf(stderr, "ocfs-ask-model: no touch device yet; waiting\n");
	for (;;) {
		draw_choice();
		int x, y, m;
		long long shown = now_ms() + SETTLE_MS;
		do {
			wait_tap(shown, -1, &x, &y);
		} while (y < 140); /* the title is not a button */
		m = x >= LW / 2;
		draw_confirm(m);
		if (wait_tap(now_ms() + SETTLE_MS, CONFIRM_MS, &x, &y)) {
			fill(0, 0, LW, LH, BG);
			text_centred(LW / 2, 210, "THANK YOU", 5, FG);
			fb_show();
			printf("%s\n", models[m]);
			return 0;
		}
	}
}
