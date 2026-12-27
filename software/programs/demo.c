/* tinyos: input n=0..10000 */
#include "tinyos.h"

int main(int argc, char **argv)
{
    unsigned n = argc == 2 ? tiny_decimal(argv[1], 10000) : ~0u;

    if (n > 10000) {
        puts("usage: demo 0..10000");
        return 1;
    }

    unsigned sum = 0;

    for (unsigned i = 1; i <= n; ++i) {
        sum += i;

        if (i % 64 == 0)
            yield();
    }

    print_uint(sum);
    putchar('\n');

    return 0;
}