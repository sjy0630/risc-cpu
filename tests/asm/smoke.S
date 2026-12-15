# smoke.S - 第一条冒烟程序：ALU + 存/取 + 签名
    .section .text, "ax"
    .globl main
    .type  main, @function
main:
    li     t0, 5
    addi   t1, t0, 7                    # t1 = 12

    li     t2, 0x12345678
    li     t3, 0x00003000               # DMEM 空闲区（.bss 之上、栈之下）
    sw     t2, 0(t3)
    lw     t4, 0(t3)                    # 读回，验证 load/store
    add    t5, t1, t4                   # t5 = 0x12345684

    li     t6, 0x00003004
    sw     t5, 0(t6)                    # 签名写入 0x3004
    ret
    .size  main, .-main