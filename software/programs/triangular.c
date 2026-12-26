#include "apps.h"

/* Use SW7..SW0 as an unsigned input. SW=0x000A gives 55. */
int main(void)
{
    int n = req(SWITCH, 0) & 255;
    int sum = 0;
    for (int i = 1; i <= n; ++i) {
        sum += i;
        yield();
    }
    return sum;
}
