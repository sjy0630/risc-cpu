#ifndef TINYOS_SHELL_H
#define TINYOS_SHELL_H

#include "apps.h"
#include "registry.h"

typedef unsigned long long u64;
void put(int c);
void text(const char *s);
void digits(unsigned n, int padded);
void number(unsigned n);
void newline(void);
void line_out(const char *s);
void wide_number(u64 n);
u64 clock_ticks(void);
u64 divide(u64 n, unsigned divisor);
int equal(const char *a, const char *b);
unsigned decimal(const char *s);
int pid_of(unsigned kind);
extern unsigned kept;
int unload_image(unsigned bank);
int bench(unsigned mode);
void help(void);
const char *topic(const char *word, int suggest);
void keyword(const char *s);
int same_word(const char *p, const char *s);

#endif
