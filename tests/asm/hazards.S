# A new Load must hide an older writer to the same register.
    .text
    .globl main
main:
    li t0, 16
    sw t0, 0(zero)
    li t1, 99
    lw t1, 0(zero)
    sw t1, 4(zero)
    lw t2, 4(zero)
    sw t1, 0(t2)
    lw t3, 16(zero)
    add t4, t3, t1
    li a0, -1
    bne t4, t4, done
    beq t4, zero, done
    beq t1, t3, correct
    sw zero, 16(zero)
    j done
correct:
    lw t5, 16(zero)
    add a0, t4, t5
done:
    ret
