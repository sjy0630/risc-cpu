#include "apps.h"

/* RV32IM: use REMU for each odd trial divisor. Keep the yield budget. */
unsigned count_primes(unsigned limit)
{
    unsigned count = limit >= 2, budget = 0;
    for (unsigned x = 3; x <= limit; x += 2) {
        unsigned d = 3, square = 9;
        for (; square <= x; square += 4*d + 4, d += 2) {
            if (++budget == 16) {
                budget = 0;
                yield();
            }
            if (x % d == 0) break;
        }
        if (square > x) ++count;
    }
    return count;
}

void prime(unsigned n)
{
    unsigned pid = req(GETPID, 0);
    unsigned count = count_primes(n);
    /* No scheduling point between publication and task_return -> EXIT. */
    done.limit = n;
    done.count = count;
    done.pid = pid;
}
