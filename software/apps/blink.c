#include "apps.h"

void blink(unsigned unused)
{
    (void)unused;
    for (unsigned lights = 0xffff; ; lights ^= 0xffff) {
        req(LED, lights);
        req(SLEEP_MS, 500);
    }
}
