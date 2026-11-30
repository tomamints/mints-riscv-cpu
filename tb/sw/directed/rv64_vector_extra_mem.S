/* Single-field indexed memory and unit-stride fault-only-first loads. */
.option norvc
.option norelax
.equ VBASE, 0x40000000
.equ PAGE_TWO, (VBASE + 4096)

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro expect_word base, off, value
    ld t1, \off(\base)
    check t1, \value
.endm

.macro gather opcode, idx_base, idx_width
    la a3, \idx_base
    vle\idx_width\().v v4, (a3)
    \opcode v8, (a1), v4
    vse64.v v8, (a2)
    fence rw, rw
    expect_word a2, 0, 303
    expect_word a2, 8, 101
    expect_word a2, 16, 505
    expect_word a2, 24, 202
.endm

.macro put_pte phys, flags, slot, table
    la t0, \phys
    srli t0, t0, 12
    slli t0, t0, 10
    ori t0, t0, \flags
    sd t0, \slot(\table)
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
    li t0, 0x200
    csrs mstatus, t0

#if defined(TEST_indexed)
    la a1, values
    la a2, result
    vsetivli zero, 4, e64, m2, tu, mu
    gather vluxei8.v, offsets8, 8
    gather vloxei16.v, offsets16, 16
    gather vluxei32.v, offsets32, 32
    gather vloxei64.v, offsets64, 64

    /* Ordered scatter to one address is observable in the final value. */
    la a3, duplicate
    vle16.v v4, (a3)
    la a4, scatter
    vsoxei16.v v8, (a4), v4
    fence rw, rw
    expect_word a4, 0, 0
    expect_word a4, 8, 202
    expect_word a4, 16, 505

    /* Mask lane 1 and prestart lane 0, even with inaccessible offsets. */
    la a3, saved_offsets
    vle64.v v4, (a3)
    li t0, 12
    vmv.s.x v0, t0
    csrwi vstart, 1
    vsuxei64.v v8, (a4), v4, v0.t
    csrr t0, vstart
    check t0, 0
    fence rw, rw
    expect_word a4, 8, 202
    expect_word a4, 16, 505
    expect_word a4, 24, 505
    expect_word a4, 32, 202

    /* Overlap in the high register for a wider data destination. */
    la a3, offsets32
    vle32.v v9, (a3)
    vloxei32.v v8, (a1), v9
    vse64.v v8, (a2)
    fence rw, rw
    expect_word a2, 0, 303
    expect_word a2, 8, 101
    expect_word a2, 16, 505
    expect_word a2, 24, 202

    /* Overlap at the low register for a narrower data destination. */
    vsetivli zero, 4, e16, m1, tu, mu
    vle32.v v8, (a3)
    vluxei32.v v8, (a1), v8
    vse16.v v8, (a2)
    fence rw, rw
    expect_word a2, 0, 0x00ca01f90065012f
    j pass

#elif defined(TEST_first_fault)
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    la t0, supervisor_trap
    csrw stvec, t0
    li t0, (1 << 13)
    csrw medeleg, t0

    la s0, root
    li t0, 0x200000cf
    sd t0, 16(s0)                     /* Identity map the test itself. */
    put_pte middle, 1, 8, s0
    la s1, middle
    put_pte leaf, 1, 0, s1
    la s2, leaf
    put_pte data_page, 0xcf, 0, s2
    sd zero, 8(s2)
    fence rw, rw
    srli t0, s0, 12
    li t1, (8 << 60)
    or t0, t0, t1
    csrw satp, t0
    sfence.vma
    la t0, supervisor
    csrw mepc, t0
    li t0, 0x800
    csrs mstatus, t0
    li s8, 0
    mret

supervisor:
    li a1, (PAGE_TWO - 3)
    la a2, result
    vsetivli zero, 8, e8, m1, tu, mu
    csrr s3, vtype
    vle8ff.v v8, (a1)
    csrr t0, vl
    check t0, 3
    csrr t0, vtype
    bne t0, s3, fail
    csrr t0, vstart
    check t0, 0
    vmseq.vi v0, v8, 0
    vfirst.m t0, v0
    check t0, 2
    vse8.v v8, (a2)
    fence rw, rw
    lhu t0, 0(a2)
    check t0, 0x696d
    check s8, 0

    /* A failure at index zero is a normal trap without a vl change. */
    li a1, PAGE_TWO
    vsetivli zero, 4, e8, m1, tu, mu
first_element:
    vle8ff.v v8, (a1)
    j fail
after_first:
    check s8, 1

    /* Masked index zero is not accessed. A fault at index one trims vl. */
    li t0, 2
    vmv.s.x v0, t0
    vle8ff.v v8, (a1), v0.t
    csrr t0, vl
    check t0, 1
    check s8, 1

    vsetivli zero, 4, e8, m1, tu, mu
    csrwi vstart, 2
    vle8ff.v v8, (a1)
    csrr t0, vl
    check t0, 2
    csrr t0, vstart
    check t0, 0

    /* Encoded EEW determines the index of the second-page fault. */
    li a1, (PAGE_TWO - 4)
    vsetivli zero, 4, e16, m1, tu, mu
    vle16ff.v v8, (a1)
    csrr t0, vl
    check t0, 2
    li a1, (PAGE_TWO - 8)
    vsetivli zero, 4, e32, m1, tu, mu
    vle32ff.v v8, (a1)
    csrr t0, vl
    check t0, 2
    li a1, (PAGE_TWO - 16)
    vsetivli zero, 4, e64, m2, tu, mu
    vle64ff.v v8, (a1)
    csrr t0, vl
    check t0, 2

    /* A succeeding FOF leaves vl alone. Zero length accesses nothing. */
    vsetivli zero, 1, e64, m1, tu, mu
    vle64ff.v v8, (a1)
    csrr t0, vl
    check t0, 1
    li a1, PAGE_TWO
    vsetivli zero, 0, e8, m1, tu, mu
    vle8ff.v v8, (a1)
    csrr t0, vl
    check t0, 0
    check s8, 1
    j pass

.balign 4
supervisor_trap:
    check s8, 0
    csrr t0, sepc
    la t1, first_element
    bne t0, t1, fail
    csrr t0, scause
    check t0, 13
    csrr t0, stval
    check t0, PAGE_TWO
    csrr t0, vl
    check t0, 4
    csrr t0, vstart
    check t0, 0
    li s8, 1
    la t0, after_first
    csrw sepc, t0
    sret
#else
#error select an extra memory test
#endif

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

.section .data,"aw"
.balign 16
values: .dword 101, 202, 303, 404
.space 96
.dword 505
offsets8: .byte 16, 0, 128, 8
offsets16: .half 16, 0, 128, 8
.balign 4
offsets32: .word 16, 0, 128, 8
.balign 8
offsets64: .dword 16, 0, 128, 8
duplicate: .half 8, 8, 16, 8
saved_offsets: .dword 0x50000000, 0x50000000, 24, 32
result: .space 32
scatter: .space 64

#if defined(TEST_first_fault)
.balign 4096
data_page: .space 4093
.byte 'm', 'i', 0

.section .bss,"aw",@nobits
.balign 4096
root: .space 4096
middle: .space 4096
leaf: .space 4096
#endif

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
.globl fromhost
fromhost: .dword 0
