#include "shell.h"

/* Keep raw UART useful. Examples and interactive keys live on the host. */
static const char manual[] =
    "help [cmd]\0info\0version\0uptime\0echo TEXT\0reboot\0"
    "ps\0apps\0run blink|swsort|rider|app|NAME [args]\0"
    "kill PID|name\0restart PID|name\0load [--full] <path> on PC\0unload NAME\0appinfo\0slots\0"
    "gpio\0sw\0led 0xFFFF\0time NAME [args]\0"
    "bench sort|syscall|switch|memory\0";

static const char *next_entry(const char *s)
{
    while (*s++) { }
    return s;
}

void keyword(const char *s)
{
    while (*s && *s != ' ') put(*s++);
}

void help(void)
{
    for (const char *s = manual; *s; s = next_entry(s)) line_out(s);
}

int same_word(const char *p, const char *s)
{
    while (*p && *p == *s) { ++p; ++s; }
    return !*p && (!*s || *s == ' ');
}

/* Suggest one insertion, deletion, substitution or adjacent swap. Never
 * execute a corrected spelling, especially for kill and reboot. */
const char *topic(const char *word, int suggest)
{
    const char *match = 0;
    for (const char *s = manual; *s; s = next_entry(s)) {
        const char *a = word, *b = s;
        while (*a && *a == *b) { ++a; ++b; }
        int more = *b && *b != ' ';
        if (!*a && !more) return s;
        if (suggest && !match &&
            ((*a && same_word(a+1, b)) || (more && same_word(a, b+1)) ||
             (*a && more && (same_word(a+1, b+1) ||
              (a[1] == *b && b[1] == *a && same_word(a+2, b+2))))))
            match = s;
    }
    return match;
}
