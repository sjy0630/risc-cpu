/* tinyos: input limit=0..1000000 */
#include "tinyos.h"

int main(int argc, char **argv)
{
    const unsigned max = 1000000;
    unsigned limit = argc == 1 ? 100000 : argc == 2 ? tiny_decimal(argv[1], max) : ~0u;
    if (limit > max) {
        puts("EINVAL");
        return 1;
    }
    /* Odd trial divisors. Bound work between yields even for large primes. */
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
    print_uint(count);
    putchar('\n');
    return 0;
}
