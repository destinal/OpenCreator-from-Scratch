// SPDX-License-Identifier: MIT
/*
 * ocfs-ask-model: ask once, on the touchscreen, which printer this is (OCFS first boot,
 * cleanroom/CR1-startup.md amendment A1 and QUESTIONS.md Q1). Prints Creator5 or
 * Creator5Pro on stdout once the answer is confirmed, and exits 0.
 *
 * Where the screen is touched does not matter: no position is read. The two models are
 * offered in turn (Creator 5 Pro, Creator 5, Creator 5 Pro, ..., 8 s each); a fresh press
 * and its release on an offer page choose that page's model; a fresh press and release on
 * the confirmation page that follows confirm it, and 10 s without one go back to the
 * question. A press counts only when it is read at least 200 ms after its page was drawn,
 * and a counting press holds its page until its release. There is no timeout.
 *
 * The picture is 800x480 landscape; a portrait frame buffer (480x800) gets it a quarter
 * turn counter-clockwise: landscape (x, y) goes to pixel (y, 799 - x).
 *
 * stderr, one whole line when each page appears: "ocfs-ask-model: offering <model>",
 * "... confirm <model>", "... chosen <model>" (before the model goes to stdout).
 *
 * Environment (for tests): OCFS_FB (default /dev/fb0), OCFS_FB_GEOM=WxH when OCFS_FB is a
 * plain file (32 bpp B,G,R,A, default 480x800), OCFS_TOUCH=PATH to read input events from
 * one file instead of every /dev/input/event* (followed as it grows).
 */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/input.h>
#include <poll.h>
#include <stdarg.h>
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
#define T_OFFER_MS 8000
#define T_CONFIRM_MS 10000
#define SETTLE_MS 200
#define RESCAN_MS 1000
#define FILE_POLL_MS 20 /* the OCFS_TOUCH file is read again this often (A1: at most 50 ms) */

/* ---- stderr ---- */
static void say(const char *fmt, ...)
{
	char line[256];
	int n = snprintf(line, sizeof(line), "ocfs-ask-model: ");
	va_list ap;
	va_start(ap, fmt);
	n += vsnprintf(line + n, sizeof(line) - (size_t)n - 1, fmt, ap);
	va_end(ap);
	if (n > (int)sizeof(line) - 2)
		n = (int)sizeof(line) - 2;
	line[n++] = '\n';
	ssize_t w = write(2, line, (size_t)n); /* one write: the line arrives whole */
	(void)w;
}

static long long now_ms(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (long long)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

/* ---- drawing ---- */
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
};

static const char *glyph(char c)
{
	for (size_t i = 0; i < sizeof(font) / sizeof(font[0]); i++)
		if (font[i].c == c)
			return font[i].rows;
	return NULL; /* space: blank */
}

static void fill(int x0, int y0, int w, int h, uint32_t rgb)
{
	for (int y = y0; y < y0 + h; y++)
		for (int x = x0; x < x0 + w; x++)
			if (x >= 0 && x < LW && y >= 0 && y < LH)
				canvas[y * LW + x] = rgb;
}

static int text_width(const char *s, int scale) { return (int)strlen(s) * 6 * scale - scale; }

static void text_centred(int y, const char *s, int scale, uint32_t rgb)
{
	int x = (LW - text_width(s, scale)) / 2;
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

/* ---- frame buffer ---- */
static uint8_t *fbmem;
static size_t fbsize;
static struct fb_var_screeninfo var;
static unsigned line_length;

/* "WxH", both decimal and non-zero, nothing else */
static int parse_geom(const char *s, unsigned *w, unsigned *h)
{
	char *end;
	errno = 0;
	unsigned long a = strtoul(s, &end, 10);
	if (end == s || *end != 'x' || errno || a == 0 || a > 8192 || s[0] < '0' || s[0] > '9')
		return -1;
	const char *p = end + 1;
	unsigned long b = strtoul(p, &end, 10);
	if (end == p || *end || errno || b == 0 || b > 8192 || p[0] < '0' || p[0] > '9')
		return -1;
	*w = (unsigned)a;
	*h = (unsigned)b;
	return 0;
}

static int fb_open(void)
{
	const char *path = getenv("OCFS_FB");
	const char *geom = getenv("OCFS_FB_GEOM");
	unsigned gw = 480, gh = 800;
	if (!path)
		path = "/dev/fb0";
	if (geom && parse_geom(geom, &gw, &gh) < 0) {
		say("bad OCFS_FB_GEOM '%s' (want WxH)", geom);
		return -1;
	}
	int fd = open(path, O_RDWR);
	if (fd < 0) {
		say("%s: %s", path, strerror(errno));
		return -1;
	}
	struct fb_fix_screeninfo fix;
	int device = ioctl(fd, FBIOGET_VSCREENINFO, &var) == 0 && ioctl(fd, FBIOGET_FSCREENINFO, &fix) == 0;
	if (device) {
		line_length = fix.line_length;
	} else { /* a plain file: 32 bpp B,G,R,A */
		memset(&var, 0, sizeof(var));
		var.xres = var.xres_virtual = gw;
		var.yres = var.yres_virtual = gh;
		var.bits_per_pixel = 32;
		var.red.offset = 16; var.red.length = 8;
		var.green.offset = 8; var.green.length = 8;
		var.blue.offset = 0; var.blue.length = 8;
		var.transp.offset = 24; var.transp.length = 8;
		line_length = gw * 4;
	}
	if (var.bits_per_pixel != 32 && var.bits_per_pixel != 16) {
		say("%s: %u bits per pixel not supported", path, var.bits_per_pixel);
		close(fd);
		return -1;
	}
	fbsize = (size_t)line_length * (var.yoffset + var.yres);
	struct stat st;
	if (!device && (fstat(fd, &st) < 0 || (size_t)st.st_size < fbsize)) {
		say("%s: too small for %ux%u", path, var.xres, var.yres);
		close(fd);
		return -1;
	}
	fbmem = mmap(NULL, fbsize, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (device)
		ioctl(fd, FBIOBLANK, FB_BLANK_UNBLANK); /* harmless if it fails */
	close(fd);
	if (fbmem == MAP_FAILED) {
		say("%s: mmap: %s", path, strerror(errno));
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
	uint32_t last_rgb = 0xFFFFFFFF, last_v = 0;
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
			if (rgb != last_rgb) {
				last_rgb = rgb;
				last_v = chan((rgb >> 16) & 0xff, &var.red) | chan((rgb >> 8) & 0xff, &var.green) |
					 chan(rgb & 0xff, &var.blue) | chan(0xff, &var.transp);
			}
			if (var.bits_per_pixel == 32)
				((uint32_t *)row)[px] = last_v;
			else
				((uint16_t *)row)[px] = (uint16_t)last_v;
		}
	}
	msync(fbmem, fbsize, MS_ASYNC);
}

/* ---- pages ---- */
#define BG_ASK 0x151A22     /* the offer pages */
#define BG_CONFIRM 0x0B5D3B /* the confirmation and done pages: plainly different */
#define FG 0xF5F2EC
#define MODEL_FG 0xFFD35C
#define MUTED_ASK 0x9AA3B0
#define MUTED_CONFIRM 0xBFE3CF

enum kind { OFFER_PRO, OFFER_PLAIN, CONFIRM, DONE };
static const char *const model_word[2] = {"Creator5", "Creator5Pro"};
static const char *const model_name[2] = {"CREATOR 5", "CREATOR 5 PRO"};

static struct {
	enum kind kind;
	int model;          /* 1: Creator 5 Pro, 0: Creator 5 */
	long long drawn;    /* when the page was drawn (ms, monotonic) */
	long long len;      /* T_OFFER or T_CONFIRM */
	int n;              /* the seconds shown in the countdown */
} pg;

struct line { const char *s; int scale; uint32_t rgb; };

static void draw_lines(uint32_t bg, const struct line *l, int count)
{
	const int gap = 30;
	int total = -gap;
	for (int i = 0; i < count; i++)
		total += 7 * l[i].scale + gap;
	fill(0, 0, LW, LH, bg);
	int y = (LH - total) / 2;
	for (int i = 0; i < count; i++) {
		text_centred(y, l[i].s, l[i].scale, l[i].rgb);
		y += 7 * l[i].scale + gap;
	}
}

static void render(void)
{
	char count[48];
	switch (pg.kind) {
	case OFFER_PRO:
	case OFFER_PLAIN: {
		snprintf(count, sizeof(count), "THE OTHER MODEL IN %d SECOND%s", pg.n, pg.n == 1 ? "" : "S");
		if (pg.kind == OFFER_PRO) {
			const struct line l[] = {
				{"IS THIS PRINTER A", 4, FG},
				{"CREATOR 5 PRO?", 8, MODEL_FG},
				{"TOUCH THE SCREEN NOW FOR YES", 4, FG},
				{count, 3, MUTED_ASK},
			};
			draw_lines(BG_ASK, l, 4);
		} else {
			const struct line l[] = {
				{"IS THIS PRINTER A", 4, FG},
				{"CREATOR 5?", 8, MODEL_FG},
				{"NOT THE PRO", 4, FG},
				{"TOUCH THE SCREEN NOW FOR YES", 4, FG},
				{count, 3, MUTED_ASK},
			};
			draw_lines(BG_ASK, l, 5);
		}
		break;
	}
	case CONFIRM: {
		snprintf(count, sizeof(count), "BACK TO THE QUESTION IN %d SECOND%s", pg.n, pg.n == 1 ? "" : "S");
		const struct line l[] = {
			{"YOU CHOSE", 4, FG},
			{model_name[pg.model], 8, MODEL_FG},
			{"TOUCH THE SCREEN AGAIN TO CONFIRM", 3, FG},
			{"DO NOTHING TO CHOOSE AGAIN", 3, FG},
			{count, 3, MUTED_CONFIRM},
		};
		draw_lines(BG_CONFIRM, l, 5);
		break;
	}
	case DONE: {
		const struct line l[] = {
			{model_name[pg.model], 8, MODEL_FG},
			{"THANK YOU", 4, FG},
		};
		draw_lines(BG_CONFIRM, l, 2);
		break;
	}
	}
	fb_show();
}

static int counting; /* a press that counts for the page on show is held */

/* A new page: drawn, then its stderr line; its times run from the drawing. */
static void show(enum kind kind, int model)
{
	pg.kind = kind;
	pg.model = kind == OFFER_PRO ? 1 : kind == OFFER_PLAIN ? 0 : model;
	pg.len = kind == CONFIRM ? T_CONFIRM_MS : T_OFFER_MS;
	pg.n = (int)(pg.len / 1000);
	counting = 0;
	render();
	pg.drawn = now_ms();
	switch (kind) {
	case OFFER_PRO:
	case OFFER_PLAIN:
		say("offering %s", model_word[pg.model]);
		break;
	case CONFIRM:
		say("confirm %s", model_word[pg.model]);
		break;
	case DONE:
		say("chosen %s", model_word[pg.model]);
		printf("%s\n", model_word[pg.model]);
		fflush(stdout);
		exit(0);
	}
}

/* Time: a page whose time has run out changes unless a counting press holds it; the
 * countdown is redrawn when its whole seconds change. */
static void tick(void)
{
	long long now = now_ms(), due = pg.drawn + pg.len;
	if (now >= due) {
		if (counting)
			return; /* held: stays as drawn until the release */
		show(pg.kind == OFFER_PRO ? OFFER_PLAIN : OFFER_PRO, 0);
		return;
	}
	int n = (int)((due - now + 999) / 1000);
	if (n < 1)
		n = 1;
	if (n != pg.n) {
		pg.n = n;
		render(); /* a redraw, not a new page */
	}
}

/* The next moment tick() has something to do; -1: none (held). */
static long long next_wake(void)
{
	long long due = pg.drawn + pg.len;
	if (now_ms() >= due)
		return counting ? -1 : due;
	return due - (long long)(pg.n - 1) * 1000;
}

/* ---- touch ---- */
static int touched; /* one state for all devices */

static void press_or_release(int down, long long t)
{
	if (down) {
		if (touched)
			return;
		touched = 1;
		if (t >= pg.drawn + SETTLE_MS)
			counting = 1;
		return;
	}
	if (!touched)
		return;
	touched = 0;
	if (!counting)
		return;
	counting = 0;
	if (pg.kind == CONFIRM)
		show(DONE, pg.model);
	else
		show(CONFIRM, pg.model);
}

static void on_event(const struct input_event *e, long long t)
{
	if (e->type == EV_KEY && e->code == BTN_TOUCH && (e->value == 0 || e->value == 1))
		press_or_release(e->value, t);
	else if (e->type == EV_ABS && e->code == ABS_MT_TRACKING_ID)
		press_or_release(e->value >= 0, t);
	/* everything else, positions included, is ignored */
}

#define MAXDEV 16
static struct dev {
	int fd;
	int test;  /* the OCFS_TOUCH file: read every FILE_POLL_MS, kept at its end */
	unsigned char part[sizeof(struct input_event)];
	size_t partlen;
} devs[MAXDEV];
static int ndev;

static int bit(const unsigned long *a, int n) { return (a[n / (8 * sizeof(long))] >> (n % (8 * sizeof(long)))) & 1; }

static void add_dev(const char *path, int test)
{
	if (ndev >= MAXDEV)
		return;
	int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0)
		return;
	if (!test) { /* /dev/input/event*: only devices that report EV_ABS */
		unsigned long ev[(EV_MAX + 1 + 8 * sizeof(long) - 1) / (8 * sizeof(long))] = {0};
		if (ioctl(fd, EVIOCGBIT(0, sizeof(ev)), ev) < 0 || !bit(ev, EV_ABS)) {
			close(fd);
			return;
		}
	}
	devs[ndev].fd = fd;
	devs[ndev].test = test;
	devs[ndev].partlen = 0;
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

/* Read what device I has; returns 0 if it is to be dropped. */
static int read_dev(struct dev *d)
{
	for (;;) {
		struct input_event ev[64];
		unsigned char *raw = (unsigned char *)ev;
		memcpy(raw, d->part, d->partlen);
		ssize_t n = read(d->fd, raw + d->partlen, sizeof(ev) - d->partlen);
		long long t = now_ms(); /* an event's time: when it is read */
		if (n < 0) {
			if (errno == EINTR)
				continue;
			return errno == EAGAIN || errno == EWOULDBLOCK;
		}
		if (n == 0)
			return d->test; /* the test file at its end: tried again later */
		size_t have = d->partlen + (size_t)n, whole = have / sizeof(ev[0]);
		d->partlen = have - whole * sizeof(ev[0]);
		memcpy(d->part, raw + whole * sizeof(ev[0]), d->partlen);
		for (size_t k = 0; k < whole; k++)
			on_event(&ev[k], t);
		if (have < sizeof(ev))
			return 1;
	}
}

int main(int argc, char **argv)
{
	(void)argv;
	if (argc > 1) {
		say("usage: ocfs-ask-model (no arguments; prints Creator5 or Creator5Pro once confirmed)");
		return 1;
	}
	if (fb_open() < 0)
		return 2;
	touch_open();
	long long next_scan = now_ms() + RESCAN_MS;
	if (ndev == 0)
		say("no touch device yet; waiting");
	show(OFFER_PRO, 1);
	for (;;) {
		tick();
		long long wake = next_wake(), now = now_ms();
		if (ndev == 0 && (wake < 0 || next_scan < wake))
			wake = next_scan;
		int timeout = wake < 0 ? -1 : wake > now ? (int)(wake - now) : 0;
		struct pollfd pfd[MAXDEV];
		int np = 0, map[MAXDEV], test = 0;
		for (int i = 0; i < ndev; i++) {
			if (devs[i].test) {
				test = 1;
				continue;
			}
			pfd[np].fd = devs[i].fd;
			pfd[np].events = POLLIN;
			map[np++] = i;
		}
		if (test && (timeout < 0 || timeout > FILE_POLL_MS))
			timeout = FILE_POLL_MS;
		int r = poll(pfd, (nfds_t)np, timeout);
		tick(); /* a page past its time changes before more input is read */
		int keep[MAXDEV];
		for (int i = 0; i < ndev; i++)
			keep[i] = 1;
		for (int k = 0; r > 0 && k < np; k++)
			if (pfd[k].revents)
				keep[map[k]] = read_dev(&devs[map[k]]);
		for (int i = 0; i < ndev; i++)
			if (devs[i].test)
				keep[i] = read_dev(&devs[i]);
		int j = 0;
		for (int i = 0; i < ndev; i++) {
			if (keep[i])
				devs[j++] = devs[i];
			else
				close(devs[i].fd); /* an error or end of file: no longer watched */
		}
		if (j == 0 && ndev > 0) {
			/* the last device went away: its touch can never be released, so it is
			 * forgotten and holds no page (QUESTIONS.md Q15, interim) */
			touched = 0;
			counting = 0;
		}
		ndev = j;
		if (ndev == 0 && now_ms() >= next_scan) {
			touch_open(); /* silently, every second while there is none */
			next_scan = now_ms() + RESCAN_MS;
		}
	}
}
