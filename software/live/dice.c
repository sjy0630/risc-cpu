#include "apps.h"

#define LED   (*(volatile unsigned *)0x40000008u)
#define SEG   (*(volatile unsigned *)0x4000000Cu)
#define TX    (*(volatile unsigned *)0x40000014u)
#define USTAT (*(volatile unsigned *)0x40000018u)

static void uart_putc(unsigned ch)
{
    unsigned spin = 0;
    while (!(USTAT & 2u)) {          /* TX FIFO 未满 */
        yield();
        if (++spin > 100000u) return; /* 防卡死保护 */
    }
    TX = ch & 0xFFu;
}

static void uart_puts(const char *s)
{
    while (*s) uart_putc((unsigned char)*s++);
}

int main(void)
{
    unsigned prev = (unsigned)req(BUTTON, 0) & 0x0Fu;

    SEG = 0;
    LED = 0;
    for (;;) {
        unsigned now = (unsigned)req(BUTTON, 0) & 0x0Fu;
        if ((now & ~prev) != 0u) {              /* 任意键按下（上升沿） */
            unsigned seed = (unsigned)req(CYCLE, 0);
            unsigned face = 1u + (seed & 0x7FFFFFFFu) % 6u;

            SEG = face;                         /* 板上：数码管显示 0001..0006 */
            LED = (1u << face) - 1u;            /* 板上：点亮 face 个 LED */

            uart_puts("\r\n[dice] ");           /* 终端：TinyOS 串口窗口里看 */
            uart_putc((unsigned)('0' + face));
            uart_puts("\r\n");
        }
        prev = now;
        yield();
    }
}