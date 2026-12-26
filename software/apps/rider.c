#include "apps.h"

/* The Shell keeps the UART. Only the animation stops while paused. */
void rider(unsigned unused)
{
    (void)unused;
    unsigned prev = req(BUTTON, 0), paused = 0, phase = 0, elapsed = 0;
    for (;;) {
        unsigned sw = req(SWITCH, 0), buttons = req(BUTTON, 0);
        if (buttons & ~prev & 1) {
            paused ^= 1;
            elapsed = 0;
        }
        prev = buttons;
        /* SW0 selects 6 or 20 sleep intervals, nominally 60 or 200 ms. */
        if (!paused && elapsed >= ((sw & 1) ? 6u : 20u)) {
            if (++phase == 30) phase = 0;
            elapsed = 0;
        }

        /* Walk back along 0..15..1 for the tail, including both turns. */
        unsigned lights = 0, p = phase;
        for (unsigned n = (sw & 4) ? 3 : 1; n; --n) {
            unsigned pos = p <= 15 ? p : 30 - p;
            lights |= 1u << pos;
            if (sw & 2) lights |= 1u << (15 - pos);
            p = p ? p - 1 : 29;
        }
        req(LED, lights);
        req(SEG, paused ? lights : 0xcafe);
        req(SLEEP_MS, 10);
        ++elapsed;
    }
}
