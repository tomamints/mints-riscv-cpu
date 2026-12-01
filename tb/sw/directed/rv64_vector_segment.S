/* Segment fields, register groups and precise restart in units of segments. */
.option norvc
.option norelax
.equ PAGE_TWO, 0x40001000

#if INDEXED_SEGMENT
.equ ACTIVE_VL, 4
.equ FAULTING_SEGMENT, 2
#else
.equ ACTIVE_VL, 2
.equ FAULTING_SEGMENT, 1
#endif

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro word_at base, off, expected
    lw t0, \off(\base)
    check t0, \expected
.endm

.macro dword_at base, off, expected
    ld t0, \off(\base)
    check t0, \expected
.endm

.macro compare_fields left, right, bytes
    mv t0, \left
    mv t1, \right
    li t2, \bytes
1:
    lw t3, 0(t0)
    lw t4, 0(t1)
    bne t3, t4, fail
    addi t0, t0, 4
    addi t1, t1, 4
    addi t2, t2, -4
    bnez t2, 1b
.endm

.macro pte phys, flags, slot, tbl
    la t0, \phys
    srli t0, t0, 12
    slli t0, t0, 10
    ori t0, t0, \flags
    sd t0, \slot(\tbl)
.endm

.macro illegal code
    la s0, 991f
    la s1, 992f
    li s2, \code
991:
    .word \code
    j fail
992:
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_trap
    csrw mtvec, t0
    li t0, 0x200
    csrs mstatus, t0
    li s8, 0

#if defined(TEST_segment)
    la a1, rows
    la a2, output
    vsetivli zero, 4, e32, m1, tu, mu
    vlseg3e32.v v8, (a1)
    vse32.v v8, (a2)
    fence rw, rw
    dword_at a2, 0, 0x000000150000000b
    dword_at a2, 8, 0x000000290000001f
    vse32.v v9, (a2)
    fence rw, rw
    dword_at a2, 0, 0x000000160000000c
    dword_at a2, 8, 0x0000002a00000020
    vse32.v v10, (a2)
    fence rw, rw
    dword_at a2, 0, 0x000000170000000d
    dword_at a2, 8, 0x0000002b00000021
    vsseg3e32.v v8, (a2)
    fence rw, rw
    compare_fields a1, a2, 48

    /* Negative byte stride with two segments in descending order. */
    vsetivli zero, 2, e32, m1, tu, mu
    addi a3, a1, 36
    li a4, -12
    vlsseg3e32.v v8, (a3), a4
    vse32.v v8, (a2)
    fence rw, rw
    dword_at a2, 0, 0x0000001f00000029
    addi a5, a2, 36
    vssseg3e32.v v8, (a5), a4
    fence rw, rw
    addi a3, a1, 24
    addi a5, a2, 24
    compare_fields a3, a5, 24

    vsetivli zero, 4, e32, m1, tu, mu
    la a3, offsets
    vle16.v v4, (a3)
    vluxseg3ei16.v v8, (a1), v4
    vse32.v v8, (a2)
    fence rw, rw
    dword_at a2, 0, 0x0000000b00000029
    dword_at a2, 8, 0x000000150000001f
    vsoxseg3ei16.v v8, (a2), v4
    fence rw, rw
    compare_fields a1, a2, 48
    vloxseg3ei16.v v8, (a1), v4
    vsuxseg3ei16.v v8, (a2), v4
    fence rw, rw
    compare_fields a1, a2, 48

    /* Masking and prestart leave whole segments intact. */
    sd zero, 0(a2)
    sd zero, 8(a2)
    sd zero, 16(a2)
    sd zero, 24(a2)
    sd zero, 32(a2)
    sd zero, 40(a2)
    vlseg3e32.v v8, (a1)
    li t0, 5                      /* mask lanes 0 and 2. */
    vmv.s.x v0, t0
    csrwi vstart, 1
    vsseg3e32.v v8, (a2), v0.t
    fence rw, rw
    csrr t0, vstart
    check t0, 0
    dword_at a2, 0, 0
    dword_at a2, 8, 0
    dword_at a2, 16, 0
    word_at a2, 24, 31
    word_at a2, 28, 32
    word_at a2, 32, 33
    word_at a2, 36, 0
    dword_at a2, 40, 0

    /* Eight fractional groups each occupy one physical register. */
    la a3, packed_bytes
    vsetivli zero, 4, e8, mf2, tu, mu
    vlseg8e8.v v24, (a3)
    vse8.v v31, (a2)
    fence rw, rw
    lw t0, 0(a2)
    check t0, 0x1f170f07
    vsseg8e8.v v24, (a2)
    fence rw, rw
    compare_fields a3, a2, 32

    /* An integral group of two advances the field register by two. */
    la a3, packed_words
    vsetivli zero, 4, e64, m2, tu, mu
    vlseg2e64.v v24, (a3)
    vse64.v v26, (a2)
    fence rw, rw
    dword_at a2, 0, 2
    dword_at a2, 16, 6
    dword_at a2, 24, 8
    vsseg2e64.v v24, (a2)
    fence rw, rw
    compare_fields a3, a2, 64
    j pass

#elif defined(TEST_segment_policy)
    la a1, rows
    vsetivli zero, 2, e32, m2, tu, mu
    illegal 0x8205e407             /* NFIELDS=5 times EMUL=2 exceeds eight. */
    vsetivli zero, 2, e8, mf2, tu, mu
    illegal 0xe2058d07             /* NFIELDS=8 from v26 crosses v31. */
    vsetivli zero, 2, e32, m1, tu, mu
    illegal 0x2f95ec07             /* Indexed segment load v24 spans index v25. */
    check s8, 3
    j pass

#elif defined(TEST_segment_fault_load) || defined(TEST_segment_fault_store)
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    la t0, s_trap
    csrw stvec, t0
    li t0, ((1 << 13) | (1 << 15))
    csrw medeleg, t0
    la s4, root
    li t0, 0x200000cf
    sd t0, 16(s4)
    pte middle, 1, 8, s4
    la s5, middle
    pte leaf, 1, 0, s5
    la s6, leaf
    pte first_page, 0xcf, 0, s6
#if defined(TEST_segment_fault_store)
    pte second_page, 0xc3, 8, s6
#else
    sd zero, 8(s6)
#endif
    fence rw, rw
    srli t0, s4, 12
    li t1, (8 << 60)
    or t0, t0, t1
    csrw satp, t0
    sfence.vma
    la t0, s_test
    csrw mepc, t0
    li t0, 0x800
    csrs mstatus, t0
    mret

s_test:
    li a1, (PAGE_TWO - 12)
    la a2, prefix
    la a3, second_page
    la a4, output
    vsetivli zero, ACTIVE_VL, e32, m1, tu, mu
#if INDEXED_SEGMENT
    /* Segment 2 crosses the page boundary. Inactive offsets point to
       an unmapped page and must not be accessed before or after sret. */
    la a5, restart_offsets
    vle16.v v4, (a5)
    li t0, 5
    vmv.s.x v0, t0
#endif
#if defined(TEST_segment_fault_store)
    vid.v v8
    li t0, 50
    vadd.vx v8, v8, t0
    vid.v v9
    li t0, 60
    vadd.vx v9, v9, t0
fault_op:
#if INDEXED_SEGMENT
    vsoxseg2ei16.v v8, (a1), v4, v0.t
#else
    vsseg2e32.v v8, (a1)
#endif
#else
#if INDEXED_SEGMENT
    vmv.v.i v8, -9
    vmv.v.i v9, -9
#endif
fault_op:
#if INDEXED_SEGMENT
    vloxseg2ei16.v v8, (a1), v4, v0.t
#else
    vlseg2e32.v v8, (a1)
#endif
#endif
    check s8, 1
    csrr t0, vstart
    check t0, 0
    fence rw, rw
    word_at a2, 0, 71
    word_at a2, 4, 81
#if defined(TEST_segment_fault_store)
    word_at a2, 8, (50 + FAULTING_SEGMENT)
    word_at a3, 0, (60 + FAULTING_SEGMENT)
#else
    vsseg2e32.v v8, (a4)
    fence rw, rw
    word_at a4, 0, 7
    word_at a4, 4, 8
#if INDEXED_SEGMENT
    word_at a4, 8, -9
    word_at a4, 12, -9
    word_at a4, 16, 91
    word_at a4, 20, 10
    word_at a4, 24, -9
    word_at a4, 28, -9
#else
    word_at a4, 8, 91
    word_at a4, 12, 10

    /* A subsequent FOF stops at the second segment but retires. */
    sd zero, 8(s6)
    fence rw, rw
    sfence.vma
    vlseg2e32ff.v v8, (a1)
    csrr t0, vl
    check t0, 1
    check s8, 1
    vmv.x.s t0, v8
    check t0, 71
    vmv.x.s t0, v9
    check t0, 81

    /* A fault in the second field of segment zero still traps. */
    vsetivli zero, 2, e32, m1, tu, mu
    li a1, (PAGE_TWO - 4)
zero_segment:
    vlseg2e32ff.v v8, (a1)
    j fail
after_zero:
    check s8, 2
#endif
#endif
    j pass

.balign 4
s_trap:
    csrr t0, stval
    check t0, PAGE_TWO
    csrr t0, vl
    check t0, ACTIVE_VL
#if defined(TEST_segment_fault_load) && !INDEXED_SEGMENT
    bnez s8, zero_trap
#endif
    check s8, 0
    csrr t0, sepc
    la t1, fault_op
    bne t0, t1, fail
    csrr t0, scause
#if defined(TEST_segment_fault_store)
    check t0, 15
#else
    check t0, 13
#endif
    csrr t0, vstart
    check t0, FAULTING_SEGMENT
    fence rw, rw
#if defined(TEST_segment_fault_store)
    word_at a2, 0, 50
    word_at a2, 4, 60
#else
    word_at a2, 0, 7
    word_at a2, 4, 8
#endif
    li t0, 71
    sw t0, 0(a2)
    li t0, 81
    sw t0, 4(a2)
    li t0, 91
    sw t0, 8(a2)
    pte second_page, 0xcf, 8, s6
    fence rw, rw
    sfence.vma
    li s8, 1
    sret

#if defined(TEST_segment_fault_load) && !INDEXED_SEGMENT
zero_trap:
    check s8, 1
    csrr t0, sepc
    la t1, zero_segment
    bne t0, t1, fail
    csrr t0, scause
    check t0, 13
    csrr t0, vstart
    check t0, 0
    li s8, 2
    la t0, after_zero
    csrw sepc, t0
    sret
#endif
#else
#error select a segment test
#endif

.balign 4
machine_trap:
#if defined(TEST_segment_policy)
    csrr t0, mepc
    bne t0, s0, fail
    csrr t0, mcause
    check t0, 2
    csrr t0, mtval
    bne t0, s2, fail
    addi s8, s8, 1
    csrw mepc, s1
    mret
#endif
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
rows: .word 11,12,13,21,22,23,31,32,33,41,42,43
offsets: .half 36,0,24,12
#if INDEXED_SEGMENT
restart_offsets: .half 0, 0x1010, 8, 0x1014
#endif
.balign 16
packed_words: .dword 1,2,3,4,5,6,7,8
packed_bytes: .byte 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
              .byte 16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
output: .space 64

#if defined(TEST_segment_fault_load) || defined(TEST_segment_fault_store)
.balign 4096
first_page: .space 4084
prefix: .word 7, 8, 9
.space 4096
second_page: .word 10, 0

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
