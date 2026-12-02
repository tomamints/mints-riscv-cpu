OUTPUT_ARCH(riscv)
ENTRY(_start)
SECTIONS {
    . = 0x80000000;
    .text : { *(.text.init) *(.text*) }
    .rodata : { *(.rodata*) }
    .bss (NOLOAD) : { *(.bss*) }
    ASSERT(. <= 0x80200000, "Guest Linux monitor overlaps the guest RAM")
}
