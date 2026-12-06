/* SPDX-License-Identifier: MIT
   Small functions for looking at what -march=xburst2 changes in the generated code
   (toolchain/README.md): compiled with -O2 by Ingenic's prebuilt GCC 12 and by the port,
   and by the port for mips32r2, mips32r5 and xburst2.  Also the kernels of the timing
   run (bench.c).  */
#include <stddef.h>
#include <stdint.h>

/* integer: a checksum with a multiply and a shift per element */
uint32_t sum_mix (const uint32_t *p, size_t n)
{
  uint32_t s = 0;
  for (size_t i = 0; i < n; i++)
    s = (s << 5) + s + p[i] * 2654435761u;
  return s;
}

/* loads feeding int-to-double conversions (the lwc1 pair rule) */
double int_to_double_sum (const int *p, size_t n)
{
  double s = 0;
  for (size_t i = 0; i < n; i++)
    s += (double) p[i];
  return s;
}

/* floating point: a dot product */
double dot (const double *a, const double *b, size_t n)
{
  double s = 0;
  for (size_t i = 0; i < n; i++)
    s += a[i] * b[i];
  return s;
}

/* branches: counts with a test that is hard to predict */
unsigned count_if (const unsigned char *p, size_t n, unsigned char k)
{
  unsigned c = 0;
  for (size_t i = 0; i < n; i++)
    if (p[i] > k && (p[i] & 3) != 1)
      c++;
  return c;
}

/* pointer chasing: loads on the critical path */
struct node { struct node *next; int v; };
int walk (const struct node *n)
{
  int s = 0;
  while (n)
    {
      s += n->v;
      n = n->next;
    }
  return s;
}

/* load, compute, store: the two-pipe case */
void saxpy_i (int *y, const int *x, int a, size_t n)
{
  for (size_t i = 0; i < n; i++)
    y[i] += a * x[i];
}

/* a step-timing kernel like Klipper's: integer square root by iteration */
uint32_t isqrt (uint64_t v)
{
  uint64_t r = 0, b = (uint64_t) 1 << 62;
  while (b > v)
    b >>= 2;
  while (b)
    {
      if (v >= r + b)
	{
	  v -= r + b;
	  r = (r >> 1) + b;
	}
      else
	r >>= 1;
      b >>= 2;
    }
  return (uint32_t) r;
}
