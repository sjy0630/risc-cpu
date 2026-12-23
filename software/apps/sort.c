#include "apps.h"

/* Same four nibbles as tests/c/sort_demo.c, now independent of LED output. */
unsigned sort_digits(unsigned input, unsigned desc)
{
    unsigned v[4];
    for (unsigned i = 0; i < 4; ++i)
        v[i] = (input >> (12 - 4*i)) & 15;
    for (unsigned end = 3; end; --end) {
        for (unsigned i = 0; i < end; ++i) {
            unsigned a = v[i], b = v[i+1];
            if (desc ? a < b : a > b) {
                v[i] = b;
                v[i+1] = a;
            }
        }
    }
    return v[0] << 12 | v[1] << 8 | v[2] << 4 | v[3];
}

void sort(unsigned unused)
{
    (void)unused;
    unsigned prev = req(BUTTON, 0), enabled = 0, desc = 0;
    for (;;) {
        unsigned sw = req(SWITCH, 0), buttons = req(BUTTON, 0);
        if (buttons & ~prev & 1) enabled ^= 1;
        prev = buttons;
        if (buttons & 8) desc = 1;
        else if (buttons & 4) desc = 0;
        req(SEG, enabled ? sort_digits(sw, desc) : sw);
        req(SLEEP_MS, 10);
    }
}
