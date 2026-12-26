#include "shell.h"

int bench(unsigned mode)
{
    bench_done = 0;
    int pid = call(SPAWN, BENCH, mode);
    if (pid < 0) return pid;
    /* Only YIELD in the timed window. No per-switch TASKINFO overhead. */
    while (!bench_done) yield();
    if (call(TASKINFO, pid, 0) != ESRCH) return EBUSY;
    text("N=64 K="); number(mode == CONTEXT ? 2*N : N);
    text("\r\nC I C0 CHECK\r\n");
    unsigned sorted[ROUNDS];
    for (unsigned r = 0; r < ROUNDS; ++r) {
        const struct sample *s = &results[r];
        number(s->cycles); put(' '); number(s->retired); put(' ');
        number(s->overhead); text(s->check ? " OK\r\n" : " FAIL\r\n");
        unsigned j = r;
        while (j && sorted[j-1] > s->cycles) {
            sorted[j] = sorted[j-1];
            --j;
        }
        sorted[j] = s->cycles;
    }
    text("cycles/op min median max");
    for (unsigned j = 0; j < ROUNDS; j += 2) {
        put(' ');
        number(mode == CONTEXT ? sorted[j]/(2*N) : sorted[j]/N);
    }
    text("\r\n");
    return 1;
}
