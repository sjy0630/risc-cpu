# demo.S - 板级演示：SWITCH -> LED & SEG，并把 SWITCH+1 写进签名
    .section .text, "ax"
    .globl main
    .type  main, @function
main:
    li     t0, 0x40000000               # MMIO base
    lw     t1, 0(t0)                    # SWITCH
    sw     t1, 8(t0)                    # LED  = SWITCH
    sw     t1, 12(t0)                   # SEG  = SWITCH（四位十六进制）
    addi   t2, t1, 1
    li     t3, 0x00003000
    sw     t2, 0(t3)                    # 签名：SWITCH+1
    ret
    .size  main, .-main