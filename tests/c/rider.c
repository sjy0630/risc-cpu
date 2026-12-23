/* Rider: standalone RV32I + Zicsr application for the 50 MHz UART Boot SoC.
 * No kernel, scheduler, ECALL or C library. All I/O uses the board registers.
 * SW0 fast, SW1 mirror, SW2 tail, BTNU pause/resume. UART: ? status, q Boot.
 */
typedef unsigned u32;
#define REG(offset) (*(volatile u32 *)(0x40000000u + (offset)))
#define SW     REG(0x00)
#define BTN    REG(0x04)
#define LED    REG(0x08)
#define SEG    REG(0x0c)
#define RX     REG(0x10)
#define TX     REG(0x14)
#define STATUS REG(0x18)
#define CTRL   REG(0x1c)
#define BOOT   REG(0x20)

static u32 ticks(void)
{
    u32 t;
    __asm__ volatile ("csrr %0, mcycle" : "=r"(t));
    return t;
}

static void send(const char *s)
{
    while (*s) {
        while (!(STATUS & 2)) {}
        TX = (unsigned char)*s++;
    }
}

static void hex16(u32 x)
{
    static const char digits[] = "0123456789ABCDEF";
    char buf[5];
    for (unsigned i = 0; i < 4; ++i)
        buf[i] = digits[(x >> (12 - 4*i)) & 15];
    buf[4] = 0;
    send(buf);
}

/* A 30-step period visits 0..15, then 14..1 without repeating the ends. */
static u32 dot(u32 phase, u32 mirror)
{
    u32 pos = phase <= 15 ? phase : 30 - phase;
    u32 bits = 1u << pos;
    if (mirror) bits |= 1u << (15 - pos);
    return bits;
}

int main(void)
{
    u32 phase = 0, paused = 0, last_up = BTN & 1;
    send("RIDER / bare metal / 50 MHz\r\n"
         "SW0 fast | SW1 mirror | SW2 tail | UP pause | ? status | q boot\r\n");
    u32 last = ticks();
    for (;;) {
        u32 sw = SW, up = BTN & 1;
        u32 status = STATUS;
        if (status & 12) CTRL = status & 12;
        u32 ch = (status & 1) ? RX : 0;
        if (ch == 'q') {
            send("RIDER -> BOOT\r\n");
            BOOT = 2;                  /* hardware drains TX before soft reset */
            for (;;) {}
        }
        if (up && !last_up) {
            paused ^= 1;
            last = ticks();
        }
        last_up = up;

        /* Unsigned subtraction remains valid across the mcycle low-word wrap. */
        u32 now = ticks();
        u32 interval = (sw & 1) ? 3000000u : 10000000u;  /* 60 or 200 ms */
        if (!paused && now - last >= interval) {
            last = now;
            if (++phase == 30) phase = 0;
        }
        u32 lights = dot(phase, sw & 2);
        if (sw & 4) {
            lights |= dot(phase ? phase - 1 : 29, sw & 2);
            lights |= dot(phase >= 2 ? phase - 2 : phase + 28, sw & 2);
        }
        LED = lights;
        SEG = paused ? lights : 0xcafe;
        if (ch == '?') {
            send(paused ? "RIDER PAUSED SW=" : "RIDER RUN SW=");
            hex16(sw);
            send(" LED="); hex16(LED);
            send(" SEG="); hex16(SEG);
            send("\r\n");
        }
    }
}
