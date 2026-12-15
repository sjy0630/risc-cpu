# start.S - 复位入口：设栈、清 .bss、调 main、EBREAK 停机
# 依赖 link.ld 提供的符号：__stack_top / __bss_start / __bss_end
    .section .text.start, "ax"      # 必须叫 .text.start，link.ld 把它排在最前
    .globl _start
    .type  _start, @function
_start:
    la     sp, __stack_top          # sp = 0x4000，16 字节对齐（满递减栈）

    # 清 .bss（NOLOAD，不在镜像里；即使 RTL 初值不保证为 0 也安全）
    la     t0, __bss_start
    la     t1, __bss_end
1:  bgeu   t0, t1, 2f
    sw     zero, 0(t0)
    addi   t0, t0, 4
    j      1b
2:
    call   main
3:  ebreak                          # 约定：EBREAK = 测试/程序结束
    j      3b
    .size  _start, .-_start