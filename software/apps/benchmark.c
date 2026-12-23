#include "apps.h"

typedef unsigned long long counter;
struct sample results[ROUNDS];
volatile unsigned bench_done;
static volatile unsigned memory[N];
static volatile unsigned input = 0xa372;

#define COUNTER(fn, csr) \
static counter fn(void) \
{ \
    unsigned hi, lo, end; \
    do { \
        __asm__ volatile ("csrr %0, " #csr "h\n" \
                          "csrr %1, " #csr "\n" \
                          "csrr %2, " #csr "h" \
                          : "=r"(hi), "=r"(lo), "=r"(end) :: "memory"); \
    } while (hi != end); \
    return ((counter)hi << 32) | lo; \
}
COUNTER(cycles, mcycle)
COUNTER(retired, minstret)

/* Read both counters in the same order for the work and the empty loop.
 * Even the last YIELD must return here before the stop snapshot is taken. */
static void measure(unsigned mode, unsigned empty, struct sample *out)
{
    unsigned sum = 0;
    unsigned pid = req(GETPID, 0);
    counter c = cycles(), i = retired();
    if (empty) {
        for (unsigned j = 0; j < N; ++j) __asm__ volatile ("" ::: "memory");
        if (mode == MEMORY)
            for (unsigned j = 0; j < N; ++j) __asm__ volatile ("" ::: "memory");
    } else if (mode == MEMORY) {
        for (unsigned j = 0; j < N; ++j) memory[j] = j;
        for (unsigned j = 0; j < N; ++j) sum += memory[j];
    } else {
        for (unsigned j = 0; j < N; ++j) {
            if (mode == ALGORITHM) sum += sort_digits(input, 0);
            else if (mode == SYSCALL) sum += req(GETPID, 0);
            else yield();
        }
    }
    c = cycles() - c;
    i = retired() - i;
    if (empty) {
        out->overhead = (unsigned)c;
    } else {
        unsigned expected = mode == ALGORITHM ? N * 0x237a :
                            mode == SYSCALL ? N * pid :
                            mode == MEMORY ? N * (N-1) / 2 : 0;
        out->cycles = (unsigned)c;
        out->retired = (unsigned)i;
        out->check = sum == expected && c && i && !(c >> 32) && !(i >> 32);
    }
}

void benchmark(unsigned mode)
{
    for (unsigned r = 0; r < ROUNDS; ++r) {
        measure(mode, 1, &results[r]);
        measure(mode, 0, &results[r]);
        if (r + 1 != ROUNDS) yield();
    }
    /* No yield between this store and task_return/EXIT. */
    bench_done = 1;
}
