# demo.S - 板级演示：SWITCH -> LED；高字节+低字节 -> 经 DMEM 往返 -> SEG(常驻循环)
    .section .text, "ax"
    .globl _start, main
_start:
main:
    li   x1, 0x40000000
loop:
    lw   x2, 0(x1)            # SWITCH
    sw   x2, 8(x1)            # LED = SWITCH
    andi x3, x2, 0xff         # 低字节
    srli x4, x2, 8            # 高字节
    add  x5, x3, x4           # 高字节 + 低字节
    sw   x5, 0(x0)            # 写 DMEM[0]
    lw   x6, 0(x0)            # 读回（验证 DMEM 通路）
    sw   x6, 12(x1)           # SEG = 结果
    jal  x0, loop             # 常驻循环，保持 halt = 0

    # 补齐到 IMEM 的 2048 字（8 KB），空地址填 NOP（addi x0,x0,0）。
    .rept 2038
    nop
    .endr
