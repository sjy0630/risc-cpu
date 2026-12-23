#ifndef TINYOS_ABI_H
#define TINYOS_ABI_H

/* ABI shared by application wrappers and the trap dispatcher. The numeric
 * values are also the public TASKINFO type/state values in docs/Kernel.md.
 * ECALL uses a7 = service, a0/a1 = arguments. CYCLE and INSTRET return
 * a1:a0, all other services return their value or a negative error in a0.
 */
enum { SHELL, BLINK, SORT, BENCH, RIDER, PRIME };
#ifdef KERNEL_TEST
enum { TEST_WORKER = 6 };
#endif
/* GETC never consumes a byte when it reports an asynchronous completion. */
enum { JOB_DONE = 256, PRIME_LIMIT = 1000000 };
struct completion { unsigned limit, count, pid; };
extern volatile struct completion done;
enum { FREE, READY, RUNNING, SLEEP, WAIT_RX, WAIT_TX };
enum { EXIT, PUTC, GETC, LED, SWITCH, CYCLE, YIELD, SLEEP_MS, GETPID, SEG,
       INSTRET, BUTTON, SPAWN, KILL, TASKINFO, REBOOT };
enum { EPERM = -1, ESRCH = -2, EINVAL = -3, EBUSY = -4, ENOSPC = -5,
       ENOSYS = -6, EIO = -7 };

#endif
