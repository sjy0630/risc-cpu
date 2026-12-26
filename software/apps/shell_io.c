#include "shell.h"

void put(int c)
{
    static unsigned count;
    req(PUTC, c);
    if (!(++count & 15)) yield();
}

void text(const char *s)
{
    while (*s) put(*s++);
}

void digits(unsigned n, int padded)
{
    /* Avoid libgcc division. Each digit costs at most nine subtractions. */
    static const unsigned place[] = {
        1000000000,100000000,10000000,1000000,100000,10000,1000,100,10,1
    };
    unsigned started = 0;
    for (unsigned i = 0; i != 10; ++i) {
        int digit = '0';
        while (n >= place[i]) { n -= place[i]; ++digit; }
        if (digit != '0' || started || i == 9) {
            put(digit);
            started = 1;
        } else if (padded) put(' ');
    }
}

void number(unsigned n) { digits(n, 0); }

int equal(const char *a, const char *b)
{
    while (*a && *a == *b) { ++a; ++b; }
    return *a == *b;
}

void newline(void) { text("\r\n"); }
void line_out(const char *s) { text(s); newline(); }

/* CYCLE snapshots both halves in one ECALL. */
u64 clock_ticks(void)
{
    register unsigned lo __asm__("a0");
    register unsigned hi __asm__("a1");
    register unsigned svc __asm__("a7") = CYCLE;
    __asm__ volatile ("ecall" : "=r"(lo), "=r"(hi) : "r"(svc) : "memory");
    return ((u64)hi << 32) | lo;
}

/* 64-bit long division on a 32-bit core. The largest divisor here is 50,000,000.
 * Even after a left shift the partial remainder fits in 32 bits. */
u64 divide(u64 n, unsigned divisor)
{
    u64 q = 0;
    unsigned r = 0;
    for (unsigned k = 0; k < 64; ++k) {
        r = (r << 1) | (unsigned)(n >> 63);
        n <<= 1;
        q <<= 1;
        if (r >= divisor) { r -= divisor; ++q; }
    }
    return q;
}

void wide_number(u64 n)
{
    /* Use the fast 32-bit formatter normally. A slow cooperative app
     * could stretch even a short command beyond one mcycle rollover. */
    char tail[11];
    unsigned count = 0;
    while (n >> 32) {
        u64 q = divide(n, 10);
        tail[count++] = '0' + (unsigned)n - (unsigned)q * 10;
        n = q;
    }
    number((unsigned)n);
    while (count) put(tail[--count]);
}

/* Bounded before multiplication, including on 63-digit input. */
unsigned decimal(const char *p)
{
    unsigned n = 0;
    while (*p) {
        unsigned digit = *p++ - '0';
        if (digit > 9 || n > 1000000u) return ~0u;
        n = 10*n + digit;
    }
    return n;
}
