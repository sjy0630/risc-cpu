#ifndef TINYOS_ABI_H
#define TINYOS_ABI_H

/* Keep the v1.2 type and ECALL numbers stable for AP01 programs. */
enum { SHELL, BLINK, SORT, BENCH, RIDER,
#ifdef KERNEL_TEST
       TEST_REPORT,
#endif
       APP = 6, APP_B, APP_C,
#ifdef KERNEL_TEST
       TEST_WORKER,
#endif
       TASK_TYPES };
enum { DEV_LED = 1, DEV_SEG = 2, DEV_ALL = DEV_LED | DEV_SEG };
enum { NSLOT = 4, NBANK = 3, MAX_ARGS = 12, LIVE_ABI = 1, NAME_BYTES = 14 };
enum { APP_PC = 0x4000, APP_BYTES = 4096, APP_DATA = 0x1800,
       APP_SNAPSHOT = 0x1000, APP_DATA_BYTES = 2048 };
enum { FREE, READY, RUNNING, SLEEP, WAIT_RX, WAIT_TX, WAIT_OUT };
enum { EXIT, PUTC, GETC, LED, SWITCH, CYCLE, YIELD, SLEEP_MS, GETPID, SEG,
       INSTRET, BUTTON, SPAWN, KILL, TASKINFO, REBOOT,
       ACQUIRE, RELEASE, OWNER, WAIT_EVENT, NOTIFY, WRITE };
enum { EPERM = -1, ESRCH = -2, EINVAL = -3, EBUSY = -4, ENOSPC = -5,
       ENOSYS = -6, EIO = -7 };

/* WAIT_EVENT writes a complete record to the Shell's stack. GETC is byte-only. */
enum { EVENT_INPUT, EVENT_EXIT, EVENT_MESSAGE, EVENT_OUTPUT };
typedef struct {
    unsigned type, pid, kind, arg;
    int value;
    /* A later load may replace the live image before this event is read. */
    char name[NAME_BYTES];
    unsigned char len;
    char output[48];
} Event;

#endif
