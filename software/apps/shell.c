#include "apps.h"

static const char *const names[] = { "shell", "blink", "sort", "bench", "rider", "prime", "app" };
static const char *const states[] = { "FREE", "READY", "RUNNING", "SLEEP", "WAIT_RX", "WAIT_TX" };
static const char *const errors[] = { "OK", "EPERM", "ESRCH", "EINVAL", "EBUSY",
                                      "ENOSPC", "ENOSYS", "EIO" };
static const char *const modes[] = { "sort", "syscall", "switch", "memory" };
static const char usage[] = "help  info  ps  sw  led 0x1234  kill PID  reboot\r\n"
                            "load  run app  (PC: Ctrl+L for .c or .app)\r\n"
                            "run blink|sort|rider  run prime [0..1000000]\r\n"
                            "fib 0..47  prime 0..10000  sort 9 3 7 1  matmul [1234 5678]\r\n"
                            "bench sort|syscall|switch|memory\r\n";
static const char banner[] = "TinyOS Live RV32I+Zicsr 50MHz 16KiB IMEM + 4KiB app, 16KiB DMEM\r\n"
                             "4 slots, cooperative round-robin\r\n";
static const char hex[] = "0123456789ABCDEF";

static void put(int c)
{
    static unsigned count;
    req(PUTC, c);
    if (!(++count & 15)) yield();
}

static void text(const char *s)
{
    while (*s) put(*s++);
}

static void number(unsigned n)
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
        }
    }
}

static int equal(const char *a, const char *b)
{
    while (*a && *a == *b) { ++a; ++b; }
    return *a == *b;
}

/* Bounded before multiplication, including on 63-digit input. */
static unsigned decimal(const char *p)
{
    unsigned n = 0;
    while (*p) {
        unsigned digit = *p++ - '0';
        if (digit > 9 || n > PRIME_LIMIT/10) return ~0u;
        n = 10*n + digit;
    }
    return n;
}

static void hex16(unsigned word)
{
    text("0x");
    for (int shift = 12; shift >= 0; shift -= 4)
        put(hex[(word >> shift) & 15]);
}

/* M-mode diagnostic readback only. All writes go through the kernel so
 * a snapshot can never disturb blink or sort's device ownership. */
static void show_info(void)
{
    volatile const unsigned *gpio = (volatile const unsigned *)0x40000000u;
    unsigned sw = gpio[0], btn = gpio[1], led = gpio[2], seg = gpio[3];
    text(banner);
    text("SW="); hex16(sw);
    text(" BTN="); hex16(btn);
    text(" LED="); hex16(led);
    text(" SEG="); hex16(seg);
    text("\r\n");
}

static int led_command(const char *p)
{
    if (p[0] != '0' || p[1] != 'x' || !p[2]) return EINVAL;
    unsigned value = 0;
    for (unsigned i = 2; p[i]; ++i) {
        unsigned d = p[i];
        if (i >= 6) return EINVAL;
        if (d >= '0' && d <= '9') d -= '0';
        else {
            d |= 32;
            if (d < 'a' || d > 'f') return EINVAL;
            d -= 'a' - 10;
        }
        value = (value << 4) | d;
    }
    return req(LED, value);
}

static void list_tasks(void)
{
    text("PID NAME STATE RUNS YIELDS\r\n");
    for (unsigned p = 0; p < 4; ++p) {
        int kind = call(TASKINFO, p, 1);
        if (kind < 0) continue;
        /* Snapshot before put() can block and let a finite task exit. */
        unsigned state = call(TASKINFO, p, 2);
        unsigned runs = call(TASKINFO, p, 3), yields = call(TASKINFO, p, 4);
        number(p); put(' '); text(names[kind]); put(' ');
        text(states[state]); put(' ');
        number(runs); put(' ');
        number(yields); text("\r\n");
    }
}

static int bench(unsigned mode)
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

/* Two row-major 2x2 matrices of decimal digits. Shift and add on RV32I. */
static int matrix(const char *a, const char *b)
{
    for (unsigned i = 0; i < 4; ++i)
        if ((unsigned)(a[i]-'0') > 9 || (unsigned)(b[i]-'0') > 9) return EINVAL;
    if (a[4] || b[4]) return EINVAL;
    unsigned out[4];
    unsigned start = req(CYCLE, 0);
    for (unsigned i = 0; i < 4; ++i) {
        unsigned sum = 0;
        for (unsigned k = 0; k < 2; ++k) {
            unsigned x = a[(i & 2)+k] - '0';
            for (unsigned y = b[2*k+(i & 1)]-'0'; y; y >>= 1, x <<= 1)
                if (y & 1) sum += x;
        }
        out[i] = sum;
    }
    unsigned ticks = (unsigned)req(CYCLE, 0) - start;
    for (unsigned i = 0; i < 4; ++i) {
        number(out[i]);
        text(i & 1 ? "\r\n" : " ");
    }
    text("Cycles: "); number(ticks); text("\r\n");
    return 1;
}

/* Positive means the command already printed its response. */
static int command(char *p, int *after_cr)
{
    char *argv[5];
    unsigned argc = 0;
    for (;;) {
        while (*p == ' ' || *p == '\t') ++p;
        if (!*p) break;
        if (argc == 5) return EINVAL;
        argv[argc++] = p;
        while (*p && *p != ' ' && *p != '\t') ++p;
        if (*p) *p++ = 0;
    }
    if (!argc) return 1;
    const char *cmd = argv[0];
    if (equal(cmd, "sort") && argc == 5) {
        unsigned v = 0;
        for (unsigned i = 1; i <= 4; ++i) {
            unsigned d = decimal(argv[i]);
            if (d > 9) return EINVAL;
            v = (v << 4) | d;
        }
        v = sort_digits(v, 0);
        for (int shift = 12; shift >= 0; shift -= 4) {
            if (shift != 12) put(' ');
            put('0' + ((v >> shift) & 15));
        }
        text("\r\n");
        return 1;
    }
    if (equal(cmd, "matmul")) {
        if (argc == 1) return matrix("1234", "5678");
        if (argc == 3) return matrix(argv[1], argv[2]);
        return EINVAL;
    }
    if (argc == 1) {
        if (equal(cmd, "help")) text(usage);
        else if (equal(cmd, "load")) {
            for (unsigned p = 1; p < 4; ++p)
                if (call(TASKINFO, p, 1) == APP) return EBUSY;
            text("APP READY\r\n");
            *after_cr = 0; /* AP01 consumes any optional LF after load. */
            if (receive_app()) return EIO;
            text("APP OK\r\n");
        }
        else if (equal(cmd, "info")) show_info();
        else if (equal(cmd, "ps")) list_tasks();
        else if (equal(cmd, "sw")) {
            hex16(req(SWITCH, 0));
            text("\r\n");
        } else if (equal(cmd, "reboot")) {
            text("Rebooting\r\n");
            req(REBOOT, 0);
        } else return EINVAL;
        return 1;
    }

    const char *arg = argv[1];
    if (equal(cmd, "run")) {
        unsigned id, param = 0;
        for (id = BLINK; id <= APP; ++id)
            if (id != BENCH && equal(arg, names[id])) break;
        if (id > APP) return EINVAL;
        if (id == PRIME && argc <= 3) param = argc == 3 ? decimal(argv[2]) : 100000;
        else if (argc != 2) return EINVAL;
        int pid = call(SPAWN, id, param);
        if (pid < 0) return pid;
        text("PID "); number(pid); text("\r\n");
        return 1;
    }
    if (argc != 2) return EINVAL;
    if (equal(cmd, "led")) return led_command(arg);
    unsigned n = decimal(arg);
    if (equal(cmd, "kill")) return req(KILL, n);
    if (equal(cmd, "fib") && n <= 47) {
        unsigned a = 0, b = 1;
        while (n--) { unsigned sum = a + b; a = b; b = sum; }
        number(a); text("\r\n");
        return 1;
    }
    if (equal(cmd, "prime") && n <= 10000) {
        number(count_primes(n)); text("\r\n");
        return 1;
    }
    if (equal(cmd, "bench"))
        for (unsigned m = 0; m < 4; ++m)
            if (equal(arg, modes[m])) return bench(m);
    return EINVAL;
}

void shell(unsigned unused)
{
    (void)unused;
    char line[64];
    int after_cr = 0;
    text(banner);
    for (;;) {
        const char *prompt = "tinyos > ";
        text(prompt);
        unsigned len = 0, received = 0;
        int bad = 0;
        for (;;) {
            int c = req(GETC, 0);
            if (c == JOB_DONE || c == APP_DONE) {
                text("\r\n[PID ");
                if (c == JOB_DONE) {
                    number(done.pid); text("] prime "); number(done.limit);
                    text(" = "); number(done.count);
                    done.pid = 0;
                } else {
                    unsigned val = app_result;
                    number(app_pid); text("] app = ");
                    if ((int)val < 0) { put('-'); val = 0u - val; }
                    number(val);
                    app_pid = 0;
                }
                line[len] = 0;
                text("\r\n"); text(prompt); text(line);
                continue;
            }
            if (!(++received & 15)) yield();
            if (c == '\n' && after_cr) { after_cr = 0; continue; }
            after_cr = c == '\r';
            if (after_cr || c == '\n') break;
            if (c < 0) bad = EIO;
            if (bad) continue;
            if (c == 8 || c == 127) {
                if (len) { --len; text("\b \b"); }
            } else if (len == sizeof(line)-1 || (c < 32 && c != '\t') || c > 126) {
                bad = EINVAL;       /* discard through newline, never run a prefix */
            } else {
                line[len++] = (char)c;
                put(c);
            }
        }
        text("\r\n");
        line[len] = 0;
        int rc = bad ? bad : command(line, &after_cr);
        if (rc <= 0) { text(errors[-rc]); text("\r\n"); }
        if (rc == EINVAL) text(usage);
    }
}
