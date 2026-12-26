/* Kernel and all tasks share this image. Boot ROM uses a separate linker map. */
OUTPUT_ARCH(riscv)
ENTRY(_start)

MEMORY
{
    IMEM (rx) : ORIGIN = 0x0000, LENGTH = 16K
    DMEM (rw) : ORIGIN = 0x2000, LENGTH = 8K
    /* Instruction and data VMAs overlap on this Harvard machine. The
     * packer reads section VMAs. Give data a distinct ELF load address
     * so GNU ld never tries to combine the two physical memories. */
    DATA_LMA (r) : ORIGIN = 0x20000, LENGTH = 8K
}

SECTIONS
{
    .text : {
        KEEP(*(.text.start))
        *(.text .text.*)
        . = ALIGN(4);
        __text_end = .;
    } > IMEM

    /* Loads (including accesses to jump tables) go through the data port. */
    .rodata : ALIGN(4) {
        *(.rodata .rodata.* .srodata .srodata.*)
    } > DMEM AT > DATA_LMA
    .data : ALIGN(4) {
        *(.data .data.* .sdata .sdata.*)
    } > DMEM AT > DATA_LMA
    .bss (NOLOAD) : ALIGN(8) {
        __bss_start = .;
        *(.bss .bss.* .sbss .sbss.*)
        *(COMMON)
        . = ALIGN(8);
        __bss_end = .;
    } > DMEM

    /* Four 1 KiB task stacks, then the 1 KiB startup/dispatcher stack. */
    __stack_top = ORIGIN(DMEM) + LENGTH(DMEM);
    __stack_base = __stack_top - 5 * 1024;
    ASSERT(_start == 0, "kernel must start at PC zero")
    /* Tasks do not initialize gp. Never relax data loads relative to gp. */
    ASSERT(!DEFINED(__global_pointer$), "TinyOS requires gp-independent addressing")
    ASSERT(SIZEOF(.text) <= LENGTH(IMEM), "kernel exceeds 16 KiB IMEM")
    ASSERT(__bss_end <= __stack_base, "kernel static data overlaps task stacks")
    /DISCARD/ : { *(.comment .note* .eh_frame* .riscv.attributes) }
}
