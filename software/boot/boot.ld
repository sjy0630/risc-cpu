OUTPUT_ARCH(riscv)
ENTRY(_start)

MEMORY
{
    ROM   (rx) : ORIGIN = 0x10000, LENGTH = 4K
    CONST (r)  : ORIGIN = 0x00000, LENGTH = 4K
    RAM   (rw) : ORIGIN = 0x01000, LENGTH = 4K
}

SECTIONS
{
    .text : {
        KEEP(*(.text.start))
        *(.text .text.*)
    } > ROM

    /* Load 走数据口。常量由位流预置在低 DMEM 的写保护区。 */
    .rodata : {
        *(.rodata .rodata.* .srodata .srodata.*)
    } > CONST

    .data : {
        *(.data .data.* .sdata .sdata.*)
    } > RAM
    .bss (NOLOAD) : ALIGN(4) {
        __bss_start = .;
        *(.bss .bss.* .sbss .sbss.*)
        *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > RAM

    __stack_top = ORIGIN(RAM) + LENGTH(RAM);
    ASSERT(_start == ORIGIN(ROM), "Boot entry must be at RESET_PC")
    ASSERT(SIZEOF(.data) == 0, "Boot writable static data must start at zero")
    ASSERT(__bss_end + 512 <= __stack_top, "Boot stack needs at least 512 bytes")

    /DISCARD/ : { *(.comment .note* .eh_frame* .riscv.attributes) }
}
