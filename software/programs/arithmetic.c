/* tinyos: input a=0..65535 b=1..32767 */
#include "tinyos.h"

/* Preserve signed RV32M operations even in the no-argument CPU test. */
static volatile int x = 12345, y = 37;

static void result(const char *label, int value)
{
    tiny_write(label);
    print_int(value);
    putchar('\n');
}

int main(int argc, char **argv)
{
    if (argc > 1) {
        if (argc != 3) goto invalid;
        unsigned a = tiny_decimal(argv[1], 65535);
        unsigned b = tiny_decimal(argv[2], 32767);
        if (a > 65535 || !b || b > 32767) goto invalid;
        x = (int)a;
        y = (int)b;
    }

    int a = x, b = y;
    int product = a * b, quotient = a / b, remainder = a % b;
    int total = product + quotient + remainder;
    if (argc <= 1) return total;

    result("product = ", product);
    result("quotient = ", quotient);
    result("remainder = ", remainder);
    result("total = ", total);
    return 0;
invalid:
    puts("EINVAL");
    return 1;
}
