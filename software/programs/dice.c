/* tinyos: background */
#include "apps.h"

/* Both outputs are acquired atomically at launch. The Shell owns the UART. */
TINYOS_DEVICES(DEV_LED | DEV_SEG);

int main(void)
{
    unsigned prev = req(BUTTON, 0);
    led_write(0);
    seg_write(0);
    for (;;) {
        unsigned now = req(BUTTON, 0);
        if (now & ~prev) {
            unsigned face = 1u + (unsigned)req(CYCLE, 0) % 6u;
            seg_write(face);
            led_write((1u << face) - 1u);
            /* Keep the last displayed roll even if a previous notice is pending. */
            req(NOTIFY, face);
        }
        prev = now;
        req(SLEEP_MS, 10);
    }
}
