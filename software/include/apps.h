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

/* AP02 metadata is extracted by build_app.py, not loaded into DMEM. */
#define TINYOS_DEVICES(mask) \
    _Static_assert(((mask) & ~DEV_ALL) == 0, "invalid device mask"); \
    static const unsigned char tinyos_devices \
    __attribute__((used, section(".tinyos.resources"))) = (mask)
static inline int device_acquire(unsigned mask) { return req(ACQUIRE, mask); }
static inline int device_release(unsigned mask) { return req(RELEASE, mask); }
static inline int led_write(unsigned v) { return req(LED, v); }
static inline int seg_write(unsigned v) { return req(SEG, v); }

enum { ALGORITHM, SYSCALL, CONTEXT, MEMORY, N = 64, ROUNDS = 5 };
struct sample { unsigned cycles, retired, overhead, check; };
extern struct sample results[ROUNDS];
extern volatile unsigned bench_done;
unsigned sort_digits(unsigned input, unsigned desc);
int receive_app(int bank, const char *name);

#endif
