/* tinyos: input n=0..10000 */
#include "tinyos.h"

int main(int argc, char **argv)
{
    /* A raw launch without arguments still returns the original test result. */
    unsigned n = argc <= 1 ? 10 : argc == 2 ? tiny_decimal(argv[1], 10000) : ~0u;
    if (n > 10000) return EINVAL;

    unsigned sum = 0;
    for (unsigned i = 1; i <= n; ++i) {
        sum += i;
        if (i % 64 == 0) yield();
    }
    if (argc <= 1) return (int)sum;
    print_uint(sum);
    putchar('\n');
    return 0;
}
