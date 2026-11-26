OUTPUT_ARCH(riscv)
ENTRY(_start)
SECTIONS {
    . = 0x80000000;
    .text : { KEEP(*(.text.init)) *(.text .text.*) }
    .rodata : { *(.rodata .rodata.*) }
    . = ALIGN(0x1000);
    .data : { *(.data .data.*) }
    .tohost : { *(.tohost) }
    .bss (NOLOAD) : { *(.bss .bss.* COMMON) }
    . = ALIGN(16) + 0x4000;
    __stack_top = .;
}
