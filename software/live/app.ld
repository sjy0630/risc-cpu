/* TinyOS calls main with an initialized task stack and return address. */
OUTPUT_ARCH(riscv)
ENTRY(main)

MEMORY
{
    IMEM (rx) : ORIGIN = 0x4000, LENGTH = 4K
    DMEM (rw) : ORIGIN = 0x1800, LENGTH = 2K
}

SECTIONS
{
    .text : {
        KEEP(*(.text.main .text.startup.main))
        *(.text .text.*)
        . = ALIGN(4);
    } > IMEM

    /* This CPU reads constants and jump tables through the data port. */
    .rodata : {
        *(.rodata .rodata.* .srodata .srodata.*)
    } > DMEM
    .data : {
        *(.data .data.* .sdata .sdata.*)
    } > DMEM
    .bss (NOLOAD) : {
        *(.bss .bss.* .sbss .sbss.*)
        *(COMMON)
        __app_data_end = .;
    } > DMEM

    ASSERT(main == ORIGIN(IMEM), "app must start at main (PC 0x4000)")
    ASSERT(!DEFINED(__global_pointer$), "app requires gp-independent addressing")
    ASSERT(SIZEOF(.text) <= LENGTH(IMEM), "app exceeds 4096 bytes of code")
    ASSERT(__app_data_end <= ORIGIN(DMEM) + LENGTH(DMEM), "app exceeds 2048 bytes of static data")
    /DISCARD/ : { *(.comment .note* .eh_frame* .riscv.attributes) }
}
