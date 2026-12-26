#ifndef TINYOS_APPS_H
#define TINYOS_APPS_H

#include "abi.h"

/* The dispatcher preserves the input registers except for a1:a0 results. */
static inline int call(unsigned n, unsigned x, unsigned y)
{
    register unsigned a0 __asm__("a0") = x;
    register unsigned a1 __asm__("a1") = y;
    register unsigned a7 __asm__("a7") = n;
    __asm__ volatile ("ecall" : "+r"(a0), "+r"(a1) : "r"(a7) : "memory");
    return (int)a0;
}

static inline int req(unsigned n, unsigned x) { return call(n, x, 0); }
static inline void yield(void) { req(YIELD, 0); }

enum { ALGORITHM, SYSCALL, CONTEXT, MEMORY, N = 64, ROUNDS = 5 };
struct sample { unsigned cycles, retired, overhead, check; };
extern struct sample results[ROUNDS];
extern volatile unsigned bench_done;
unsigned sort_digits(unsigned input, unsigned desc);
unsigned count_primes(unsigned limit);
int receive_app(void);
/* Only the Shell reads these, and only while app_bytes is nonzero. */
extern unsigned app_data_bytes, app_crc;

#endif
