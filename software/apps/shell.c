#include "apps.h"

static const char *const names[] = { "shell", "blink", "sort", "bench", "rider", "prime", "app" };
static const char *const states[] = { "FREE", "READY", "RUNNING", "SLEEP", "WAIT_RX", "WAIT_TX" };
static const char *const errors[] = { "OK", "EPERM", "ESRCH", "EINVAL", "EBUSY",
                                      "ENOSPC", "ENOSYS", "EIO" };
static const char *const modes[] = { "sort", "syscall", "switch", "memory" };
/* The wire format stays plain ASCII. Host-only keys and ANSI rendering live
 * in shell_terminal.py. Keep the same command help in a raw UART session. */
static const char version[] = "TinyOS Live v1.2";
static const char machine[] = "Basys3  RV32IM+Zicsr  50MHz  5-stage";
static const char scheduling[] = "4 slots, cooperative round-robin";
static const char manual[] =
    "#System   \0"
    "help [cmd]  e.g. help prime\0"
    "info CPU, memory and GPIO\0version OS release\0uptime seconds since start\0"
    "echo TEXT\0reboot return to Boot\0"
    "#Tasks    \0"
    "ps RUNS=dispatches YIELDS=voluntary yields\0apps built-ins and user app\0"
    "run blink|sort|rider|app or run prime [0..1000000]\0"
    "kill PID|name  e.g. kill blink\0restart PID|name  e.g. restart blink\0"
    "load AP01 upload; on PC type 'load path'\0appinfo code/data bytes and CRC32 of current app\0"
    "#GPIO     \0"
    "gpio pins and owners\0sw read switches\0led 0x0000..0xFFFF\0"
    "#Compute  \0"
    "fib 0..47  e.g. fib 30\0prime 0..10000  foreground, e.g. prime 1000\r\nrun prime [0..1000000]  background, default 100000\0"
    "sort 9 3 7 1 (four digits, ascending)\0matmul A B 2x2 digits; N A B N x N; M K N A B M x K * K x N\0"
    "time fib|prime|sort|matmul ...  e.g. time fib 30\0"
    "bench sort|syscall|switch|memory (stop other tasks)\0"
    "#PC       \0history recent commands\0clear screen\0top live ps (q exits)\0"
    "mm interactive matrix multiply (PC terminal)\0exit disconnect terminal\0";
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

static void digits(unsigned n, int padded)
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

static void number(unsigned n) { digits(n, 0); }

static int equal(const char *a, const char *b)
{
    while (*a && *a == *b) { ++a; ++b; }
    return *a == *b;
}

static void newline(void) { text("\r\n"); }
static void line_out(const char *s) { text(s); newline(); }

/* CYCLE snapshots both halves within one ECALL. Start uptime at Shell
 * entry, independent of how long the previous image or Boot ran. */
typedef unsigned long long u64;
static u64 started_at;
static u64 clock_ticks(void)
{
    register unsigned lo __asm__("a0");
    register unsigned hi __asm__("a1");
    register unsigned svc __asm__("a7") = CYCLE;
    __asm__ volatile ("ecall" : "=r"(lo), "=r"(hi) : "r"(svc) : "memory");
    return ((u64)hi << 32) | lo;
}

/* RV32I long division. The largest divisor here is 50,000,000.
 * Even after a left shift the partial remainder fits in 32 bits. */
static u64 divide(u64 n, unsigned divisor)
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

static void wide_number(u64 n)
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

static const char *next_entry(const char *s)
{
    while (*s++) { }
    return s;
}

static void keyword(const char *s)
{
    while (*s && *s != ' ') put(*s++);
}

/* Print one manual entry as an aligned two-column row: the command keyword
 * in a fixed-width left column, then the usage/description. A CR/LF inside
 * an entry continues on a new row aligned under the description. */
static void entry_line(const char *s)
{
    const char *p = s;
    unsigned width = 0;
    text("  ");
    while (*p && *p != ' ') {
        put(*p++);
        ++width;
    }
    do {
        put(' ');
        ++width;
    } while (width < 9);
    if (*p == ' ') ++p;
    for (;;) {
        if (*p == '\r' || *p == '\n') {
            while (*p == '\r' || *p == '\n') ++p;
            newline();
            if (!*p) return;
            for (unsigned i = 0; i < 11; ++i) put(' ');
            continue;
        }
        if (!*p) break;
        put(*p++);
    }
    newline();
}

/* Scan NUL-separated help entries. Avoid a second table of strings
 * and RV32 pointers in the 3 KiB static data area. */
static void help(void)
{
    unsigned first = 1;
    for (const char *s = manual; *s; s = next_entry(s)) {
        if (*s == '#') {
            if (!first) newline();
            const char *p = s + 1;
            const char *end = p;
            while (*end) ++end;
            while (end > p && end[-1] == ' ') --end;
            while (p < end) put(*p++);
            newline();
            first = 0;
        } else {
            entry_line(s);
        }
    }
    text("  load <path> upload  exit disconnect  Ctrl+C/U/L edit\r\n");
    line_out("help <cmd> for usage, e.g. help prime  |  help keys on PC");
}

static int same_word(const char *p, const char *s)
{
    while (*p && *p == *s) { ++p; ++s; }
    return !*p && (!*s || *s == ' ');
}

/* Suggest one insertion, deletion, substitution or adjacent swap. Never
 * execute a corrected spelling, especially for kill and reboot. */
static const char *topic(const char *word, int suggest)
{
    const char *match = 0;
    for (const char *s = manual; *s; s = next_entry(s)) {
        if (*s == '#') continue;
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

static int pid_of(unsigned kind)
{
    for (unsigned p = 0; p < 4; ++p)
        if (call(TASKINFO, p, 1) == (int)kind) return (int)p;
    return ESRCH;
}

static int kind_of(const char *name)
{
    for (unsigned k = SHELL; k <= APP; ++k)
        if (k != BENCH && equal(name, names[k])) return (int)k;
    return EINVAL;
}

static void identify(unsigned kind, int pid)
{
    text(names[kind]); text(" (PID "); number(pid); put(')');
}

/* Only the built-in device tasks can own LED and SEG. */
static int owner(unsigned kind)
{
    int p = pid_of(kind);
    if (p < 0) p = pid_of(RIDER);
    return p;
}

static void show_owner(unsigned kind, int busy)
{
    int p = owner(kind);
    text(kind == BLINK ? "LED: " : "SEG: ");
    if (p < 0) text("free");
    else {
        identify(call(TASKINFO, p, 1), p);
        if (busy) { text(", try kill "); number(p); }
    }
}

/* M-mode diagnostic readback only. All writes go through the kernel. */
static void show_gpio(void)
{
    volatile const unsigned *gpio = (volatile const unsigned *)0x40000000u;
    unsigned sw = gpio[0], btn = gpio[1], led = gpio[2], seg = gpio[3];
    text("SW="); hex16(sw);
    text(" BTN="); hex16(btn);
    text(" LED="); hex16(led);
    text(" SEG="); hex16(seg);
    newline();
    show_owner(BLINK, 0); text("  "); show_owner(SORT, 0); newline();
}

static void show_info(void)
{
    extern char __text_end[], __bss_end[];
    line_out(version); line_out(machine); line_out(scheduling);
    text("IMEM "); number((unsigned)__text_end);
    text("/16384 B + 4KiB app\r\n16KiB DMEM  static ");
    number((unsigned)__bss_end - 0x2000u);
    line_out("/3072 B  5x1KiB stacks");
    show_gpio();
}

static void app_info(void)
{
    if (!app_bytes) { line_out("No app - use load <path>"); return; }
    text("app code="); number(app_bytes);
    text(" data="); number(app_data_bytes);
    text(" CRC32=0x");
    for (int shift = 28; shift >= 0; shift -= 4)
        put(hex[(app_crc >> shift) & 15]);
    int p = pid_of(APP);
    if (p < 0) text(" ready");
    else { text(" PID "); number(p); }
    newline();
}

static void list_apps(void)
{
    for (unsigned k = BLINK; k < APP; ++k) {
        if (k == BENCH) continue;
        int p = pid_of(k);
        if (p < 0) { text(names[k]); text(" stopped"); }
        else identify(k, p);
        newline();
    }
    app_info();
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

static void field(const char *s, unsigned width)
{
    while (*s && width) { put(*s++); --width; }
    while (width--) put(' ');
}

static void list_tasks(void)
{
    unsigned used = 0;
    line_out("PID NAME   STATE         RUNS     YIELDS");
    for (unsigned p = 0; p < 4; ++p) {
        int kind = call(TASKINFO, p, 1);
        if (kind < 0) continue;
        /* Snapshot before put() can block and let a finite task exit. */
        unsigned state = call(TASKINFO, p, 2);
        unsigned runs = call(TASKINFO, p, 3), yields = call(TASKINFO, p, 4);
        ++used;
        number(p); text("   "); field(names[kind], 7); field(states[state], 8);
        digits(runs, 1); put(' '); digits(yields, 1); newline();
    }
    number(used); line_out("/4 used");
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

/* ---- General matmul: matmul N A B (row-major N*N integers each) ----
 * A and B are either compact digit strings (N*N digits, 0..9) or
 * comma-separated signed decimal integers. The Shell owns the UART, so
 * the result is printed one row at a time without storing matrices. */
static int mat_digits(const char *s)
{
    for (; *s; ++s)
        if (*s < '0' || *s > '9') return 0;
    return 1;
}

static unsigned mat_len(const char *s)
{
    unsigned n = 0;
    while (s[n]) ++n;
    return n;
}

/* Number of comma-separated signed decimal tokens, or 0 if malformed. */
static unsigned mat_count(const char *s)
{
    unsigned count = 0;
    if (!*s) return 0;
    for (;;) {
        if (*s == '-') ++s;
        if (*s < '0' || *s > '9') return 0;
        while (*s >= '0' && *s <= '9') ++s;
        ++count;
        if (!*s) return count;
        if (*s != ',') return 0;
        ++s;
        if (!*s) return 0;
    }
}

/* 1 = valid argument of need elements; *is_list selects comma-list mode. */
static int mat_arg(const char *s, unsigned need, unsigned *is_list)
{
    if (mat_digits(s) && mat_len(s) == need) {
        *is_list = 0;
        return 1;
    }
    if (mat_count(s) == need) {
        *is_list = 1;
        return 1;
    }
    return 0;
}

/* Signed decimal value of token idx in a validated comma list. */
static int mat_list_get(const char *s, unsigned idx)
{
    for (;;) {
        int neg = 0;
        if (*s == '-') { neg = 1; ++s; }
        unsigned v = 0;
        while (*s >= '0' && *s <= '9') {
            v = (v << 3) + (v << 1) + (unsigned)(*s - '0');
            ++s;
        }
        if (!idx) {
            int r = (int)v;
            return neg ? -r : r;
        }
        --idx;
        ++s; /* comma */
    }
}

/* RV32I has no multiply instruction; keep the Shell free of libgcc helpers. */
static unsigned mul32(unsigned a, unsigned b)
{
    unsigned r = 0;
    volatile unsigned bits = b;   /* keep GCC from turning this into __mulsi3 */
    while (bits) {
        if (bits & 1) r += a;
        a <<= 1;
        bits >>= 1;
    }
    return r;
}

/* rows*cols without emitting __mulsi3 (GCC would fold a plain add loop). */
static unsigned mat_elements(unsigned rows, unsigned cols)
{
    volatile unsigned total = 0;
    for (unsigned t = 0; t < rows; ++t) total += cols;
    return total;
}

/* A is M x K and B is K x N, both row-major. */
static int matrix_rect(unsigned m, unsigned k, unsigned n,
                       const char *a, const char *b)
{
    if (m < 1 || k < 1 || n < 1 || m > 32 || k > 32 || n > 32) return EINVAL;
    unsigned need_a = mat_elements(m, k);
    unsigned need_b = mat_elements(k, n);
    unsigned list_a = 0, list_b = 0;
    if (!mat_arg(a, need_a, &list_a) || !mat_arg(b, need_b, &list_b)) return EINVAL;
    unsigned start = req(CYCLE, 0);
    unsigned arow = 0;
    for (unsigned i = 0; i < m; ++i) {
        for (unsigned j = 0; j < n; ++j) {
            int sum = 0;
            unsigned ak = arow, bk = j;
            for (unsigned t = 0; t < k; ++t, ++ak, bk += n) {
                int x = list_a ? mat_list_get(a, ak) : a[ak] - '0';
                int y = list_b ? mat_list_get(b, bk) : b[bk] - '0';
                sum += (int)mul32((unsigned)x, (unsigned)y);
            }
            if (j) put(' ');
            if (sum < 0) {
                put('-');
                number(0u - (unsigned)sum);
            } else number((unsigned)sum);
        }
        newline();
        arow += k;
    }
    unsigned ticks = (unsigned)req(CYCLE, 0) - start;
    text("Cycles: "); number(ticks); newline();
    return 1;
}

static int launch(unsigned kind, unsigned param)
{
    int pid = call(SPAWN, kind, param);
    if (pid < 0) return pid;
    text("PID "); number(pid); newline();
    return 1;
}

static unsigned prime_limit;

/* No yield or UART write between the target lookup, KILL and SPAWN.
 * A PID is a slot, not a persistent identity. */
static int control(const char *target, int restart)
{
    int p = decimal(target);
    if (p < 0) {
        int k = kind_of(target);
        if (k < 0) return k;
        p = pid_of(k);
        if (p < 0) return p;
    }
    int kind = call(TASKINFO, p, 1);
    if (kind < 0) return kind;
    int rc = req(KILL, p);
    if (rc || !restart) return rc;
    return launch(kind, kind == PRIME ? prime_limit : 0);
}

/* Positive means the command already printed its response. */
static int execute(unsigned argc, char **argv, int *after_cr)
{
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
        newline();
        return 1;
    }
    if (equal(cmd, "matmul")) {
        if (argc == 1) return matrix("1234", "5678");
        if (argc == 3) return matrix(argv[1], argv[2]);
        if (argc == 4) {
            unsigned n = decimal(argv[1]);
            if (n < 1 || n > 32) return EINVAL;
            return matrix_rect(n, n, n, argv[2], argv[3]);
        }
        if (argc == 6) {
            unsigned m = decimal(argv[1]), k = decimal(argv[2]), n = decimal(argv[3]);
            if (m < 1 || k < 1 || n < 1 || m > 32 || k > 32 || n > 32) return EINVAL;
            return matrix_rect(m, k, n, argv[4], argv[5]);
        }
        return EINVAL;
    }
    if (argc == 1) {
        if (equal(cmd, "help")) help();
        else if (equal(cmd, "load")) {
            if (pid_of(APP) >= 0) return EBUSY;
            line_out("APP READY");
            *after_cr = 0; /* AP01 consumes any optional LF after load. */
            if (receive_app()) return EIO;
            line_out("APP OK");
        }
        else if (equal(cmd, "info")) show_info();
        else if (equal(cmd, "version")) line_out(version);
        else if (equal(cmd, "gpio")) show_gpio();
        else if (equal(cmd, "ps")) list_tasks();
        else if (equal(cmd, "appinfo")) app_info();
        else if (equal(cmd, "apps")) list_apps();
        else if (equal(cmd, "uptime")) {
            u64 sec = divide(clock_ticks() - started_at, 50000000);
            text("Uptime "); wide_number(sec); line_out(" s");
        } else if (equal(cmd, "sw")) {
            hex16(req(SWITCH, 0)); newline();
        } else if (equal(cmd, "reboot")) {
            line_out("Rebooting");
            req(REBOOT, 0);
        } else return EINVAL;
        return 1;
    }

    const char *arg = argv[1];
    if (equal(cmd, "run")) {
        int id = kind_of(arg);
        unsigned param = 0;
        if (id <= SHELL) return EINVAL;
        if (id == PRIME && argc <= 3) param = argc == 3 ? decimal(argv[2]) : 100000;
        else if (argc != 2) return EINVAL;
        int rc = launch(id, param);
        if (rc > 0 && id == PRIME) prime_limit = param;
        return rc;
    }
    if (argc != 2) return EINVAL;
    if (equal(cmd, "help")) {
        if (!topic(arg, 0)) return EINVAL;
        for (const char *e = manual; *e; e = next_entry(e)) {
            if (*e != '#' && same_word(arg, e)) entry_line(e);
        }
        return 1;
    }
    if (equal(cmd, "led")) return led_command(arg);
    if (equal(cmd, "kill")) return control(arg, 0);
    if (equal(cmd, "restart")) return control(arg, 1);
    unsigned n = decimal(arg);
    if (equal(cmd, "fib") && n <= 47) {
        unsigned a = 0, b = 1;
        while (n--) { unsigned sum = a + b; a = b; b = sum; }
        number(a); newline();
        return 1;
    }
    if (equal(cmd, "prime") && n <= 10000) {
        number(count_primes(n)); newline();
        return 1;
    }
    if (equal(cmd, "bench"))
        for (unsigned m = 0; m < 4; ++m)
            if (equal(arg, modes[m])) return bench(m);
    return EINVAL;
}

static void explain(int rc, unsigned argc, char **argv)
{
    const char *cmd = argv[0], *arg = argc > 1 ? argv[1] : "";
    text(errors[-rc]);
    if (rc == EINVAL) {
        put(' ');
        if (equal(cmd, "run") && equal(arg, "app") && !app_bytes)
            text("No app - use load <path>");
        else if (equal(cmd, "prime") && argc == 2 &&
                 decimal(arg) > 10000 && decimal(arg) <= PRIME_LIMIT) {
            text("try run prime "); text(arg);
        } else {
            const char *word = equal(cmd, "help") && argc == 2 ? arg : cmd;
            const char *s = topic(word, 1);
            if (!s) text("try help");
            else if (same_word(word, s)) text(s);
            else { text("did you mean "); keyword(s); put('?'); }
        }
    } else if (rc == EBUSY && !equal(cmd, "load")) {
        int k = equal(cmd, "led") ? BLINK : kind_of(arg);
        if (equal(cmd, "bench")) text(" stop other tasks, check ps");
        else if ((k == BLINK || k == RIDER) && owner(BLINK) >= 0) {
            put(' '); show_owner(BLINK, 1);
        } else if ((k == SORT || k == RIDER) && owner(SORT) >= 0) {
            put(' '); show_owner(SORT, 1);
        } else if ((k == PRIME || k == APP) && pid_of(k) >= 0) {
            int pid = pid_of(k);
            put(' '); identify(k, pid); text(", try kill "); number(pid);
        } else text(" check ps");
    } else if (rc == ENOSPC) text(" 4/4 used, check ps");
    else if (rc == ESRCH) text(" check ps");
    else if (rc == EPERM) text(" shell is protected");
    newline();
}

static void command(char *p, int *after_cr)
{
    char *args[6], **argv = args;
    unsigned argc = 0;
    for (;;) {
        while (*p == ' ' || *p == '\t') ++p;
        if (!*p) break;
        if (argc == 6) { explain(EINVAL, argc, argv); return; }
        argv[argc++] = p;
        while (*p && *p != ' ' && *p != '\t') ++p;
        if (*p) *p++ = 0;
        if (argc == 1 && equal(args[0], "echo")) { line_out(p); return; }
    }
    if (!argc) return;
    int timed = equal(args[0], "time");
    u64 start = 0;
    if (timed) {
        if (argc == 1 || !(equal(args[1], "fib") || equal(args[1], "prime") ||
                           equal(args[1], "sort") || equal(args[1], "matmul"))) {
            explain(EINVAL, argc, argv);
            return;
        }
        ++argv; --argc;
        start = clock_ticks();
    }
    int rc = execute(argc, argv, after_cr);
    if (rc <= 0) explain(rc, argc, argv);
    else if (timed) {
        u64 elapsed = clock_ticks() - start;
        text("Time "); wide_number(elapsed); text(" cycles (");
        wide_number(divide(elapsed, 50)); line_out(" us)");
    }
}

void shell(unsigned unused)
{
    (void)unused;
    char line[256];
    int after_cr = 0;
    started_at = clock_ticks();
    line_out(version); line_out(machine);
    text("[ OK ] "); line_out(scheduling);
    line_out("[ OK ] UART 115200   help | exit | Ctrl+C/U/L");
    for (;;) {
        const char *prompt = "tinyos > ";
        text(prompt);
        unsigned len = 0, received = 0;
        int bad = 0;
        int cancel = 0;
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
            if (c == 3) {           /* Ctrl+C: cancel the current input line */
                text("^C\r\n");
                len = 0;
                cancel = 1;
                after_cr = 0;
                break;
            }
            if (c == '\n' && after_cr) { after_cr = 0; continue; }
            after_cr = c == '\r';
            if (after_cr || c == '\n') break;
            if (c < 0) bad = EIO;
            if (bad) continue;
            if (c == 8 || c == 127) {
                if (len) { --len; text("\b \b"); }
            } else if (c == 0x15) { /* Ctrl+U: clear the whole input line */
                unsigned old = len;
                len = 0;
                text("\r"); text(prompt);
                for (unsigned i = 0; i < old; ++i) put(' ');
                text("\r"); text(prompt);
            } else if (c == 0x0c) { /* Ctrl+L: clear the screen and redraw */
                text("\x1b[2J\x1b[H");
                text(prompt);
                for (unsigned i = 0; i < len; ++i) put(line[i]);
            } else if (len == sizeof(line)-1 || (c < 32 && c != '\t') || c > 126) {
                bad = EINVAL;       /* discard through newline, never run a prefix */
            } else {
                line[len++] = (char)c;
                put(c);
            }
        }
        if (cancel) continue;
        text("\r\n");
        line[len] = 0;
        if (bad) line_out(errors[-bad]);
        else command(line, &after_cr);
    }
}
