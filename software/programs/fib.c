/* tinyos: input n=0..47 */
#include "tinyos.h"

int main(int argc, char **argv)
{
    unsigned n = argc == 2 ? tiny_decimal(argv[1], 47) : ~0u;
    if (n > 47) {
        puts("EINVAL");
        return 1;
    }
    unsigned a = 0, b = 1;
    while (n--) {
        unsigned sum = a + b;
        a = b;
        b = sum;
    }
    print_uint(a); /* F(47) exceeds INT_MAX. */
    putchar('\n');
    return 0;
}
