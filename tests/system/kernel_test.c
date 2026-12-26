/* Finite S3-S5 test image. Link instead of the regular apps with -DKERNEL_TEST
 * and ENABLE_CSR=1. The CPU halts at EBREAK with LED=0x7777, a0=42 on PASS.
 * The default test needs no external stimulus or UART. SW=0xcafe selects
 * the serial stimulus from tb_kernel.v, including blocking I/O and reboot.
 */
#include "abi.h"

typedef unsigned u32;
typedef unsigned long long u64;
#define IO(off) (*(volatile u32 *)(0x40000000u + (off)))
#define CHECK(expr) do { if (!(expr)) fail(__LINE__); } while (0)

static volatile u32 progress[4], bench_done;

static void fail(u32 line)
{
    IO(8) = 0xf000u | line;
    __asm__ volatile ("li a0, -1\nebreak" ::: "a0", "memory");
    for (;;) { }
}

static inline u64 invoke(u32 n, u32 arg, u32 arg1)
{
    register u32 a0 __asm__("a0") = arg;
    register u32 a1 __asm__("a1") = arg1;
    register u32 a7 __asm__("a7") = n;
    __asm__ volatile ("ecall" : "+r"(a0), "+r"(a1) : "r"(a7) : "memory");
    return ((u64)a1 << 32) | a0;
}

#define call(n,a,b) ((int)invoke((n),(a),(b)))

/* TEST_WORKER is only enabled in test builds. All three workers call the same
 * code on distinct stacks, with one different local marker per PID. */
void test_worker(u32 arg)
{
    if (!arg) {
        CHECK(call(NOTIFY, 100 + call(GETPID, 0, 0), 0) == 0);
        CHECK(call(YIELD, 0, 0) == 0);
        return;
    }
    volatile u32 sig = 0x88776600u ^ arg;
    CHECK(call(GETPID, 0, 0) == (int)arg);
    CHECK(call(PUTC, 0, 0) == EPERM && call(GETC, 0, 0) == EPERM);
    CHECK(call(REBOOT, 0, 0) == EPERM && call(LED, 0, 0) == EPERM);
    do {
        ++progress[arg];
        CHECK(call(YIELD, 0, 0) == 0);
        CHECK(sig == (0x88776600u ^ arg));
    } while (progress[arg] < 3);
}

void benchmark(u32 mode)
{
    CHECK(mode == 3);
    bench_done = 1;
    /* Return via task_return, unlike the explicit EXIT in sort. */
}

void rider(u32 arg)
{
    CHECK(!arg && call(LED, 0x8001, 0) == 0 && call(SEG, 0xcafe, 0) == 0);
    (void)call(SLEEP_MS, 60000, 0);
    fail(__LINE__);
}

void test_report(u32 n)
{
    CHECK(n == 10);
    CHECK(call(WAIT_EVENT, 0, 0) == EPERM);
    (void)call(EXIT, 4, 0);
}

void blink(u32 arg)
{
    CHECK(!arg);
    CHECK(call(RELEASE, DEV_LED, 0) == 0);
    CHECK(call(OWNER, DEV_LED, 0) == ESRCH && call(LED, 1, 0) == EPERM);
    CHECK(call(ACQUIRE, DEV_ALL, 0) == EPERM);
    CHECK(call(ACQUIRE, DEV_LED, 0) == 0 && call(LED, 65535, 0) == 0);
    CHECK(call(NOTIFY, 17, 0) == 0 && call(NOTIFY, 19, 0) == EBUSY);
    CHECK(call(SEG, 65535, 0) == EPERM);
    (void)call(SLEEP_MS, 60000, 0);
    fail(__LINE__);                 /* must be killed while asleep */
}

void sort(u32 arg)
{
    CHECK(!arg);
    CHECK(call(SEG, 0x237a, 0) == 0);
    CHECK(call(LED, 0, 0) == EPERM);
    CHECK(call(YIELD, 0, 0) == 0);
    (void)call(EXIT, 0, 0);
    fail(__LINE__);
}

static void serial_test(void)
{
    /* The first burst saturates the 16-byte FIFO at 115200 baud. TX writes
     * have to block until a slot is available, with no other runnable task. */
    for (u32 i = 0; i < 21; ++i) CHECK(call(PUTC, 0x41 + i, 0) == 0);
    int before = call(TASKINFO, 0, 3);
    CHECK(before > 1);
    CHECK(call(LED, 0xb101, 0) == 0);
    CHECK(call(GETC, 0, 0) == 255);
    CHECK(call(LED, 0xb102, 0) == 0);
    CHECK(call(GETC, 0, 0) == EIO);
    CHECK(call(TASKINFO, 0, 3) == before + 2);
    CHECK(call(LED, 0x7777, 0) == 0);
    CHECK(call(PUTC, 0x7e, 0) == 0);
    (void)call(REBOOT, 0, 0);
    fail(__LINE__);
}

void shell(u32 arg)
{
    CHECK(!arg && !bench_done);
    CHECK(call(GETPID, 0, 0) == 0 && call(TASKINFO, 0, 3) == 1);
    Event ev;
    CHECK(call(100, 0, 0) == ENOSYS && call(EXIT, 0, 0) == EPERM);
    CHECK(call(KILL, 0, 0) == EPERM && call(KILL, 7, 0) == EINVAL);
    CHECK(call(KILL, 2, 0) == ESRCH && call(SPAWN, SHELL, 0) == EINVAL);
    CHECK(call(SPAWN, BLINK, 2) == EINVAL && call(TASKINFO, 1, 0) == ESRCH);
    CHECK(call(TASKINFO, 0, 6) == EINVAL && call(PUTC, 256, 0) == EINVAL);
    CHECK(call(LED, 0x10000, 0) == EINVAL && call(SLEEP_MS, 60001, 0) == EINVAL);
    CHECK(call(SWITCH, 0, 0) == (int)(IO(0) & 65535));
    CHECK(call(BUTTON, 0, 0) == (int)(IO(4) & 15));
    if (call(SWITCH, 0, 0) == 0xcafe) serial_test();

    CHECK(call(SPAWN, BLINK, 0) == 1 && call(SPAWN, SORT, 0) == 2);
    CHECK(call(SPAWN, BLINK, 0) == EBUSY && call(SPAWN, BENCH, 0) == EBUSY);
    CHECK(call(LED, 0, 0) == EBUSY && call(SEG, 0, 0) == EBUSY);
    CHECK(call(SLEEP_MS, 0, 0) == 0 && call(TASKINFO, 0, 4) == 1);
    CHECK(call(TASKINFO, 1, 2) == SLEEP && call(TASKINFO, 2, 2) == READY);
    CHECK(IO(8) == 65535 && IO(12) == 0x237a);
    CHECK(call(OWNER, DEV_LED, 0) == 1 && call(OWNER, DEV_SEG, 0) == 2);
    CHECK(call(WAIT_EVENT, 0, 0) == EINVAL);
    CHECK(call(WAIT_EVENT, (u32)&ev, 0) == 0 && ev.type == EVENT_MESSAGE);
    CHECK(ev.kind == BLINK && ev.pid == 1 && ev.value == 17);
    CHECK(call(KILL, 1, 0) == 0 && IO(8) == 0);
    CHECK(call(YIELD, 0, 0) == 0 && IO(12) == 0);
    CHECK(call(SPAWN, BENCH, 3) == 1 && call(SPAWN, SORT, 0) == EBUSY);
    CHECK(call(YIELD, 0, 0) == 0 && bench_done && call(TASKINFO, 1, 0) == ESRCH);

    CHECK(call(SPAWN, RIDER, 0) == 1 && call(SPAWN, SORT, 0) == EBUSY);
    CHECK(call(SPAWN, BLINK, 0) == EBUSY && call(SPAWN, TEST_REPORT, 10) == 2);
    CHECK(call(TASKINFO, 2, 5) == 10);
    CHECK(call(WAIT_EVENT, (u32)&ev, 0) == 0 && ev.type == EVENT_EXIT);
    CHECK(ev.pid == 2 && ev.kind == TEST_REPORT && ev.value == 4 && ev.arg == 10);
    CHECK(call(SPAWN, TEST_REPORT, 10) == 2);
    CHECK(call(YIELD, 0, 0) == 0 && call(SPAWN, TEST_REPORT, 10) == EBUSY);
    CHECK(call(WAIT_EVENT, (u32)&ev, 0) == 0 && ev.pid == 2 && ev.value == 4);
    CHECK(IO(8) == 0x8001 && IO(12) == 0xcafe);
    CHECK(call(KILL, 1, 0) == 0 && IO(8) == 0 && IO(12) == 0);
    CHECK(call(SPAWN, TEST_REPORT, 11) == EINVAL);
    for (u32 p = 1; p <= 3; ++p) CHECK(call(SPAWN, TEST_WORKER, p) == (int)p);
    CHECK(call(SPAWN, TEST_WORKER, 4) == ENOSPC);
    for (u32 round = 1; round <= 3; ++round) {
        CHECK(call(YIELD, 0, 0) == 0);
        CHECK(progress[1] == round && progress[2] == round && progress[3] == round);
    }
    CHECK(call(KILL, 2, 0) == 0 && call(SPAWN, TEST_WORKER, 2) == 2);
    CHECK(call(TASKINFO, 2, 3) == 0 && call(KILL, 2, 0) == 0);
    CHECK(call(YIELD, 0, 0) == 0 && call(TASKINFO, 1, 0) == ESRCH);
    CHECK(call(TASKINFO, 3, 0) == ESRCH);

    /* Three producers before one read. Cancel one without leaking its
     * notice into a later occupant of the same slot. */
    for (u32 p = 1; p <= 3; ++p) CHECK(call(SPAWN, TEST_WORKER, 0) == (int)p);
    CHECK(call(YIELD, 0, 0) == 0);
    CHECK(call(KILL, 2, 0) == 0);
    CHECK(call(WAIT_EVENT, (u32)&ev, 0) == 0 && ev.pid == 1 && ev.value == 101);
    CHECK(ev.type == EVENT_MESSAGE && ev.name[0] == 'w' && ev.name[6] == 0);
    CHECK(call(WAIT_EVENT, (u32)&ev, 0) == 0 && ev.pid == 3 && ev.value == 103);
    CHECK(call(YIELD, 0, 0) == 0);
    CHECK(call(TASKINFO, 1, 0) == ESRCH && call(TASKINFO, 3, 0) == ESRCH);

    /* Deliberately cross a low-word carry with all tasks blocked. */
    u64 i = invoke(INSTRET, 0, 0);
    CHECK(i > 0);
    __asm__ volatile ("csrw mcycleh,zero\ncsrw mcycle,%0" :: "r"(0xfffff000u) : "memory");
    u64 t = invoke(CYCLE, 0, 0);
    CHECK(call(SLEEP_MS, 1, 0) == 0);
    u64 end = invoke(CYCLE, 0, 0);
    CHECK((t >> 32) == 0 && (end >> 32) == 1 && end - t >= 50000);
    CHECK(invoke(INSTRET, 0, 0) > i);
    CHECK(call(LED, 0x7777, 0) == 0);
    __asm__ volatile ("li a0, 42\nebreak" ::: "a0", "memory");
}
