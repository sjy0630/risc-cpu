/* Cooperative M-mode kernel for the 50 MHz system. See docs/Kernel.md.
 * trap.S has switched stacks before entering dispatch(). No kernel function
 * may issue ECALL, even in the idle loop. Hardware interrupts stay disabled.
 */
#include "registry.h"

typedef unsigned u32;
typedef unsigned long long u64;
typedef struct { u32 x[32]; } Frame;   /* x[0] is mepc, x[2] is pre-trap sp */
_Static_assert(sizeof(Frame) == 128 && sizeof(void *) == 4, "requires RV32 ILP32");

extern void task_return(void);
extern u32 __stack_base[];

enum { WOULD_BLOCK = -8 };
enum { STACK_WORDS = 256, GUARD_WORDS = 4 };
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
    u32 runs, yields, low_sp, arg;
    unsigned char type, state, owned;
} Task;
static Task tasks[NSLOT];
static u32 current;
/* One mailbox per background slot. A pending exit reserves its identity
 * until the Shell consumes the record. Messages cannot displace exits. */
static Event inbox[NSLOT];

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

static u32 duration(u32 ms) { return ms * KERNEL_CYCLES_PER_MS; }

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
        (f->x[0] >= APP_PC && (!is_live(tasks[pid].type) ||
         f->x[0] - (u32)registry[tasks[pid].type].entry >= images[tasks[pid].type-APP].bytes)))
        panic(pid);
    if (addr < tasks[pid].low_sp) tasks[pid].low_sp = addr;
}

/* Place argv and its strings above the initial aligned sp, outside the
 * Shell input buffer. Only the Shell may SPAWN. On restart the source may
 * still be in this same stack, so first take a bounded private copy. */
static int create(u32 pid, u32 type, Entry entry, u32 arg)
{
    u32 *top = bottom(pid + 1);
    unsigned argc = 0;
    if (is_live(type)) {
        char **src = (char **)arg, bytes[256];
        unsigned used = 0;
        if (!src) return EINVAL;
        while (src[argc]) {
            if (argc == MAX_ARGS) return EINVAL;
            char *str = src[argc++];
            do {
                if (used == sizeof(bytes)) return EINVAL;
                bytes[used++] = *str;
            } while (*str++);
        }
        top = (u32 *)(((u32)top - used - (argc+1)*4) & ~15u);
        char **argv = (char **)top, *out = (char *)(argv + argc + 1);
        unsigned at = 0;
        for (unsigned i = 0; i < argc; ++i) {
            argv[i] = out;
            do { *out++ = bytes[at]; } while (bytes[at++]);
        }
        argv[argc] = 0;
        arg = (u32)argv;
    }
    Frame *f = (Frame *)(top - 32);
    Task *t = &tasks[pid];
    guard(pid, 1);
    for (u32 i = 0; i < 32; ++i) f->x[i] = 0;
    f->x[0] = (u32)entry;
    f->x[1] = (u32)task_return;
    f->x[SP] = (u32)top;
    f->x[A0] = argc ? argc : arg;
    if (argc) f->x[A1] = arg;
    t->frame = f;
    t->type = type;
    t->arg = arg;
    t->owned = task_devices(type);
    t->low_sp = (u32)f;
    t->runs = t->yields = 0;
    t->state = READY;
    return pid;
}

static int owner(u32 mask)
{
    for (u32 p = 1; p < NSLOT; ++p)
        if (tasks[p].owned & mask) return (int)p;
    return ESRCH;
}

static void drop(Task *t, u32 mask)
{
    if (mask & DEV_LED) MMIO(LED_OUT) = 0;
    if (mask & DEV_SEG) MMIO(SEG_OUT) = 0;
    t->owned &= ~mask;
}

static int spawn(u32 type, u32 arg)
{
    if (!type || type >= TASK_TYPES) return EINVAL;
    const AppDescriptor *d = &registry[type];
    if (!d->entry || (is_live(type) ? !images[type-APP].bytes : arg > d->max_arg))
        return EINVAL;
    for (u32 p = 1; p < NSLOT; ++p) {
        Task *t = &tasks[p];
        if (t->state == FREE && !inbox[p].type) continue;
        if (type == t->type && !(d->flags & MULTIPLE)) return EBUSY;
        if (t->state != FREE && (((d->flags | registry[t->type].flags) & EXCLUSIVE)
                                || (t->owned & task_devices(type)))) return EBUSY;
    }
    for (u32 p = 1; p < NSLOT; ++p) {
        if (tasks[p].state == FREE && !inbox[p].type) {
            /* Boot's scratch RAM holds the pristine and working data images.
             * Restore .data and .bss even when rerunning a killed app. */
            if (is_live(type)) {
                unsigned bank = type-APP, off = bank_offset(bank)/2;
                unsigned len = images[bank].meta.abi == LIVE_ABI ? APP_DATA_BYTES : bank_size(bank)/2;
                const volatile u32 *src = (const volatile u32 *)(APP_SNAPSHOT + off);
                volatile u32 *dst = (volatile u32 *)(APP_DATA + off);
                for (u32 i = 0; i < len / sizeof(u32); ++i) dst[i] = src[i];
            }
            return create(p, type, d->entry, arg);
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
    drop(t, t->owned);
    if (inbox[pid].type != EVENT_EXIT) {
        inbox[pid].type = 0;
        inbox[pid].len = 0;
    }
    t->wait = 0;
    t->start = 0;
    t->frame = 0;
    t->state = FREE;
    return 0;
}

static int info(u32 pid, u32 field)
{
    if (pid >= NSLOT || field > 5) return EINVAL;
    Task *t = &tasks[pid];
    if (t->state == FREE) return ESRCH;
    if (field == 0) return (int)pid;
    if (field == 1) return t->type;
    if (field == 2) return t->state;
    if (field == 5) return (int)t->arg;
    return field == 3 ? (int)t->runs : (int)t->yields;
}

static void publish(Task *t, u32 type, u32 value)
{
    Event *e = &inbox[current];
    e->type = type;
    e->pid = current;
    e->kind = t->type;
    e->arg = t->arg;
    e->value = (int)value;
    const char *name = task_name(t->type);
    unsigned i = 0;
    for (; i < NAME_BYTES - 1 && name[i]; ++i) e->name[i] = name[i];
    e->name[i] = 0;
}

/* WAIT_RX stores either a checked Event pointer or zero for raw GETC.
 * A notification never consumes a UART byte. */
static int try_io(u32 state, u32 arg)
{
    u32 s = MMIO(STATUS);
    if (state == WAIT_TX) {
        if (!(s & 2)) return WOULD_BLOCK;
        MMIO(TX) = arg;
        return 0;
    }
    /* Flag bit 0 requests job events only. Do not swallow typed-ahead RX. */
    Event *e = (Event *)(arg & ~1u);
    if (e) {
        static unsigned last;
        for (u32 i = 1; i <= NSLOT; ++i) {
            unsigned p = (last + i) & (NSLOT - 1);
            Task *t = &tasks[p];
            Event *m = &inbox[p];
            int flush = t->state == WAIT_OUT || (m->type == EVENT_EXIT && m->len);
            if (!flush && !m->type) continue;
            last = flush ? p : 0;
            *e = *m;
            if (flush) {
                e->type = EVENT_OUTPUT;
                e->pid = p;
                e->kind = t->type;
                m->len = 0;
                if (t->state == WAIT_OUT) t->state = READY;
            } else m->type = 0;
            return 0;
        }
        if (arg & 1) return WOULD_BLOCK;
    }
    if (s & 12) {
        MMIO(CTRL) = s & 12;
        return EIO;
    }
    if (!(s & 1)) return WOULD_BLOCK;
    int c = MMIO(RX) & 255;
    if (!e) return c;
    e->type = EVENT_INPUT;
    e->value = c;
    return 0;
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
    if (current && (n == WAIT_EVENT || n == GETC || n == PUTC || (n >= SPAWN && n <= REBOOT)))
        return EPERM;
    switch (n) {
    case EXIT:
        if (registry[t->type].flags & REPORT) publish(t, EVENT_EXIT, a);
        return release(current);
    /* Only Shell drives UART. Apply backpressure at line/chunk boundaries.
     * A final partial line is delivered before the EXIT record. */
    case WRITE: {
        if (!current) return EPERM;
        if (a > 255) return EINVAL;
        Event *m = &inbox[current];
        m->output[m->len++] = (char)a;
        if (a == '\n' || m->len == sizeof(m->output)) t->state = WAIT_OUT;
        return 0;
    }
    case NOTIFY:
        if (!current) return EPERM;
        if (inbox[current].type) return EBUSY;
        publish(t, EVENT_MESSAGE, a);
        return 0;
    case PUTC:
    case WAIT_EVENT:
    case GETC: {
        if (n == GETC) a = 0;
        if (n == WAIT_EVENT && ((a & 3) || a < f->x[SP] ||
                                a > (u32)bottom(1) - sizeof(Event))) return EINVAL;
        if (n == WAIT_EVENT && b) a |= 1;
        if (n == PUTC && a > 255) return EINVAL;
        u32 state = n == PUTC ? WAIT_TX : WAIT_RX;
        int r = try_io(state, a);
        if (r != WOULD_BLOCK) return (u32)r;
        t->wait = a;
        t->state = state;
        return 0;
    }
    case OWNER:
        if (a != DEV_LED && a != DEV_SEG) return EINVAL;
        return (u32)owner(a);
    case ACQUIRE:
    case RELEASE:
        if (!a || (a & ~DEV_ALL)) return EINVAL;
        if (n == ACQUIRE) {
            if (a & ~task_devices(t->type)) return EPERM;
            if (owner(a & ~t->owned) >= 0) return EBUSY;
            t->owned |= a;
        } else {
            if (a & ~t->owned) return EPERM;
            drop(t, a);
        }
        return 0;
    case LED:
    case SEG: {
        u32 mask = n == LED ? DEV_LED : DEV_SEG;
        if (a > 65535) return EINVAL;
        if (current && !(t->owned & mask)) return EPERM;
        if (!current && owner(mask) >= 0) return EBUSY;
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
    create(0, SHELL, registry[SHELL].entry, 0);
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
            /* LOAD disables fetch for the entire shared Live IMEM. */
            if (tasks[p].state == READY && !(loading && is_live(tasks[p].type)))
                return resume(p);
        }
        /* All blocked. Keep polling on the dispatcher stack without
         * consuming a slot, re-entering ECALL, or unwinding to a dead task. */
    }
}
