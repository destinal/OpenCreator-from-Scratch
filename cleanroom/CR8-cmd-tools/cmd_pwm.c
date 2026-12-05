// SPDX-License-Identifier: MIT
/*
 * cmd_pwm: drive one of the X2600's PWM outputs by pin name, from separate invocations
 * (OCFS clean-room part CR8, cleanroom/CR8-cmd-tools.md; Kalico's creator5_beeper runs it for
 * the Creator 5's buzzer on PC12).
 *
 *   cmd_pwm config <pin> freq=<hz> max_level=<n> [active_level=0|1] [accuracy_priority=freq|levels]
 *   cmd_pwm set_level <pin> <level>
 *   cmd_pwm get_level <pin>
 *   cmd_pwm set_wc <pin> <high> <low>
 *   cmd_pwm set_prescale <pin> <prescale>
 *   cmd_pwm enable_channels <pin>      output on (the channel stays claimed)
 *   cmd_pwm disable_channels <pin>     output off (the channel stays claimed)
 *   cmd_pwm disable <pin>              output off, channel released
 *   cmd_pwm -h | --help
 *
 * Behaviour as amendment A1 of the specification describes the stock channel: counts are
 * ticks of 384 MHz / prescale (verified); config's freq is the output frequency (period
 * floor(384 MHz / freq) at prescale 1, or a larger prescale when that does not fit 16 bits);
 * set_level switches the output on; config fails while the output is on. Works through the
 * kernel's PWM class (/sys/class/pwm/pwmchipN/pwmM): counts are turned into nanoseconds,
 * rounded up so a kernel that truncates gets the same tick counts. The claimed state lives in
 * /run/cmd_pwm/<pin> so invocations agree.
 * Exit 0 on success, 1 on a usage error, 2 on a driver or state error (message on stderr).
 *
 * Environment (for tests): OCFS_PWM_SYSFS (default /sys/class/pwm), OCFS_PWM_STATE
 * (default /run/cmd_pwm).
 */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

#define BASE_CLOCK 384000000ull

static const char *sysfs = "/sys/class/pwm";
static const char *statedir = "/run/cmd_pwm";

struct state {
	unsigned long long freq;
	unsigned max_level, level;
	int active_level;
	char priority[16];
	unsigned prescale;
	unsigned long high, low;
	unsigned long config_period; /* the period config chose, in ticks */
	int enabled;
};

static void usage(FILE *out)
{
	fputs("usage: cmd_pwm config <pin> freq=<hz> max_level=<n> [active_level=0|1] "
	      "[accuracy_priority=freq|levels]\n"
	      "       cmd_pwm set_level <pin> <level>\n"
	      "       cmd_pwm get_level <pin>\n"
	      "       cmd_pwm set_wc <pin> <high> <low>\n"
	      "       cmd_pwm set_prescale <pin> <prescale>\n"
	      "       cmd_pwm enable_channels <pin>\n"
	      "       cmd_pwm disable_channels <pin>\n"
	      "       cmd_pwm disable <pin>\n"
	      "<pin>: an Ingenic pin name with a PWM function, such as pc12\n", out);
}

static int usage_error(const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	fputs("cmd_pwm: ", stderr);
	vfprintf(stderr, fmt, ap);
	fputc('\n', stderr);
	va_end(ap);
	usage(stderr);
	return 1;
}

static int error(const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	fputs("cmd_pwm: ", stderr);
	vfprintf(stderr, fmt, ap);
	fputc('\n', stderr);
	va_end(ap);
	return 2;
}

/* X2600 pins with a PWM function and their channels (Ingenic's x2600-pinctrl.dtsi, GPL-2.0) */
static int channel_of(const char *pin)
{
	static const struct { char port; int first, last, channel; } map[] = {
		{'b', 12, 19, 0}, /* pb12..pb19: channels 0..7 */
		{'c', 7, 14, 8},  /* pc7..pc14: channels 8..15 */
		{'e', 2, 2, 10},  /* pe2: channel 10 */
	};
	char port;
	int num, end = 0;
	if (sscanf(pin, "p%c%d%n", &port, &num, &end) != 2 || pin[end] || port < 'a' || port > 'e' ||
	    num < 0 || num > 31)
		return -2;
	for (size_t i = 0; i < sizeof(map) / sizeof(map[0]); i++)
		if (map[i].port == port && num >= map[i].first && num <= map[i].last)
			return map[i].channel + num - map[i].first;
	return -1;
}

static int parse_uint(const char *s, unsigned long long max, unsigned long long *out)
{
	char *end;
	if (!*s || *s == '-')
		return -1;
	errno = 0;
	unsigned long long v = strtoull(s, &end, 0);
	if (errno || *end || v > max)
		return -1;
	*out = v;
	return 0;
}

/* ---- sysfs ---- */
static char chip[512];

static int read_text(const char *path, char *buf, size_t len)
{
	FILE *f = fopen(path, "r");
	if (!f)
		return -1;
	size_t n = fread(buf, 1, len - 1, f);
	fclose(f);
	buf[n] = 0;
	while (n && (buf[n - 1] == '\n' || buf[n - 1] == ' '))
		buf[--n] = 0;
	return 0;
}

static int write_text(const char *path, const char *text)
{
	int fd = open(path, O_WRONLY | O_TRUNC); /* O_TRUNC: no effect on sysfs, needed for test files */
	if (fd < 0)
		return -1;
	ssize_t n = write(fd, text, strlen(text));
	int saved = errno;
	close(fd);
	errno = saved;
	return n == (ssize_t)strlen(text) ? 0 : -1;
}

/* The X2600's PWM controller: the chip whose device tree node is ingenic,x2600-pwm, else the
 * only chip with at least 16 channels. */
static int find_chip(void)
{
	DIR *d = opendir(sysfs);
	if (!d)
		return error("no PWM class at %s (kernel without CONFIG_PWM_SYSFS?)", sysfs);
	struct dirent *e;
	char path[700], buf[256], fallback[512] = "";
	int found = 0;
	while ((e = readdir(d))) {
		if (strncmp(e->d_name, "pwmchip", 7))
			continue;
		snprintf(path, sizeof(path), "%s/%s/device/of_node/compatible", sysfs, e->d_name);
		FILE *f = fopen(path, "r");
		if (f) {
			size_t n = fread(buf, 1, sizeof(buf) - 1, f);
			fclose(f);
			for (size_t i = 0; i < n; i++)
				if (!buf[i])
					buf[i] = ' ';
			buf[n] = 0;
			if (strstr(buf, "ingenic,x2600-pwm")) {
				snprintf(chip, sizeof(chip), "%s/%s", sysfs, e->d_name);
				found = 1;
				break;
			}
		}
		snprintf(path, sizeof(path), "%s/%s/npwm", sysfs, e->d_name);
		if (read_text(path, buf, sizeof(buf)) == 0 && atoi(buf) >= 16 && !fallback[0])
			snprintf(fallback, sizeof(fallback), "%s/%s", sysfs, e->d_name);
	}
	closedir(d);
	if (!found && fallback[0]) {
		snprintf(chip, sizeof(chip), "%s", fallback);
		found = 1;
	}
	return found ? 0 : error("no X2600 PWM controller under %s", sysfs);
}

static int attr_path(char *out, size_t len, int ch, const char *attr)
{
	return snprintf(out, len, "%s/pwm%d/%s", chip, ch, attr) >= (int)len ? -1 : 0;
}

static int set_attr(int ch, const char *attr, unsigned long long v)
{
	char path[600], text[32];
	attr_path(path, sizeof(path), ch, attr);
	snprintf(text, sizeof(text), "%llu", v);
	if (write_text(path, text) < 0)
		return error("writing %s to %s: %s", text, path, strerror(errno));
	return 0;
}

static int exported(int ch)
{
	char path[600];
	struct stat st;
	attr_path(path, sizeof(path), ch, "period");
	return stat(path, &st) == 0;
}

static int do_export(int ch)
{
	char path[600], text[16];
	if (exported(ch))
		return 0;
	snprintf(path, sizeof(path), "%s/export", chip);
	snprintf(text, sizeof(text), "%d", ch);
	if (write_text(path, text) < 0 && errno != EBUSY)
		return error("cannot claim PWM channel %d: %s", ch, strerror(errno));
	for (int i = 0; i < 50 && !exported(ch); i++)
		usleep(10000);
	return exported(ch) ? 0 : error("PWM channel %d did not appear after export", ch);
}

static void do_unexport(int ch)
{
	char path[600], text[16];
	if (!exported(ch))
		return;
	snprintf(path, sizeof(path), "%s/unexport", chip);
	snprintf(text, sizeof(text), "%d", ch);
	write_text(path, text);
}

static unsigned long long ticks_ns(unsigned long long ticks, unsigned prescale)
{
	return (ticks * prescale * 1000000000ull + BASE_CLOCK - 1) / BASE_CLOCK;
}

/* Program period and duty from the counts; the kernel wants duty <= period at every step. */
static int apply(int ch, const struct state *s)
{
	unsigned long long total = (unsigned long long)s->high + s->low;
	if (total == 0)
		return 0;
	char path[600], buf[64];
	unsigned long long cur_period = 0, cur_duty = 0;
	attr_path(path, sizeof(path), ch, "period");
	if (read_text(path, buf, sizeof(buf)) == 0)
		cur_period = strtoull(buf, NULL, 10);
	attr_path(path, sizeof(path), ch, "duty_cycle");
	if (read_text(path, buf, sizeof(buf)) == 0)
		cur_duty = strtoull(buf, NULL, 10);

	unsigned long long period = ticks_ns(total, s->prescale);
	unsigned long long duty = ticks_ns(s->high, s->prescale);
	/* a steady level (no low or no high time): a period the driver surely takes, no edges */
	if (s->low == 0 || s->high == 0) {
		period = cur_period >= 1000 ? cur_period : 1000000;
		duty = s->low == 0 ? period : 0;
	}
	if (period >= cur_duty) {
		if (set_attr(ch, "period", period) || set_attr(ch, "duty_cycle", duty))
			return 2;
	} else {
		if (set_attr(ch, "duty_cycle", duty) || set_attr(ch, "period", period))
			return 2;
	}
	return 0;
}

/* ---- state ---- */
static char statefile[600];

static int load(struct state *s)
{
	FILE *f = fopen(statefile, "r");
	if (!f)
		return -1;
	memset(s, 0, sizeof(*s));
	char key[32], val[64];
	while (fscanf(f, "%31[^=]=%63s\n", key, val) == 2) {
		if (!strcmp(key, "freq")) s->freq = strtoull(val, NULL, 10);
		else if (!strcmp(key, "max_level")) s->max_level = (unsigned)strtoul(val, NULL, 10);
		else if (!strcmp(key, "level")) s->level = (unsigned)strtoul(val, NULL, 10);
		else if (!strcmp(key, "active_level")) s->active_level = atoi(val);
		else if (!strcmp(key, "accuracy_priority")) snprintf(s->priority, sizeof(s->priority), "%.15s", val);
		else if (!strcmp(key, "prescale")) s->prescale = (unsigned)strtoul(val, NULL, 10);
		else if (!strcmp(key, "high")) s->high = strtoul(val, NULL, 10);
		else if (!strcmp(key, "low")) s->low = strtoul(val, NULL, 10);
		else if (!strcmp(key, "enabled")) s->enabled = atoi(val);
		else if (!strcmp(key, "config_period")) s->config_period = strtoul(val, NULL, 10);
	}
	fclose(f);
	if (!s->prescale)
		s->prescale = 1;
	return 0;
}

static int save(const struct state *s)
{
	char tmp[700];
	snprintf(tmp, sizeof(tmp), "%s.tmp", statefile);
	FILE *f = fopen(tmp, "w");
	if (!f)
		return error("cannot write %s: %s", tmp, strerror(errno));
	fprintf(f, "freq=%llu\nmax_level=%u\nlevel=%u\nactive_level=%d\naccuracy_priority=%s\n"
		   "prescale=%u\nhigh=%lu\nlow=%lu\nconfig_period=%lu\nenabled=%d\n",
		s->freq, s->max_level, s->level, s->active_level, s->priority[0] ? s->priority : "freq",
		s->prescale, s->high, s->low, s->config_period, s->enabled);
	if (fclose(f) != 0 || rename(tmp, statefile) < 0)
		return error("cannot write %s: %s", statefile, strerror(errno));
	return 0;
}

int main(int argc, char **argv)
{
	if (argc < 2)
		return usage_error("no command");
	const char *cmd = argv[1];
	if (!strcmp(cmd, "-h") || !strcmp(cmd, "--help")) {
		usage(stdout);
		return 0;
	}
	static const struct { const char *name; int min, max; } cmds[] = {
		{"config", 5, 7}, {"set_level", 4, 4}, {"get_level", 3, 3}, {"set_wc", 5, 5},
		{"set_prescale", 4, 4}, {"enable_channels", 3, 3}, {"disable_channels", 3, 3},
		{"disable", 3, 3},
	};
	int known = 0;
	for (size_t i = 0; i < sizeof(cmds) / sizeof(cmds[0]); i++)
		if (!strcmp(cmd, cmds[i].name)) {
			known = 1;
			if (argc < cmds[i].min || argc > cmds[i].max)
				return usage_error("wrong number of arguments for %s", cmd);
		}
	if (!known)
		return usage_error("unknown command %s", cmd);
	const char *pin = argv[2];
	int ch = channel_of(pin);
	if (ch == -2)
		return usage_error("bad pin name %s (expected like pc12)", pin);
	if (ch < 0)
		return error("pin %s has no PWM function", pin);

	if (getenv("OCFS_PWM_SYSFS"))
		sysfs = getenv("OCFS_PWM_SYSFS");
	if (getenv("OCFS_PWM_STATE"))
		statedir = getenv("OCFS_PWM_STATE");

	/* arguments first: a usage error touches nothing */
	unsigned long long a = 0, b = 0, freq = 0, max_level = 0, active = 1;
	const char *priority = "freq";
	if (!strcmp(cmd, "config")) {
		for (int i = 3; i < argc; i++) {
			const char *eq = strchr(argv[i], '=');
			if (!eq)
				return usage_error("expected key=value, got %s", argv[i]);
			size_t k = (size_t)(eq - argv[i]);
			const char *v = eq + 1;
			if (k == 4 && !strncmp(argv[i], "freq", 4)) {
				if (parse_uint(v, 1000000000ull, &freq) || !freq)
					return usage_error("bad freq %s", v);
			} else if (k == 9 && !strncmp(argv[i], "max_level", 9)) {
				if (parse_uint(v, 65534, &max_level) || !max_level)
					return usage_error("bad max_level %s (1..65534)", v);
			} else if (k == 12 && !strncmp(argv[i], "active_level", 12)) {
				if (parse_uint(v, 1, &active))
					return usage_error("bad active_level %s", v);
			} else if (k == 17 && !strncmp(argv[i], "accuracy_priority", 17)) {
				if (strcmp(v, "freq") && strcmp(v, "levels"))
					return usage_error("bad accuracy_priority %s", v);
				priority = v;
			} else
				return usage_error("unknown option %s", argv[i]);
		}
		if (!freq || !max_level)
			return usage_error("config needs freq= and max_level=");
	} else if (!strcmp(cmd, "set_level") || !strcmp(cmd, "set_prescale")) {
		if (parse_uint(argv[3], 0xFFFFFFFFull, &a))
			return usage_error("bad number %s", argv[3]);
		if (!strcmp(cmd, "set_prescale")) {
			if (a < 1)
				return usage_error("prescale must be 1..65535");
			if (a > 65535)
				a = 65535; /* larger is clipped */
		}
	} else if (!strcmp(cmd, "set_wc")) {
		if (parse_uint(argv[3], 65535, &a) || parse_uint(argv[4], 65535, &b))
			return usage_error("bad counts %s %s (16 bits each)", argv[3], argv[4]);
		if (a + b == 0)
			return usage_error("high + low must not be 0");
	}

	if (mkdir(statedir, 0755) < 0 && errno != EEXIST)
		return error("cannot create %s: %s", statedir, strerror(errno));
	snprintf(statefile, sizeof(statefile), "%s/%s", statedir, pin);
	char lockpath[700];
	snprintf(lockpath, sizeof(lockpath), "%s/.lock", statedir);
	int lock = open(lockpath, O_RDWR | O_CREAT, 0644);
	if (lock >= 0)
		flock(lock, LOCK_EX);
	int rc = find_chip();
	if (rc)
		return rc;

	struct state s;
	int claimed = load(&s) == 0;

	if (!strcmp(cmd, "disable")) {
		if (exported(ch)) {
			char path[600];
			attr_path(path, sizeof(path), ch, "enable");
			write_text(path, "0");
		}
		do_unexport(ch);
		unlink(statefile);
		return 0;
	}
	if (!strcmp(cmd, "config")) {
		if (claimed && s.enabled)
			return error("%s: the output is on (EPERM): disable_channels or disable it first", pin);
		unsigned long long period = BASE_CLOCK / freq, p = 1;
		if (period > 65535) {
			p = period / 65535 + 1;
			period = BASE_CLOCK / p / freq;
		}
		if (p > 65535 || period == 0)
			return usage_error("freq=%llu cannot be made from 384 MHz", freq);
		if (!strcmp(priority, "levels") && period >= max_level)
			period -= period % max_level;
		if ((rc = do_export(ch)))
			return rc;
		memset(&s, 0, sizeof(s));
		s.freq = freq;
		s.max_level = (unsigned)max_level;
		s.active_level = (int)active;
		snprintf(s.priority, sizeof(s.priority), "%.15s", priority);
		s.prescale = (unsigned)p;
		s.config_period = (unsigned long)period;
		s.low = s.config_period; /* idle until set_level or set_wc */
		char path[600];
		attr_path(path, sizeof(path), ch, "enable");
		write_text(path, "0");
		attr_path(path, sizeof(path), ch, "polarity");
		if (write_text(path, active ? "normal" : "inversed") < 0 && !active) {
			do_unexport(ch);
			return error("cannot set polarity of %s: %s", pin, strerror(errno));
		}
		return save(&s);
	}
	if (!claimed)
		return error("%s is not configured: run cmd_pwm config first", pin);
	if (!strcmp(cmd, "get_level")) {
		/* as stock computes it: high count x max_level / the period config chose */
		printf("%llu\n", s.config_period ? (unsigned long long)s.high * s.max_level / s.config_period : 0ull);
		return 0;
	}
	if (!strcmp(cmd, "set_level")) {
		if (a > s.max_level)
			return usage_error("level %llu is above max_level %u", a, s.max_level);
		s.level = (unsigned)a;
		s.high = (unsigned long)((unsigned long long)a * s.config_period / s.max_level);
		if (a > 0 && s.high == 0)
			s.high = 1;
		if (a == s.max_level)
			s.high = s.config_period; /* steadily active */
		s.low = s.config_period - s.high;
		/* set_level switches the output on */
		if ((rc = apply(ch, &s)) || (rc = set_attr(ch, "enable", 1)))
			return rc;
		s.enabled = 1;
		return save(&s);
	} else if (!strcmp(cmd, "set_wc")) {
		s.high = (unsigned long)a;
		s.low = (unsigned long)b;
	} else if (!strcmp(cmd, "set_prescale")) {
		s.prescale = (unsigned)a;
	} else if (!strcmp(cmd, "enable_channels") || !strcmp(cmd, "disable_channels")) {
		int on = !strcmp(cmd, "enable_channels");
		if (on && (rc = apply(ch, &s)))
			return rc;
		if ((rc = set_attr(ch, "enable", (unsigned long long)on)))
			return rc;
		s.enabled = on;
		return save(&s);
	}
	if ((rc = apply(ch, &s)))
		return rc;
	return save(&s);
}
