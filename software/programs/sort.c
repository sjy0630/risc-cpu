#include "tinyos.h"

int main(int argc, char **argv)
{
    unsigned v[4];
    if (argc != 5) goto invalid;
    for (unsigned i = 0; i < 4; ++i) {
        unsigned d = tiny_decimal(argv[i + 1], 9);
        if (d > 9) goto invalid;
        unsigned j = i;
        while (j && v[j - 1] > d) {
            v[j] = v[j - 1];
            --j;
        }
        v[j] = d;
    }
    for (unsigned i = 0; i < 4; ++i) {
        putchar('0' + v[i]);
        putchar(i == 3 ? '\n' : ' ');
    }
    return 0;
invalid:
    puts("EINVAL");
    return 1;
}
