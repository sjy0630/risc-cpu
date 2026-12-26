/* AP03 fixture. Exercise writable static state, delayed argv access,
 * string formatting and flush-on-exit with no trailing newline. */
#include "tinyos.h"
static volatile int seed = 41, zero;
int main(int argc, char **argv)
{
    if (argc != 3 || argv[argc] || zero++ || ++seed != 42) return 7;
    if (argv[1][0] == 'w') {
        for (;;) {
            if (argv[2][0] != 'k' || seed != 42 || zero != 1) return 8;
            yield();
        }
    }
    printf("%s %d %u %s %c %%", argv[0], -seed, zero, argv[1], argv[2][0]);
    return 0;
}
