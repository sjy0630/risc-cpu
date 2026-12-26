/* AP01 is a task image, independent of the boot protocol. Only the shell
 * consumes RX. Keep scheduling other tasks, but defer their notifications
 * until binary mode has ended. The Boot stack is unused while TinyOS runs. */
#include "apps.h"

typedef unsigned u32;
#define REG(addr) (*(volatile u32 *)(addr))
#define STATUS REG(0x40000018u)
#define CTRL REG(0x4000001cu)
#define RX REG(0x40000010u)
#define CODE_CTRL REG(0x40000024u)
#define CODE ((volatile u32 *)0x10004000u)
#define SNAPSHOT ((volatile unsigned char *)APP_SNAPSHOT)
enum { RX_READY = 1, RX_ERRORS = 12, HZ = 50000000, LOAD = 1, EXEC = 2 };
unsigned app_data_bytes, app_crc;

static inline u32 ticks(void)
{
    u32 t;
    __asm__ volatile ("csrr %0, mcycle" : "=r"(t) :: "memory");
    return t;
}

static int next_byte(void)
{
    u32 start = ticks();
    do {
        u32 status = STATUS;
        if (status & RX_ERRORS) break;
        if (status & RX_READY) return (int)(RX & 255u);
        yield();
    } while (ticks() - start < HZ);
    return -1;
}

/* Never pass a corrupt frame's queued tail to the command parser. */
static int discard(void)
{
    CODE_CTRL = 0;
    u32 last = ticks();
    do {
        u32 status = STATUS;
        if (status & RX_ERRORS) CTRL = RX_ERRORS;
        if (status & RX_READY) (void)RX;
        if (status & (RX_READY | RX_ERRORS)) last = ticks();
        else yield();
    } while (ticks() - last < HZ / 20);
    return EIO;
}

int receive_app(void)
{
    u32 h[4] = {0}, crc = ~0u, word = 0;
    app_bytes = 0;
    CODE_CTRL = 0;
    for (u32 i = 0; i < 16; ++i) {
        int c = next_byte();
        /* Ignore the optional LF after a terminal's load + CRLF. */
        if (!i && c == '\n') c = next_byte();
        if (c < 0) return discard();
        h[i / 4] |= (u32)c << (8 * (i & 3));
    }
    u32 code = h[1], data = h[2];
    if (h[0] != 0x31305041u || !code || (code & 3) ||
        code > APP_BYTES || data > APP_DATA_BYTES) return discard();
    CODE_CTRL = LOAD;
    for (u32 i = 0; i < code + data; ++i) {
        int c = next_byte();
        if (c < 0) return discard();
        crc ^= (u32)c;
        for (int k = 0; k < 8; ++k)
            crc = (crc >> 1) ^ ((0u - (crc & 1u)) & 0xedb88320u);
        if (i < code) {
            word |= (u32)c << (8 * (i & 3));
            if ((i & 3) == 3) {
                CODE[i / 4] = word;
                word = 0;
            }
        } else SNAPSHOT[i - code] = (unsigned char)c;
        if ((i & 15) == 15) yield();
    }
    if (~crc != h[3] || (STATUS & RX_ERRORS)) return discard();
    /* Avoid exposing stale instructions or initializers from a larger app. */
    for (u32 i = code / 4; i < APP_BYTES / 4; ++i) CODE[i] = 0x00100073u;
    for (u32 i = data; i < APP_DATA_BYTES; ++i) SNAPSHOT[i] = 0;
    CODE_CTRL = EXEC;
    app_data_bytes = data;
    app_crc = h[3];
    app_bytes = code;
    return 0;
}
