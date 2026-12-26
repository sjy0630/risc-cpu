    .section .text.start, "ax"
    .globl _start
    .type _start, @function
_start:
    # Boot reaches us via jalr, not a reset. Do not reuse its stack or CSRs.
    la      sp, __stack_top
    csrw    mstatus, zero
    la      t0, trap_entry
    csrw    mtvec, t0
    la      t0, __bss_start
    la      t1, __bss_end
1:  bgeu    t0, t1, 2f
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       1b
2:  call    kernel_init
    # kernel_init has returned and released the shared dispatcher stack.
    j       restore_frame
    .size _start, .-_start

    .section .text.task_return, "ax"
    .globl task_return
    .type task_return, @function
task_return:
    # Preserve a0 for a compiled app's int main() return value.
    li      a7, 0                  # EXIT with the caller's return value
    ecall
    ebreak                         # only reached if the Shell returned
    .size task_return, .-task_return
