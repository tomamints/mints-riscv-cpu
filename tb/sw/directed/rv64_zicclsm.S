/* Exercise two translations, noncontiguous physical pages, and precise faults. */
.option norvc
.option norelax
.equ VBASE, 0x40000000
.equ PTE_LEAF, 0xcf

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro write_pte phys, flags, slot, table
    la t0, \phys
    srli t0, t0, 12
    slli t0, t0, 10
    li t1, \flags
    or t0, t0, t1
    sd t0, \slot(\table)
.endm

.macro expect_trap here, resume, cause
    la s0, \here
    la s1, \resume
    li s2, \cause
    li s3, (VBASE + 4096)
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
    la t0, supervisor_trap
    csrw stvec, t0

    /* Deny this one physical page on both S load and S store. */
    la t0, denied
    srli t0, t0, 2
    ori t0, t0, 511
    csrw pmpaddr0, t0
    li t0, -1
    csrw pmpaddr1, t0
    li t0, 0x1f18
    csrw pmpcfg0, t0
    li t0, ((1 << 5) | (1 << 7) | (1 << 13) | (1 << 15))
    csrw medeleg, t0
#if EXPECT_SVPBMT
    li t0, (1 << 62)
    csrs 0x30a, t0
#endif

    /* Identity-map code and tables and alias two 4 KiB data pages elsewhere. */
    la s5, root
    li t0, 0x200000cf
    sd t0, 16(s5)
    write_pte middle, 1, 8, s5
    la s6, middle
    write_pte leaf, 1, 0, s6
    la s7, leaf
    write_pte first, PTE_LEAF, 0, s7
    write_pte second, PTE_LEAF, 8, s7
    fence rw, rw
    srli t0, s5, 12
    li t1, (8 << 60)
    or t0, t0, t1
    csrw satp, t0
    sfence.vma

    la t0, supervisor
    csrw mepc, t0
#if EXPECT_RV64GC
    li t0, 0x6800                    /* Enable FP state and set MPP=S. */
#else
    li t0, 0x800
#endif
    csrs mstatus, t0
    mret

supervisor:
    li a1, (VBASE + 4096)
    addi a2, a1, -3
    la a3, boundary
    la a4, second
    la a5, first + 4096
    ld t0, 0(a2)                    /* Cold translations must be independent. */
    check t0, 0xddccbbaa99887766
    li t0, 0x0123456789abcdef
    sd t0, 0(a2)
    ld t1, 0(a2)                    /* Both translations now hit. */
    bne t0, t1, fail
    ld t1, 0(a3)
    check t1, 0xabcdef5544332211
    ld t1, 0(a4)
    check t1, 0x00ffee0123456789
    ld t1, 0(a5)                    /* Physical neighbor was untouched. */
    check t1, 0x123
    lh t1, -1(a1)
    check t1, -30293                 /* Sign extension of 0x89ab. */
    lhu t1, -1(a1)
    check t1, 0x89ab

#if EXPECT_RV64GC
    fld ft0, 0(a2)
    fmv.x.d t1, ft0
    check t1, 0x0123456789abcdef
    fsd ft0, -5(a1)
    ld t1, -5(a1)
    check t1, 0x0123456789abcdef
    flw ft0, -2(a1)
    fmv.x.w t1, ft0
    lwu t0, -2(a1)
    slli t0, t0, 32
    srai t0, t0, 32
    bne t0, t1, fail
    fsw ft0, -1(a1)
    lw t1, -1(a1)
    bne t0, t1, fail
    /* Restore the initial post-store bytes for the fault tests that follow. */
    li t0, 0xabcdef5544332211
    sd t0, 0(a3)
    li t0, 0x00ffee0123456789
    sd t0, 0(a4)
#endif

    sd zero, 8(s7)
    sfence.vma
    expect_trap absent_load, absent_store_setup, 13
absent_load:
    ld t0, 0(a2)
    j fail
absent_store_setup:
    expect_trap absent_store, after_absent, 15
absent_store:
    sd zero, 0(a2)
    j fail
after_absent:
    ld t1, 0(a3)
    check t1, 0xabcdef5544332211

    write_pte second, 0xc3, 8, s7    /* V/R/A/D, no W. */
    sfence.vma
    expect_trap readonly_store, after_readonly, 15
readonly_store:
    sd zero, 0(a2)
    j fail
after_readonly:
    ld t1, 0(a3)
    check t1, 0xabcdef5544332211
    ld t1, 0(a4)
    check t1, 0x00ffee0123456789

    write_pte denied, PTE_LEAF, 8, s7
    sfence.vma
    expect_trap pmp_store, after_pmp, 7
pmp_store:
    sd zero, 0(a2)
    j fail
after_pmp:
    ld t1, 0(a3)
    check t1, 0xabcdef5544332211

    li t0, (0x04000000 | PTE_LEAF)    /* Physical UART MMIO, never split. */
    sd t0, 8(s7)
    sfence.vma
    expect_trap mmio_store, after_mmio, 7
mmio_store:
    sd zero, 0(a2)
    j fail
after_mmio:
    ld t1, 0(a3)
    check t1, 0xabcdef5544332211

#if EXPECT_SVPBMT
    write_pte second, ((1 << 61) | PTE_LEAF), 8, s7
    sfence.vma
    ld t1, 0(a2)                    /* PMA -> NC, per-parcel attributes. */
    check t1, 0x0123456789abcdef
    write_pte second, ((2 << 61) | PTE_LEAF), 8, s7
    sfence.vma
    expect_trap io_store, after_io, 7
io_store:
    sd zero, 0(a2)
    j fail
after_io:
    ld t1, 0(a3)
    check t1, 0xabcdef5544332211
#endif
    j pass

.balign 4
supervisor_trap:
    csrr t0, sepc
    bne t0, s0, fail
    csrr t0, scause
    bne t0, s2, fail
    csrr t0, stval
    bne t0, s3, fail
    csrw sepc, s1
    sret

.balign 4
fail:
    li a0, 3
    j report
pass:
    li a0, 1
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.section .bss,"aw",@nobits
.balign 4096
root:   .space 4096
middle: .space 4096
leaf:   .space 4096

.section .data,"aw"
.balign 4096
first: .space 4088
boundary: .dword 0x8877665544332211
.dword 0x123
.balign 4096
second: .dword 0x00ffeeddccbbaa99
.balign 4096
denied: .space 4096

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
