#include "shell.h"

static const char *const states[] = { "FREE", "READY", "RUNNING", "SLEEP", "WAIT_RX", "WAIT_TX", "WAIT_OUT" };
static const char *const errors[] = { "OK", "EPERM", "ESRCH", "EINVAL", "EBUSY",
                                      "ENOSPC", "ENOSYS", "EIO" };
static const char *const modes[] = { "sort", "syscall", "switch", "memory" };
/* The wire format stays plain ASCII. Host-only keys and ANSI rendering live
 * in shell_terminal.py. Raw UART retains compact help. */
static const char version[] = "TinyOS Live v1.5";
static const char machine[] = "Basys3  RV32IM+Zicsr  50MHz  5-stage";
static const char scheduling[] = "4 slots, cooperative round-robin";
static u64 started_at;
static const char hex[] = "0123456789ABCDEF";

static void hex16(unsigned word)
{
    text("0x");
    for (int shift = 12; shift >= 0; shift -= 4)
        put(hex[(word >> shift) & 15]);
}

int pid_of(unsigned kind)
{
    for (unsigned p = 0; p < NSLOT; ++p)
        if (call(TASKINFO, p, 1) == (int)kind) return (int)p;
    return ESRCH;
}

static int kind_of(const char *name)
{
    for (unsigned k = 0; k < APP; ++k)
        if (registry[k].entry && (k == SHELL || !(registry[k].flags & INTERNAL)) && equal(name, registry[k].name))
            return k;
    if (equal(name, "app")) return APP + active_bank;
    for (unsigned i = 0; i < NBANK; ++i)
        if (images[i].bytes && equal(name, images[i].meta.name)) return APP+i;
    return EINVAL;
}

/* A resident image survives termination. Only automatic images are replaceable.
 * Merely loading an image does not allocate a task slot. */
static unsigned free_banks(int launch)
{
    unsigned mask = 7 & ~kept, used = 0;
    for (unsigned p = 1; p < NSLOT; ++p) {
        int k = call(TASKINFO, p, 1);
        if (k < 0) continue;
        ++used;
        if (!is_live(k)) continue;
        mask &= ~(1u << (k-APP));
    }
    return launch && used == NSLOT-1 ? 0 : mask;
}

static void identify(unsigned kind, int pid)
{
    text(task_name(kind)); text(" (PID "); number(pid); put(')');
}

static void show_owner(unsigned device, int busy)
{
    int p = req(OWNER, device);
    int kind = p >= 0 ? call(TASKINFO, p, 1) : ESRCH;
    text(device == DEV_LED ? "LED: " : "SEG: ");
    if (p < 0) text("free");
    else {
        identify(kind, p);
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
    show_owner(DEV_LED, 0); text("  "); show_owner(DEV_SEG, 0); newline();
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
    unsigned count = 0;
    for (unsigned i = 0; i < NBANK; ++i) {
        Image *image = &images[i];
        if (!image->bytes) continue;
        ++count;
        if (image->meta.abi == 2) { text("bank "); number(i); put(' '); }
        text("app code="); number(image->bytes);
        text(" data="); number(image->data_bytes);
        text(" CRC32=0x");
        for (int shift = 28; shift >= 0; shift -= 4)
            put(hex[(image->crc >> shift) & 15]);
        if (image->meta.abi == 2 && (kept & (1u << i))) text(" keep");
        int p = pid_of(APP+i);
        if (p < 0) text(" ready");
        else { text(" PID "); number(p); }
        text(" name="); line_out(image->meta.name);
    }
    if (!count) line_out("No app - use load <path>");
}

static void list_apps(void)
{
    for (unsigned k = 1; k < APP; ++k) {
        if (!registry[k].entry || (registry[k].flags & INTERNAL)) continue;
        int p = pid_of(k);
        if (p < 0) { text(task_name(k)); text(" stopped"); }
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
    line_out("PID NAME          STATE         RUNS     YIELDS");
    for (unsigned p = 0; p < NSLOT; ++p) {
        int kind = call(TASKINFO, p, 1);
        if (kind < 0) continue;
        /* Snapshot before put() can block and let a finite task exit. */
        unsigned state = call(TASKINFO, p, 2);
        unsigned runs = call(TASKINFO, p, 3), yields = call(TASKINFO, p, 4);
        ++used;
        number(p); text("   "); field(task_name(kind), NAME_BYTES); field(states[state], 8);
        digits(runs, 1); put(' '); digits(yields, 1); newline();
    }
    number(used); line_out("/4 used");
}

static int launch(unsigned kind, unsigned param)
{
    int pid = call(SPAWN, kind, param);
    if (pid < 0) return pid;
    text("PID "); number(pid); newline();
    return 1;
}

/* No yield or UART write between the target lookup, KILL and SPAWN.
 * A PID is a slot, not a persistent identity. */
static int control(const char *target, int restart)
{
    int p = decimal(target);
    if (p < 0) {
        int k = equal(target, "sort") ? SORT : kind_of(target);
        if (k < 0) return k;
        p = pid_of(k);
        if (p < 0) return p;
    }
    int kind = call(TASKINFO, p, 1);
    if (kind < 0) return kind;
    unsigned arg = call(TASKINFO, p, 5);
    int rc = req(KILL, p);
    if (rc || !restart) return rc;
    return launch(kind, arg);
}

static void print_event(const Event *e, int foreground)
{
    if (e->type == EVENT_OUTPUT) {
        if (!foreground) {
            text("[PID "); number(e->pid); text("] "); text(task_name(e->kind)); text(": ");
        }
        for (unsigned i = 0; i < e->len; ++i) {
            int c = e->output[i];
            if (c == '\n') put('\r');
            put(c);
        }
        if (!foreground && e->output[e->len-1] != '\n') newline();
        return;
    }
    text("[PID "); number(e->pid); text("] "); text(e->name);
    text(e->type == EVENT_EXIT ? " exit " : ": ");
    unsigned val = (unsigned)e->value;
    if (e->value < 0) { put('-'); val = 0u - val; }
    number(val); newline();
}

static int program(unsigned kind, char **argv, int background)
{
    if (background) return launch(kind, (unsigned)argv);
    int pid = call(SPAWN, kind, (unsigned)argv);
    if (pid < 0) return pid;
    int partial = 0;
    for (;;) {
        Event e;
        int rc = call(WAIT_EVENT, (unsigned)&e, 1);
        if (rc) return rc;
        if (e.pid == (unsigned)pid && e.type == EVENT_EXIT) {
            if (partial) newline();
            if (e.value) print_event(&e, 0);
            return 1;
        }
        if (e.pid == (unsigned)pid && e.type == EVENT_OUTPUT)
            partial = e.output[e.len-1] != '\n';
        print_event(&e, e.pid == (unsigned)pid);
    }
}

/* Positive means the command already printed its response. */
static int execute(unsigned argc, char **argv, int *after_cr, int timed, int bg)
{
    const char *cmd = argv[0];
    int k = kind_of(cmd);
    if (is_live(k)) return program(k, argv, bg);
    if (timed || bg) return EINVAL;
    if (equal(cmd, "load") && argc <= 4) {
        int keep = argc == 4;
        if (keep && !equal(argv[3], "keep")) return EINVAL;
        int bank = -1;
        const char *name = argc >= 3 ? argv[2] : 0;
        if (argc == 1) {
            for (unsigned i = 0; i < NBANK; ++i)
                if (pid_of(APP+i) >= 0) return EBUSY;
        } else {
            bank = decimal(argv[1]);
            if ((unsigned)bank >= NBANK) return EINVAL;
            unsigned mask = free_banks(!keep);
            if (!(mask & (1u << bank))) return EBUSY;
            if (name) {
                int id = kind_of(name);
                if (is_live(id) && !(mask & (1u << (id-APP)))) return EBUSY;
            }
        }
        loading = 1;
        line_out("APP READY");
        *after_cr = 0;
        int error = receive_app(bank, name);
        loading = 0;
        if (error) line_out(images[bank < 0 ? 0 : bank].bytes ?
                            "EIO: previous app kept" : "EIO: reload app");
        else {
            if (bank < 0) kept = 7;
            else if (keep) kept |= 1u << bank;
            line_out("APP OK");
        }
        return 1;
    }
    if (argc == 1) {
        if (equal(cmd, "help")) help();
        else if (equal(cmd, "slots")) { text("SLOTS "); number(free_banks(1)); newline(); }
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
        int id = argc == 2 && equal(arg, "sort") ? SORT : kind_of(arg);
        if (id <= SHELL) return EINVAL;
        if (is_live(id)) return program(id, argv+1, 1);
        unsigned param = registry[id].default_arg;
        if (argc == 3 && registry[id].max_arg) param = decimal(argv[2]);
        else if (argc != 2) return EINVAL;
        return launch(id, param);
    }
    if (argc != 2) return EINVAL;
    if (equal(cmd, "unload")) {
        int id = kind_of(arg);
        if (!is_live(id)) return id < 0 ? ESRCH : EINVAL;
        if (pid_of(id) >= 0) return EBUSY;
        return unload_image(id-APP);
    }
    if (equal(cmd, "slots")) {
        unsigned avail = free_banks(0), empty = 0, same = 0;
        for (unsigned i = 0; i < NBANK; ++i) {
            if (!images[i].bytes) empty |= 1u << i;
            else if (equal(arg, images[i].meta.name)) same = 1u << i;
        }
        text("BANKS "); number(avail); put(' '); number(empty & avail);
        put(' '); number(same); put(' '); number(kept); newline();
        return 1;
    }
    if (equal(cmd, "help")) {
        const char *hint = topic(arg, 0);
        if (!hint) return EINVAL;
        line_out(hint);
        return 1;
    }
    if (equal(cmd, "led")) return led_command(arg);
    if (equal(cmd, "kill")) return control(arg, 0);
    if (equal(cmd, "restart")) return control(arg, 1);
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
        if (equal(cmd, "run") && equal(arg, "app") && !images[active_bank].bytes)
            text("No app - use load <path>");
        else {
            const char *word = equal(cmd, "help") && argc == 2 ? arg : cmd;
            const char *s = topic(word, 1);
            if (!s) text("try help");
            else if (same_word(word, s)) text(s);
            else { text("did you mean "); keyword(s); put('?'); }
        }
    } else if (rc == EBUSY && !equal(cmd, "load")) {
        int k = kind_of(equal(cmd, "run") || equal(cmd, "unload") ? arg : cmd);
        unsigned mask = equal(cmd, "led") ? DEV_LED : k < 0 ? 0 : task_devices(k);
        int pid = k > 0 ? pid_of(k) : ESRCH;
        if (equal(cmd, "bench")) text(" stop other tasks, check ps");
        else if ((mask & DEV_LED) && req(OWNER, DEV_LED) >= 0) {
            put(' '); show_owner(DEV_LED, 1);
        } else if ((mask & DEV_SEG) && req(OWNER, DEV_SEG) >= 0) {
            put(' '); show_owner(DEV_SEG, 1);
        } else if (pid >= 0) {
            put(' '); identify(k, pid); text(", try kill "); number(pid);
        } else text(" check ps");
    } else if (rc == ENOSPC) text(" 4/4 used, check ps");
    else if (rc == ESRCH) text(" check ps");
    else if (rc == EPERM) text(" shell is protected");
    newline();
}

static void command(char *p, int *after_cr)
{
    char *args[MAX_ARGS+3], **argv = args;
    unsigned argc = 0;
    for (;;) {
        while (*p == ' ' || *p == '\t') ++p;
        if (!*p) break;
        if (argc == MAX_ARGS+2) { explain(EINVAL, argc, argv); return; }
        argv[argc++] = p;
        while (*p && *p != ' ' && *p != '\t') ++p;
        if (*p) *p++ = 0;
        if (argc == 1 && equal(args[0], "echo")) { line_out(p); return; }
    }
    if (!argc) return;
    int timed = equal(args[0], "time");
    int bg = equal(args[argc-1], "&");
    if (bg) --argc;
    args[argc] = 0;
    if (timed) { ++argv; if (argc) --argc; }
    if (!argc || (timed && bg)) { line_out("EINVAL"); return; }
    u64 start = timed ? clock_ticks() : 0;
    int rc = execute(argc, argv, after_cr, timed, bg);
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
            Event ev;
            int c = req(WAIT_EVENT, (unsigned)&ev);
            if (!c && ev.type == EVENT_INPUT) c = ev.value;
            else if (!c) {
                newline();
                print_event(&ev, 0);
                line[len] = 0;
                text(prompt); text(line);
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
