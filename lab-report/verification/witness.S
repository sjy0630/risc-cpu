    .section .text
    .option norvc
    .option norelax
    .globl _start
_start:
    addi x1, x0, -7
    addi x2, x0, 3
    lui x3, 0xffff8
    addi x3, x3, 1
    auipc x4, 0x1
    addi x4, x1, 3
    slti x4, x1, 3
    sltiu x4, x1, 3
    xori x4, x1, 3
    ori x4, x1, 3
    andi x4, x1, 3
    slli x4, x1, 3
    srli x4, x1, 3
    srai x4, x1, 3
    add x4, x1, x2
    sub x4, x1, x2
    sll x4, x1, x2
    slt x4, x1, x2
    sltu x4, x1, x2
    xor x4, x1, x2
    srl x4, x1, x2
    sra x4, x1, x2
    or x4, x1, x2
    and x4, x1, x2
    sw x3, 0(x0)
    sb x1, 1(x0)
    sh x3, 2(x0)
    lb x4, 1(x0)
    lbu x4, 1(x0)
    lh x4, 2(x0)
    lhu x4, 2(x0)
    lw x4, 0(x0)
    fence iorw, iorw
    beq x1, x1, after_beq
    sw x0, 4(x0)
after_beq:
    bne x1, x2, after_bne
    sw x0, 4(x0)
after_bne:
    blt x1, x2, after_blt
    sw x0, 4(x0)
after_blt:
    bge x2, x1, after_bge
    sw x0, 4(x0)
after_bge:
    bltu x2, x1, after_bltu
    sw x0, 4(x0)
after_bltu:
    bgeu x1, x2, after_bgeu
    sw x0, 4(x0)
after_bgeu:
    jal x4, after_jal
    sw x0, 4(x0)
after_jal:
    addi x6, x0, 201
    jalr x4, 0(x6)
    sw x0, 4(x0)
    mul x4, x1, x2
    mulh x4, x1, x2
    mulhsu x4, x2, x1
    mulhu x4, x1, x2
    div x4, x1, x2
    divu x4, x1, x2
    rem x4, x1, x2
    remu x4, x1, x2
    csrrw x4, mcause, x2
    csrrs x4, mcause, x1
    csrrc x4, mcause, x2
    csrrwi x4, mcause, 12
    csrrsi x4, mcause, 3
    csrrci x4, mcause, 6
    csrrs x4, mcause, x0
    addi x5, x0, 384
    csrrw x0, mtvec, x5
    ecall
    csrrs x4, mcause, x0
    ebreak
    sw x0, 4(x0)
    .org 0x180
trap_handler:
    csrrs x7, mepc, x0
    addi x7, x7, 4
    csrrw x0, mepc, x7
    mret
