/* Cooperative M-mode kernel for the 50 MHz system. See docs/Kernel.md.
 * trap.S has switched stacks before entering dispatch(). No kernel function
 * may issue ECALL, even in the idle loop. Hardware interrupts stay disabled.
 */
#include "abi.h"

typedef unsigned u32;
typedef unsigned long long u64;
typedef void (*Entry)(unsigned);
typedef struct { u32 x[32]; } Frame;   /* x[0] is mepc, x[2] is pre-trap sp */
_Static_assert(sizeof(Frame) == 128 && sizeof(void *) == 4, "requires RV32 ILP32");

extern void shell(unsigned), blink(unsigned), sort(unsigned), benchmark(unsigned);
extern void rider(unsigned), prime(unsigned);
extern void task_return(void);
extern u32 __stack_base[];

enum { WOULD_BLOCK = -8 };
enum { NSLOT = 4, STACK_WORDS = 256, GUARD_WORDS = 4 };
enum { SP = 2, A0 = 10, A1 = 11, A7 = 17 };

#define MMIO(offset) (*(volatile u32 *)(0x40000000u + (offset)))
enum { SW_IN = 0, BTN_IN = 4, LED_OUT = 8, SEG_OUT = 12,
       RX = 16, TX = 20, STATUS = 24, CTRL = 28, BOOT_CTRL = 32 };
#ifndef KERNEL_CYCLES_PER_MS
#define KERNEL_CYCLES_PER_MS 50000u
#endif
_Static_assert(KERNEL_CYCLES_PER_MS > 0 && KERNEL_CYCLES_PER_MS <= 71582u,
               "60 s must fit in a 32-bit duration");

typedef struct {
    u64 start;
    Frame *frame;
    u32 wait;                       /* duration in cycles, or one pending TX byte */
    u32 runs, yields, low_sp;
    unsigned char type, state;
} Task;
static Task tasks[NSLOT];
static u32 current;
static const Entry entries[] = { shell, blink, sort, benchmark, rider, prime, (Entry)APP_PC };
volatile struct completion done;
volatile u32 app_bytes, app_pid, app_result;

/* The benchmark needs exclusive access. Rider uses both display devices. */
enum { LAMPS = 1, DIGITS = 2, JOB = 4, LIVE_CODE = 8 };
static const unsigned char uses[] = {
    [SHELL] = 0, [BLINK] = LAMPS, [SORT] = DIGITS,
    [BENCH] = LAMPS | DIGITS | JOB | LIVE_CODE, [RIDER] = LAMPS | DIGITS,
    [PRIME] = JOB, [APP] = LIVE_CODE,
#ifdef KERNEL_TEST
    [TEST_WORKER] = 0,
#endif
};

#define READ_CSR(name, dest) __asm__ volatile ("csrr %0, " #name : "=r"(dest) :: "memory")
static u64 cycles(void)
{
    u32 hi, lo, again;
    do {
        READ_CSR(mcycleh, hi);
        READ_CSR(mcycle, lo);
        READ_CSR(mcycleh, again);
    } while (hi != again);
    return ((u64)hi << 32) | lo;
}

static u64 retired(void)
{
    u32 hi, lo, again;
    do {
        READ_CSR(minstreth, hi);
        READ_CSR(minstret, lo);
        READ_CSR(minstreth, again);
    } while (hi != again);
    return ((u64)hi << 32) | lo;
}

/* Avoid an implicit libgcc multiply on the RV32I-only board. */
static u32 duration(u32 ms)
{
    u32 ticks = 0;
    for (u32 k = KERNEL_CYCLES_PER_MS; k; k >>= 1, ms <<= 1)
        if (k & 1) ticks += ms;
    return ticks;
}

static void increment(u32 *count)
{
    if (*count < 0x7fffffffu) ++*count;
}

__attribute__((noreturn)) static void panic(u32 pid)
{
    MMIO(LED_OUT) = 0xe000u | pid;  /* 0..3 = task, 4 = dispatcher stack */
    __asm__ volatile ("ebreak" ::: "memory");
    for (;;) { }
}

static u32 *bottom(u32 pid)
{
    return __stack_base + pid * STACK_WORDS;
}

static void guard(u32 pid, int init)
{
    volatile u32 *p = bottom(pid);
    for (u32 i = 0; i < GUARD_WORDS; ++i) {
        u32 mark = 0x51ac0000u | (pid << 4) | i;
        if (init) p[i] = mark;
        else if (p[i] != mark) panic(pid);
    }
}

static void check_frame(u32 pid, Frame *f)
{
    u32 base = (u32)bottom(pid), addr = (u32)f;
    guard(pid, 0);
    if ((addr & 15) || addr < base + GUARD_WORDS * 4 ||
        addr > base + STACK_WORDS * 4 - sizeof(Frame) ||
        f->x[SP] != addr + sizeof(Frame) || (f->x[0] & 3) ||
        (f->x[0] >= APP_PC && (tasks[pid].type != APP || f->x[0] - APP_PC >= app_bytes)))
        panic(pid);
    if (addr < tasks[pid].low_sp) tasks[pid].low_sp = addr;
}

static void create(u32 pid, u32 type, Entry entry, u32 arg)
{
    u32 *top = bottom(pid + 1);
    Frame *f = (Frame *)(top - 32);
    Task *t = &tasks[pid];
    guard(pid, 1);
    for (u32 i = 0; i < 32; ++i) f->x[i] = 0;
    f->x[0] = (u32)entry;
    f->x[1] = (u32)task_return;
    f->x[SP] = (u32)top;
    f->x[A0] = arg;
    t->frame = f;
    t->type = type;
    t->low_sp = (u32)f;
    t->runs = t->yields = 0;
    t->state = READY;
}

static int busy(u32 mask)
{
    for (u32 p = 1; p < NSLOT; ++p)
        if (tasks[p].state != FREE && (uses[tasks[p].type] & mask)) return 1;
    return 0;
}

static int spawn(u32 type, u32 arg)
{
    Entry entry;
#ifdef KERNEL_TEST
    /* The S5 allocator test needs three independent, device-free workers.
     * The test-only type is deliberately absent in the production image. */
    extern void test_worker(unsigned);
    if (type == TEST_WORKER) entry = test_worker;
    else
#endif
    {
        if (type < BLINK || type > APP ||
            arg > (type == BENCH ? 3u : type == PRIME ? PRIME_LIMIT : 0u))
            return EINVAL;
        if (type == APP && (!app_bytes || app_bytes > APP_BYTES)) return EINVAL;
        if (type == APP && app_pid) return EBUSY;
        if (busy(uses[type]) || (type == PRIME && done.pid)) return EBUSY;
        entry = entries[type];
    }
    for (u32 p = 1; p < NSLOT; ++p) {
        if (tasks[p].state == FREE) {
            /* Boot's scratch RAM holds the pristine and working data images.
             * Restore .data and .bss even when rerunning a killed app. */
            if (type == APP) {
                const volatile u32 *src = (const volatile u32 *)APP_SNAPSHOT;
                volatile u32 *dst = (volatile u32 *)APP_DATA;
                for (u32 i = 0; i < APP_DATA_BYTES / sizeof(u32); ++i)
                    dst[i] = src[i];
            }
            create(p, type, entry, arg);
            return (int)p;
        }
    }
    return ENOSPC;
}

static int release(u32 pid)
{
    if (pid == 0) return EPERM;
    if (pid >= NSLOT) return EINVAL;
    Task *t = &tasks[pid];
    if (t->state == FREE) return ESRCH;
    if (t->type == BLINK || t->type == RIDER) MMIO(LED_OUT) = 0;
    if (t->type == SORT || t->type == RIDER) MMIO(SEG_OUT) = 0;
    t->wait = 0;
    t->start = 0;
    t->frame = 0;
    t->state = FREE;
    return 0;
}

static int info(u32 pid, u32 field)
{
    if (pid >= NSLOT || field > 4) return EINVAL;
    Task *t = &tasks[pid];
    if (t->state == FREE) return ESRCH;
    if (field == 0) return (int)pid;
    if (field == 1) return t->type;
    if (field == 2) return t->state;
    return field == 3 ? (int)t->runs : (int)t->yields;
}

/* A completion wakes a blocked Shell even with an empty RX FIFO. Check it
 * on the immediate GETC path too, including when a byte is already queued. */
static int try_io(u32 state, u32 byte)
{
    u32 s = MMIO(STATUS);
    if (state == WAIT_TX) {
        if (!(s & 2)) return WOULD_BLOCK;
        MMIO(TX) = byte;
        return 0;
    }
    if (done.pid) return JOB_DONE;
    if (app_pid) return APP_DONE;
    if (s & 12) {
        MMIO(CTRL) = s & 12;
        return EIO;
    }
    return (s & 1) ? (int)(MMIO(RX) & 255) : WOULD_BLOCK;
}

static void poll_events(void)
{
    /* Only the Shell owns UART. Check state before touching its frame. */
    Task *shell_task = &tasks[0];
    if (shell_task->state == WAIT_RX || shell_task->state == WAIT_TX) {
        int r = try_io(shell_task->state, shell_task->wait);
        if (r != WOULD_BLOCK) {
            shell_task->frame->x[A0] = (u32)r;
            shell_task->state = READY;
        }
    }
    for (u32 p = 0; p < NSLOT; ++p) {
        Task *t = &tasks[p];
        if (t->state == SLEEP && cycles() - t->start >= t->wait)
            t->state = READY;
    }
}

static u32 syscall(Task *t, Frame *f)
{
    u32 n = f->x[A7], a = f->x[A0], b = f->x[A1];
    if (current && (n == GETC || n == PUTC || (n >= SPAWN && n <= REBOOT)))
        return EPERM;
    switch (n) {
    case EXIT:
        if (t->type == APP) {
            app_result = a;
            app_pid = current;
        }
        return release(current);
    case PUTC:
    case GETC: {
        if (n == PUTC && a > 255) return EINVAL;
        u32 state = n == PUTC ? WAIT_TX : WAIT_RX;
        int r = try_io(state, a);
        if (r != WOULD_BLOCK) return (u32)r;
        t->wait = a;
        t->state = state;
        return 0;
    }
    case LED:
    case SEG: {
        u32 owner = n == LED ? BLINK : SORT;
        if (a > 65535) return EINVAL;
        if (current && t->type != owner && t->type != RIDER) return EPERM;
        if (!current && busy(uses[owner])) return EBUSY;
        MMIO(n == LED ? LED_OUT : SEG_OUT) = a;
        return 0;
    }
    case SWITCH: return MMIO(SW_IN) & 65535;
    case BUTTON: return MMIO(BTN_IN) & 15;
    case CYCLE:
    case INSTRET: {
        u64 v = n == CYCLE ? cycles() : retired();
        f->x[A1] = (u32)(v >> 32);
        return (u32)v;
    }
    case SLEEP_MS:
        if (a > 60000) return EINVAL;
        if (a) {
            t->start = cycles();
            t->wait = duration(a);
            t->state = SLEEP;
            return 0;
        }
        /* fall through */
    case YIELD:
        increment(&t->yields);
        t->state = READY;
        return 0;
    case GETPID: return current;
    case SPAWN: return (u32)spawn(a, b);
    case KILL: return (u32)release(a);
    case TASKINFO: return (u32)info(a, b);
    case REBOOT:
        MMIO(BOOT_CTRL) = 2;        /* hardware waits until the TX line is idle */
        for (;;) { }
    default: return ENOSYS;
    }
}

static Frame *resume(u32 pid)
{
    Task *t = &tasks[pid];
    check_frame(pid, t->frame);
    increment(&t->runs);
    current = pid;
    t->state = RUNNING;
    return t->frame;
}

Frame *kernel_init(void)
{
    guard(NSLOT, 1);
    MMIO(LED_OUT) = 0;
    MMIO(SEG_OUT) = 0;
    create(0, SHELL, shell, 0);
    return resume(0);
}

Frame *dispatch(Frame *frame)
{
    u32 cause;
    READ_CSR(mcause, cause);
    guard(NSLOT, 0);
    check_frame(current, frame);
    Task *t = &tasks[current];
    if (cause != 11 || t->state != RUNNING) panic(current);
    t->frame = frame;
    frame->x[0] += 4;               /* only the caller, even when it blocks */
    u32 result = syscall(t, frame);
    if (t->state != FREE) frame->x[A0] = result;

    for (;;) {
        poll_events();
        if (t->state == RUNNING) return frame;
        for (u32 step = 1; step <= NSLOT; ++step) {
            u32 p = (current + step) & (NSLOT - 1);
            if (tasks[p].state == READY) return resume(p);
        }
        /* All blocked. Keep polling on the dispatcher stack without
         * consuming a slot, re-entering ECALL, or unwinding to a dead task. */
    }
}
