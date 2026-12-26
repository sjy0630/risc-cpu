#ifndef TINYOS_H
#define TINYOS_H

/* Freestanding console API for TinyOS programs. No libc or output buffer.
 * The board expands '\n' to CRLF. All lengths count logical characters. */
#include <stdarg.h>
#include "apps.h"

static inline int putchar(int c)
{
    unsigned char ch = (unsigned char)c;
    return req(WRITE, ch) < 0 ? -1 : ch;
}

static inline int tiny_write(const char *s)
{
    int n = 0;
    while (*s) {
        if (putchar(*s++) < 0) return -1;
        ++n;
    }
    return n;
}

static inline int puts(const char *s)
{
    int n = tiny_write(s);
    return n < 0 || putchar('\n') < 0 ? -1 : n + 1;
}

static inline int print_uint(unsigned n)
{
    char digits[10];
    unsigned i = 0;
    do {
        digits[i++] = '0' + n % 10;
        n /= 10;
    } while (n);
    int size = (int)i;
    while (i)
        if (putchar(digits[--i]) < 0) return -1;
    return size;
}

static inline int print_int(int n)
{
    if (n >= 0) return print_uint((unsigned)n);
    if (putchar('-') < 0) return -1;
    int size = print_uint(0u - (unsigned)n); /* INT_MIN is representable unsigned. */
    return size < 0 ? -1 : size + 1;
}

/* Only %d, %u, %s, %c and %%. Unsupported formats return -1. */
static inline int printf(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int total = 0;
    while (*fmt) {
        int c = *fmt++;
        int n;
        if (c != '%') n = putchar(c) < 0 ? -1 : 1;
        else switch (*fmt++) {
            case 'd': n = print_int(va_arg(ap, int)); break;
            case 'u': n = print_uint(va_arg(ap, unsigned)); break;
            case 's': n = tiny_write(va_arg(ap, const char *)); break;
            case 'c': n = putchar(va_arg(ap, int)) < 0 ? -1 : 1; break;
            case '%': n = putchar('%') < 0 ? -1 : 1; break;
            default: n = -1; break;
        }
        if (n < 0) { total = -1; break; }
        total += n;
    }
    va_end(ap);
    return total;
}

/* Parse a nonempty decimal argument. ~0u marks malformed/out-of-range input.
 * Use a limit below UINT_MAX to keep the sentinel distinct. */
static inline unsigned tiny_decimal(const char *s, unsigned limit)
{
    if (!*s) return ~0u;
    unsigned n = 0;
    do {
        unsigned d = *s++ - '0';
        if (d > 9 || n > limit / 10 || (n == limit / 10 && d > limit % 10)) return ~0u;
        n = n * 10 + d;
    } while (*s);
    return n;
}

#endif
