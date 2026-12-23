#include "apps.h"

int main(void)
{
    volatile int sum = 0;   /* Keep the additions on the FPGA even at -Os. */
    for (int i = 1; i <= 10; ++i) {
        sum += i;
        yield();
    }
    return sum;
}
