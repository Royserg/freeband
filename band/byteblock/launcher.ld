ENTRY(module_initialize)
SECTIONS
{
    .text : { *(.text .text.*) }
    .rodata : { *(.rodata .rodata.*) }
    .data : { *(.data .data.*) }
    .bss : { *(.bss .bss.* COMMON) }
    .init_array : { KEEP(*(.init_array .init_array.*)) }
}
