/* SPDX-License-Identifier: MIT
   A small timing and self-check program for the toolchain (toolchain/README.md): the
   kernels of tune.c over fixed data, each timed, each result compared with the value the
   same code gives on any correct machine (the expected values are computed by this same
   program built for the build machine: `bench --expect`).  Linked statically; it needs
   nothing on the machine it runs on but a Linux kernel.

     bench [ROUNDS]        prints one line per kernel: name, milliseconds, ok|WRONG
     bench --expect        prints the results only (for making expect.h)

   Exit 0 when every result is the expected one.  */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "expect.h"

uint32_t sum_mix (const uint32_t *, size_t);
double int_to_double_sum (const int *, size_t);
double dot (const double *, const double *, size_t);
unsigned count_if (const unsigned char *, size_t, unsigned char);
struct node { struct node *next; int v; };
int walk (const struct node *);
void saxpy_i (int *, const int *, int, size_t);
uint32_t isqrt (uint64_t);
void axpby (double *restrict, const double *restrict, const double *restrict, size_t);
uint32_t interp (const unsigned char *, size_t, uint32_t);

#define N 65536
static uint32_t u[N];
static int in[N], out[N];
static double da[N], db[N], dc[N];
static unsigned char by[N];
static struct node nodes[N];

static uint32_t rnd_state = 12345;
static uint32_t rnd (void)
{
  rnd_state ^= rnd_state << 13;
  rnd_state ^= rnd_state >> 17;
  rnd_state ^= rnd_state << 5;
  return rnd_state;
}

static double now_ms (void)
{
  struct timespec t;
  clock_gettime (CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

/* every kernel's result folded into 64 bits; doubles by their bit pattern (the sums are
   of values exact in binary, in a fixed order: the same bits on every correct machine) */
static uint64_t bits (double d) { uint64_t b; memcpy (&b, &d, 8); return b; }

static uint64_t k_sum_mix (int r) { uint64_t s = 0; while (r--) s += sum_mix (u, N); return s; }
static uint64_t k_i2d (int r) { uint64_t s = 0; while (r--) s ^= bits (int_to_double_sum (in, N)) + r; return s; }
static uint64_t k_dot (int r) { uint64_t s = 0; while (r--) s ^= bits (dot (da, db, N)) + r; return s; }
static uint64_t k_count (int r) { uint64_t s = 0; while (r--) s += count_if (by, N, (unsigned char) (r * 7)); return s; }
static uint64_t k_walk (int r) { uint64_t s = 0; while (r--) s += (uint32_t) walk (&nodes[0]); return s; }
static uint64_t k_saxpy (int r)
{
  memset (out, 0, sizeof out);
  while (r--) saxpy_i (out, in, r | 1, N);
  return sum_mix ((const uint32_t *) out, N);
}
static uint64_t k_isqrt (int r)
{
  uint64_t s = 0;
  while (r--)
    for (int i = 0; i < 4096; i++)
      s += isqrt ((uint64_t) u[i] * u[i + 1] + r);
  return s;
}

static uint64_t k_axpby (int r)
{
  uint64_t s = 0;
  memset (dc, 0, sizeof dc);
  while (r--) axpby (dc, da, db, N);
  for (int i = 0; i < N; i++) s = ((s << 7) | (s >> 57)) ^ (bits (dc[i]) >> 20) ^ bits (dc[i]);
  return s;
}
static uint64_t k_interp (int r) { uint64_t s = 0; while (r--) s += interp (by, N, (uint32_t) r); return s; }

static const struct { const char *name; uint64_t (*f) (int); } K[] = {
  { "sum_mix", k_sum_mix }, { "int_to_double", k_i2d }, { "dot", k_dot },
  { "count_if", k_count }, { "walk", k_walk }, { "saxpy_i", k_saxpy }, { "isqrt", k_isqrt },
  { "axpby", k_axpby }, { "interp", k_interp },
};
#define NK (sizeof K / sizeof K[0])

int main (int argc, char **argv)
{
  int expect = argc > 1 && !strcmp (argv[1], "--expect");
  int rounds = (argc > 1 && !expect) ? atoi (argv[1]) : EXPECT_ROUNDS;
  int bad = 0;

  for (int i = 0; i < N; i++)
    {
      u[i] = rnd ();
      in[i] = (int) (rnd () >> 12) - 500000;
      da[i] = (double) ((int) (rnd () >> 20) - 2048) / 64.0;
      db[i] = (double) ((int) (rnd () >> 22) - 512) / 16.0;
      by[i] = (unsigned char) rnd ();
    }
  /* a list through all nodes in a scattered order */
  {
    uint32_t at = 0;
    for (int i = 0; i < N; i++)
      {
	uint32_t next = (at + 40503u) & (N - 1);   /* odd step: visits every node */
	nodes[at].v = (int) (rnd () >> 16);
	nodes[at].next = i == N - 1 ? 0 : &nodes[next];
	at = next;
      }
  }

  for (unsigned k = 0; k < NK; k++)
    {
      double t0 = now_ms ();
      uint64_t r = K[k].f (rounds);
      double t1 = now_ms ();
      if (expect)
	printf ("  0x%016llxULL, /* %s */\n", (unsigned long long) r, K[k].name);
      else
	{
	  int ok = rounds != EXPECT_ROUNDS || r == expected[k];
	  printf ("%-14s %9.1f ms  %s\n", K[k].name, t1 - t0,
		  rounds != EXPECT_ROUNDS ? "(not checked: other rounds)" : ok ? "ok" : "WRONG");
	  bad |= !ok;
	}
    }
  return bad;
}
