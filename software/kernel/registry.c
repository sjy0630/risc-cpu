/* Built-in application policy, shared by SPAWN, Shell lookup and diagnostics.
 * Keep the numeric ABI in abi.h stable when adding entries. */
#include "registry.h"

extern void shell(unsigned), blink(unsigned), sort(unsigned), benchmark(unsigned);
extern void rider(unsigned);
#ifdef KERNEL_TEST
extern void test_worker(unsigned), test_report(unsigned);
#endif

const AppDescriptor registry[TASK_TYPES] = {
    [SHELL] = { "shell",  shell,           0,           0,      0,       INTERNAL },
    [BLINK] = { "blink",  blink,           0,           0,      DEV_LED, 0 },
    [SORT]  = { "swsort", sort,            0,           0,      DEV_SEG, 0 },
    [BENCH] = { "bench",  benchmark,       3,           0,      0,       INTERNAL | EXCLUSIVE },
    [RIDER] = { "rider",  rider,           0,           0,      DEV_ALL, 0 },
    [APP]   = { "app",    (Entry)APP_PC,   0,           0,      0,       REPORT },
    [APP_B] = { "",       (Entry)0x4800,   0,           0,      0,       REPORT },
    [APP_C] = { "",       (Entry)0x4c00,   0,           0,      0,       REPORT },
#ifdef KERNEL_TEST
    [TEST_REPORT] = { "report", test_report, 10, 0, 0, REPORT },
    [TEST_WORKER] = { "worker", test_worker, NSLOT, 0, 0, MULTIPLE },
#endif
};

Image images[NBANK];
unsigned active_bank;
volatile unsigned loading;
