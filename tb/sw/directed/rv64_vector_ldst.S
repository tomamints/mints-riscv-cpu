/* Normal unit-stride RVV accesses plus precise Sv39 restart. */
.option norvc
.option norelax
.equ VBASE, 0x40000000
.equ PAGE_TWO, (VBASE + 4096)
.equ PTE_LEAF, 0xcf

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro integer_load reg, base, offset, expected
    ld \reg, \offset(\base)
    check \reg, \expected
.endm

.macro write_pte phys, flags, slot, table
    la t0, \phys
    srli t0, t0, 12
    slli t0, t0, 10
    li t1, \flags
    or t0, t0, t1
    sd t0, \slot(\table)
.endm

.macro fault pc, resume, cause, address, index
    la s0, \pc
    la s1, \resume
    li s2, \cause
    mv s3, \address
    li s4, \index
.endm

.macro reserved_vector encoding
    la t0, 991f
    lwu t0, 0(t0)
    fault 991f, 992f, 2, t0, 0
991:
    .word \encoding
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

#if defined(TEST_geometry)
    la a1, input
    la a2, output
    vsetivli zero, 16, e8, m1, tu, mu
    vle8.v v8, (a1)
    vse8.v v8, (a2)
    fence rw, rw
    integer_load t0, a2, 0, 0x0807060504030201
    integer_load t0, a2, 8, 0x100f0e0d0c0b0a09

    vsetivli zero, 8, e16, m1, tu, mu
    vle16.v v8, (a1)
    vse16.v v8, (a2)
    fence rw, rw
    integer_load t0, a2, 0, 0x0807060504030201
    integer_load t0, a2, 8, 0x100f0e0d0c0b0a09

    /* One vtype, two memory EEWs. EMUL=1 for EEW=16 and 2 for EEW=32. */
    vsetivli zero, 8, e16, m1, tu, mu
    vle32.v v8, (a1)
    vse32.v v8, (a2)
    fence rw, rw
    integer_load t0, a2, 0, 0x0807060504030201
    integer_load t0, a2, 16, 0x1817161514131211
    integer_load t0, a2, 24, 0x201f1e1d1c1b1a19

    /* Fractional memory group: EEW=8, SEW=64, LMUL=1, EMUL=1/8. */
    vsetivli zero, 2, e64, m1, tu, mu
    vle8.v v9, (a1)
    addi a3, a2, 32
    vse8.v v9, (a3)
    fence rw, rw
    integer_load t0, a3, 0, 0x0201

    /* EEW=64 and EMUL=2, with mask/tail/prestart stores undisturbed. */
    vsetivli zero, 4, e64, m2, tu, mu
    vle64.v v8, (a1)
    addi a3, a2, 40
    addi a4, a3, 32
    li t0, -1
    sd t0, 0(a3)
    sd t0, 8(a3)
    sd t0, 16(a3)
    sd t0, 24(a3)
    sd t0, 0(a4)
    li t0, 15
    vmv.s.x v0, t0
    vsetivli zero, 3, e64, m2, tu, mu
    li t0, 5                         /* Mask lanes 0 and 2. */
    vmv.s.x v0, t0
    csrwi vstart, 1                  /* Leave lane 0 despite its mask bit. */
    vse64.v v8, (a3), v0.t
    csrr t0, vstart
    check t0, 0
    fence rw, rw
    integer_load t0, a3, 0, -1
    integer_load t0, a3, 8, -1
    integer_load t0, a3, 16, 0x1817161514131211
    integer_load t0, a3, 24, -1
    integer_load t0, a4, 0, -1

    /* No access if there is no active body, even for an inaccessible base. */
    li a5, 0x50000000
    vsetivli zero, 0, e64, m2, tu, mu
    vle64.v v8, (a5)
    vse64.v v8, (a5)
    j pass

#elif defined(TEST_stride)
    la a1, input
    la a2, output
    la a3, stride_constant
    vsetivli zero, 4, e16, m1, tu, mu

    /* Exercise rs2 forwarding from a scalar load and from an ALU result. */
    ld a4, 0(a3)
    vlse16.v v8, (a1), a4
    vse16.v v8, (a2)
    fence rw, rw
    integer_load t0, a2, 0, 0x0e0d0a0906050201
    addi a1, a1, 12
    neg a4, a4
    vlse16.v v8, (a1), a4
    vse16.v v8, (a2)
    fence rw, rw
    integer_load t0, a2, 0, 0x020106050a090e0d

    li t0, -1
    sd t0, 0(a2)
    sd t0, 8(a2)
    li t0, 5
    vmv.s.x v0, t0
    addi a1, a2, 12
    csrwi vstart, 1
    vsse16.v v8, (a1), a4, v0.t
    csrr t0, vstart
    check t0, 0
    fence rw, rw
    integer_load t0, a2, 0, 0xffff0605ffffffff
    integer_load t0, a2, 8, -1

    la a1, input
    li a4, 0
    vlse16.v v8, (a1), a4
    vse16.v v8, (a2)
    fence rw, rw
    integer_load t0, a2, 0, 0x0201020102010201
    vsse16.v v8, (a2), zero
    fence rw, rw
    integer_load t0, a2, 0, 0x0201020102010201
    j pass

#elif defined(TEST_mask_source)
    la a2, output
    /* A masked store may read v0 as both data and predicate. */
    vsetivli zero, 3, e8, m1, tu, mu
    li t0, 3
    vmv.s.x v0, t0
    li t0, -1
    sd t0, 0(a2)
    vse8.v v0, (a2), v0.t
    fence rw, rw
    integer_load t0, a2, 0, 0xffffffffffff0003
    j pass

#elif defined(TEST_fault_load) || defined(TEST_fault_store)
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    la t0, supervisor_trap
    csrw stvec, t0
    li t0, ((1 << 13) | (1 << 15) | (1 << 5) | (1 << 7))
    csrw medeleg, t0
#if EXPECT_SVPBMT && !WHOLE_REGISTER && !STRIDED_ACCESS && !INDEXED_ACCESS
    li t0, (1 << 62)
    csrs menvcfg, t0                 /* PBMTE. */
#endif

    la s5, root
    li t0, 0x200000cf
    sd t0, 16(s5)                    /* Identity map code, tables, and RAM. */
    write_pte middle, 1, 8, s5
    la s6, middle
    write_pte leaf, 1, 0, s6
    la s7, leaf
    write_pte first_page, PTE_LEAF, 0, s7
#if defined(TEST_fault_store)
    write_pte second_page, 0xc3, 8, s7 /* Valid/readable, but not writable. */
#else
    sd zero, 8(s7)
#endif
    fence rw, rw
    srli t0, s5, 12
    li t1, (8 << 60)
    or t0, t0, t1
    csrw satp, t0
    sfence.vma
    la t0, supervisor
    csrw mepc, t0
    li t0, 0x800
    csrs mstatus, t0
    mret

supervisor:
    li a1, (PAGE_TWO - 16)
    la a2, prefix
    la a3, second_page
    vsetivli zero, 4, e64, m2, tu, mu
#if STRIDED_ACCESS
    li t3, 8
#elif INDEXED_ACCESS == 1
    la t3, index_offsets
    vle64.v v16, (t3)
#endif
#if WHOLE_REGISTER
#if defined(TEST_fault_store)
    vid.v v8
    vadd.vi v8, v8, 9
#endif
    vsetivli zero, 0, e8, m8, tu, mu   /* Whole transfers ignore vl and LMUL. */
fault_vector:
#if defined(TEST_fault_load)
    vl2re64.v v8, (a1)
#else
    vs2r.v v8, (a1)
#endif
#elif defined(TEST_fault_load)
    vmv.v.i v10, -1
    li t0, 3
    vmv.s.x v0, t0
    vle64.v v10, (a1), v0.t           /* Masked-off elements must not access the second page. */
    check s8, 0
    vslidedown.vi v12, v10, 2
    vmv.x.s t0, v12
    check t0, -1
    vmv.v.i v8, -1
#if INDEXED_ACCESS == 2
    /* e64,m2 places data in v8-v9. e32,m1 indices may occupy the high
       part of that destination group. The first two result elements
       change v8 only, leaving the offsets used after the fault intact. */
    la t3, index_offsets32
    vle32.v v9, (t3)
#endif
fault_vector:
#if STRIDED_ACCESS
    vlse64.v v8, (a1), t3
#elif INDEXED_ACCESS == 2
    vloxei32.v v8, (a1), v9
#elif INDEXED_ACCESS
    vloxei64.v v8, (a1), v16
#else
    vle64.v v8, (a1)
#endif
#else
    vid.v v8
    vadd.vi v8, v8, 9
fault_vector:
#if STRIDED_ACCESS
    vsse64.v v8, (a1), t3
#elif INDEXED_ACCESS
    vsuxei64.v v8, (a1), v16
#else
    vse64.v v8, (a1)
#endif
#endif
    check s8, 1
    csrr t0, vstart
    check t0, 0
    fence rw, rw
    integer_load t0, a2, 0, 91
    integer_load t0, a2, 8, 92
#if defined(TEST_fault_load)
    /* Prefix was loaded before the handler changed it and must survive replay. */
    la a4, output
#if WHOLE_REGISTER
    vs2r.v v8, (a4)
#else
    vse64.v v8, (a4)
#endif
    fence rw, rw
#if INDEXED_ACCESS
    integer_load t0, a4, 0, 22
    integer_load t0, a4, 8, 11
#else
    integer_load t0, a4, 0, 11
    integer_load t0, a4, 8, 22
#endif
    integer_load t0, a4, 16, 33
    integer_load t0, a4, 24, 44
#else
    integer_load t0, a3, 0, 11
    integer_load t0, a3, 8, 12
#endif
#if EXPECT_SVPBMT && !WHOLE_REGISTER && !STRIDED_ACCESS && !INDEXED_ACCESS
    /* NC RAM remains legal; IO-typed RAM must not receive a vector access. */
    write_pte first_page, (PTE_LEAF | (1 << 61)), 0, s7
    write_pte second_page, (PTE_LEAF | (2 << 61)), 8, s7
    fence rw, rw
    sfence.vma
#if defined(TEST_fault_load)
    vmv.v.i v8, -1
pbmt_vector:
    vle64.v v8, (a1)
#else
    vid.v v8
    li t0, 41
    vadd.vx v8, v8, t0
pbmt_vector:
    vse64.v v8, (a1)
#endif
    j fail
after_pbmt:
    check s8, 2
#if defined(TEST_fault_load)
    la a4, output
    vse64.v v8, (a4)
    fence rw, rw
    integer_load t0, a4, 0, 91
    integer_load t0, a4, 8, 92
    integer_load t0, a4, 16, -1
    integer_load t0, a4, 24, -1
#else
    fence rw, rw
    integer_load t0, a1, 0, 41
    integer_load t0, a1, 8, 42
    integer_load t0, a3, 0, 11
    integer_load t0, a3, 8, 12
#endif
#endif
    j pass

.balign 4
supervisor_trap:
#if EXPECT_SVPBMT && !WHOLE_REGISTER && !STRIDED_ACCESS && !INDEXED_ACCESS
    bnez s8, pbmt_trap
#endif
    check s8, 0
    csrr t0, sepc
    la t1, fault_vector
    bne t0, t1, fail
    csrr t0, scause
#if defined(TEST_fault_load)
    check t0, 13
#else
    check t0, 15
#endif
    csrr t0, stval
    check t0, PAGE_TWO
    csrr t0, vstart
#if WHOLE_REGISTER && defined(TEST_fault_store)
    check t0, 16
#else
    check t0, 2
#endif
    fence rw, rw
#if defined(TEST_fault_load)
    integer_load t0, a2, 0, 11
    integer_load t0, a2, 8, 22
#elif INDEXED_ACCESS
    integer_load t0, a2, 0, 10
    integer_load t0, a2, 8, 9
#else
    integer_load t0, a2, 0, 9
    integer_load t0, a2, 8, 10
#endif
    integer_load t0, a3, 0, 33
    integer_load t0, a3, 8, 44
    li t0, 91
    sd t0, 0(a2)
    li t0, 92
    sd t0, 8(a2)
    write_pte second_page, PTE_LEAF, 8, s7
    fence rw, rw
    sfence.vma
    li s8, 1
    sret                              /* Same sepc, no write to vstart. */

#if EXPECT_SVPBMT && !WHOLE_REGISTER && !STRIDED_ACCESS && !INDEXED_ACCESS
pbmt_trap:
    check s8, 1
    csrr t0, sepc
    la t1, pbmt_vector
    bne t0, t1, fail
    csrr t0, scause
#if defined(TEST_fault_load)
    check t0, 5
#else
    check t0, 7
#endif
    csrr t0, stval
    check t0, PAGE_TWO
    csrr t0, vstart
    check t0, 2
    li s8, 2
    csrwi vstart, 0                  /* Skip this vector instruction. */
    la t0, after_pbmt
    csrw sepc, t0
    sret
#endif

#elif defined(TEST_policy)
    vsetivli zero, 2, e8, m1, tu, mu
    li a1, 0x10000000                  /* UART MMIO. */
    addi a2, a1, 1
    csrwi vstart, 1
    fault device_store, after_device, 7, a2, 1
device_store:
    vse8.v v8, (a1)
    j fail
after_device:
    li a1, 0x50000000                  /* Unmapped. */
    csrwi vstart, 0
    fault vacant_load, after_vacant, 5, a1, 0
vacant_load:
    vle8.v v8, (a1)
    j fail
after_vacant:
    la a1, input
    addi a1, a1, 1
    vsetivli zero, 2, e16, m1, tu, mu
#if !EXPECT_VECTOR_MISALIGNED
    fault misaligned_load, after_misaligned, 4, a1, 0
misaligned_load:
    vle16.v v8, (a1)
    j fail
after_misaligned:
    fault misaligned_store, after_mis_store, 6, a1, 0
misaligned_store:
    vse16.v v8, (a1)
    j fail
after_mis_store:
#endif
    la a1, input
    vsetivli zero, 2, e16, m1, tu, mu
    csrwi vstart, 1
    la t0, bad_group
    lwu t0, 0(t0)
    fault bad_group, after_bad_group, 2, t0, 1
bad_group:
    vle32.v v9, (a1)                   /* EMUL=2 requires an even register. */
    j fail
after_bad_group:
    vsetivli zero, 2, e8, m8, tu, mu
    la t0, oversized_group
    lwu t0, 0(t0)
    fault oversized_group, after_oversized, 2, t0, 0
oversized_group:
    vse16.v v8, (a1)                   /* EMUL=16 is reserved. */
    j fail
after_oversized:
    vsetivli zero, 4, e8, m1, tu, mu
    la t0, mask_overlap
    lwu t0, 0(t0)
    fault mask_overlap, after_overlap, 2, t0, 0
mask_overlap:
    vle8.v v0, (a1), v0.t            /* A masked load cannot overwrite v0. */
    j fail
after_overlap:
    la a1, pmp_prefix
    la a2, pmp_denied
    srli t0, a2, 2
    ori t0, t0, 511
    csrw pmpaddr0, t0
    li t0, 0x98                      /* Locked 4 KiB NAPOT with no R/W/X. */
    csrw pmpcfg0, t0
    vid.v v8
    vadd.vi v8, v8, 9
    fault pmp_store, after_pmp, 7, a2, 2
pmp_store:
    vse8.v v8, (a1)
    j fail
after_pmp:
    fence rw, rw
    lhu t0, 0(a1)
    check t0, 0x0a09
    csrwi vstart, 0                 /* Abandon the deliberately faulting store. */
    la a1, input
    reserved_vector 0x42858407      /* Reserved whole-register count of three. */
    reserved_vector 0x22858487      /* Whole-register pair must start at even v. */
    reserved_vector 0x00b58407      /* Packed mask load may not be masked. */
    reserved_vector 0x0285d427      /* Whole-register store encodes EEW=8. */
    addi a1, a1, 1
#if !EXPECT_VECTOR_MISALIGNED
    fault whole_misaligned, after_whole_misaligned, 4, a1, 0
whole_misaligned:
    vl1re16.v v8, (a1)
    j fail
after_whole_misaligned:
    check s8, 13
#else
    check s8, 10
#endif
    j pass
#else
#error Select a test
#endif

.balign 4
machine_trap:
#if defined(TEST_policy)
    csrr t0, mepc
    bne t0, s0, fail
    csrr t0, mcause
    bne t0, s2, fail
    csrr t0, mtval
    bne t0, s3, fail
    csrr t0, vstart
    bne t0, s4, fail
    addi s8, s8, 1
    csrw mepc, s1
    mret
#else
    j fail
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
input:
.dword 0x0807060504030201, 0x100f0e0d0c0b0a09
.dword 0x1817161514131211, 0x201f1e1d1c1b1a19
output: .space 80
stride_constant: .dword 4
index_offsets: .dword 8, 0, 16, 24
index_offsets32: .word 8, 0, 16, 24

#if defined(TEST_policy)
.balign 4096
.space 4094
pmp_prefix: .byte 0, 0
pmp_denied: .space 4096
#endif

#if defined(TEST_fault_load) || defined(TEST_fault_store)
.balign 4096
first_page: .space 4080
prefix: .dword 11, 22
.space 4096
second_page: .dword 33, 44

.section .bss,"aw",@nobits
.balign 4096
root:   .space 4096
middle: .space 4096
leaf:   .space 4096
#endif

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
.globl fromhost
fromhost: .dword 0
