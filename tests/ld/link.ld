OUTPUT_ARCH(riscv)
ENTRY(_start)

MEMORY
{
    IMEM (rx) : ORIGIN = 0x00000000, LENGTH = 8K
    DMEM (rw) : ORIGIN = 0x00002000, LENGTH = 8K
}

SECTIONS
{
    /* 代码区：_start 强制在 0x0 */
    .text : {
        *(.text.start)
        *(.text .text.*)
    } > IMEM

    ASSERT(_start == 0, "reset PC must be zero")
    ASSERT(SIZEOF(.text) <= LENGTH(IMEM), "IMEM overflow")

    /* 只读数据：被 load 读取，必须进 DMEM */
    .rodata : ALIGN(4) {                /* [①] 段首 4 字节对齐 */
        *(.rodata .rodata.*)
        *(.srodata .srodata.*)
    } > DMEM

    /* 可写数据：有初值 */
    .data : ALIGN(4) {                  /* [①] 段首 4 字节对齐 */
        *(.data .data.*)
        *(.sdata .sdata.*)
    } > DMEM

    /* 零初始化数据：NOLOAD，不占镜像，启动时清零 */
    .bss (NOLOAD) : ALIGN(4) {          /* [①] 段首 4 字节对齐 */
        PROVIDE(__bss_start = .);       /* [④] 导出 BSS 起止符号 */
        *(.bss .bss.*)
        *(.sbss .sbss.*)
        *(COMMON)
        . = ALIGN(4);
        PROVIDE(__bss_end = .);         /* [④] */
    } > DMEM

    /* [③] 栈顶：DMEM 末尾，16 字节对齐（满递减栈，sp 初值 = 0x0000_4000）
     *     第一次 push 后 sp = 0x3FF0，访问 DMEM 末 16 字节，不越界 */
    __stack_top = ORIGIN(DMEM) + LENGTH(DMEM);          /* = 0x0000_4000 */

    /* [②] 栈水位检查：至少为栈预留 256 字节，链接期就暴露 .bss 撞栈风险 */
    __stack_min = 0x100;
    ASSERT(__bss_end + __stack_min <= __stack_top,
           "DMEM overflow: .bss + minimum stack exceeds 8K")

    /DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) *(.riscv.attributes) }
}
