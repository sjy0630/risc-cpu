/* tinyos: input list */
#include "tinyos.h"

int main(int argc, char **argv)
{
    int v[MAX_ARGS - 1];
    if (argc < 2 || argc > MAX_ARGS) goto invalid;
    for (int i = 0; i < argc - 1; ++i) {
        const char *s = argv[i + 1];
        int negative = *s == '-';
        unsigned magnitude = tiny_decimal(s + negative, 2147483647u + negative);
        if (magnitude == ~0u) goto invalid;
        /* Subtract one before converting so INT_MIN never overflows. */
        int value = negative && magnitude ? -1 - (int)(magnitude - 1) : (int)magnitude;
        int j = i;
        while (j && v[j - 1] > value) {
            v[j] = v[j - 1];
            --j;
        }
        v[j] = value;
    }

    for (int i = 0; i < argc - 1; ++i) {
        print_int(v[i]);
        putchar(i == argc - 2 ? '\n' : ' ');
    }
    return 0;
invalid:
    puts("EINVAL");
    return 1;
}
