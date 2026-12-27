/* TinyOS calls main with an initialized task stack and return address. */
OUTPUT_ARCH(riscv)
ENTRY(main)

MEMORY
{
    IMEM (rx) : ORIGIN = app_pc,  LENGTH = app_code
    DMEM (rw) : ORIGIN = app_ram, LENGTH = app_data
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

    ASSERT(main == ORIGIN(IMEM), "app must start at main")
    ASSERT(!DEFINED(__global_pointer$), "app requires gp-independent addressing")
    ASSERT(SIZEOF(.text) <= LENGTH(IMEM), "TinyOS code overflow (up to 4096 bytes, less in AP03)")
    ASSERT(__app_data_end <= ORIGIN(DMEM) + LENGTH(DMEM), "TinyOS data overflow (up to 2048 bytes, less in AP03)")
    .tinyos.resources 0 (INFO) : { KEEP(*(.tinyos.resources)) }
    /DISCARD/ : { *(.comment .note* .eh_frame* .riscv.attributes) }
}
