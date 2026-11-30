/* Mask-producing compares, mask logic and scans, and upward slides. */
.option norvc
.option norelax

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro mask_equals reg, expected
    vsm.v \reg, (a4)
    fence rw, rw
    lbu t0, 0(a4)
    check t0, \expected
.endm

.macro illegal raw
    la s0, 991f
    la s1, 992f
    li s2, \raw
991:
    .word \raw
    j fail
992:
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    li t0, 0x200
    csrs mstatus, t0
    la a1, left
    la a2, right
    la a4, output
    vsetivli zero, 8, e8, m1, tu, mu
    vle8.v v8, (a1)
    vle8.v v16, (a2)

#if defined(TEST_mask_alu)
    vmsne.vv v2, v8, v16
    mask_equals v2, 0x5a
    vmseq.vi v3, v8, -1
    mask_equals v3, 0xc1
    vmslt.vv v5, v8, v16
    mask_equals v5, 0x50
    vmsltu.vv v5, v8, v16
    mask_equals v5, 0x08
    li a3, 1
    vmsleu.vx v5, v8, a3
    mask_equals v5, 0x06
    vmsgtu.vi v5, v8, -2
    mask_equals v5, 0xc1
    vmsle.vi v5, v8, -1
    mask_equals v5, 0xd1
    li a3, -1
    vmsgt.vx v5, v8, a3
    mask_equals v5, 0x2e

    vmand.mm v5, v2, v3
    mask_equals v5, 0x40
    vmandn.mm v5, v2, v3
    mask_equals v5, 0x1a
    vmor.mm v5, v2, v3
    mask_equals v5, 0xdb
    vmxor.mm v5, v2, v3
    mask_equals v5, 0x9b
    vmorn.mm v5, v2, v3
    mask_equals v5, 0x7e
    vmnand.mm v5, v2, v3
    mask_equals v5, 0xbf
    vmnor.mm v5, v2, v3
    mask_equals v5, 0x24
    vmxnor.mm v5, v2, v3
    mask_equals v5, 0x64

    vfirst.m t0, v2
    addi t0, t0, 4                  /* A dependent scalar use of the result. */
    check t0, 5
    vcpop.m t0, v2
    check t0, 4
    vmclr.m v0
    vfirst.m t0, v2, v0.t
    check t0, -1
    vmmv.m v0, v3
    vfirst.m t0, v2, v0.t
    check t0, 6
    vcpop.m t0, v2, v0.t
    check t0, 1

    /* Writing the predicate itself is legal for mask results. */
    li t0, 0x44
    vmv.s.x v0, t0
    vmsne.vv v0, v8, v16, v0.t
    mask_equals v0, 0x40

    /* Slide uses a full unsigned offset and preserves the leading lanes. */
    li t0, 0x55
    vmv.v.x v24, t0
    li a3, 2
    vslideup.vx v24, v8, a3
    vse8.v v24, (a4)
    fence rw, rw
    ld t0, 0(a4)
    check t0, 0x02807f0001ff5555
    li a3, (1 << 40)
    vslideup.vx v24, v8, a3
    vse8.v v24, (a4)
    fence rw, rw
    ld t0, 0(a4)
    check t0, 0x02807f0001ff5555

    /* Legal low-register overlap, with LMUL=2 and a one-register result. */
    vsetivli zero, 8, e8, m2, tu, mu
    vmsne.vv v8, v8, v16
    mask_equals v8, 0x5a

    /* Largest mask population and index exercise the full counter width. */
    vsetvli t0, zero, e8, m8, tu, mu
    check t0, 128
    vmset.m v1
    vcpop.m t0, v1
    check t0, 128
    la t0, last_mask
    vl1re8.v v1, (t0)
    vfirst.m t0, v1
    check t0, 127
    vsetivli zero, 0, e8, m8, tu, mu
    vfirst.m t0, v1
    check t0, -1
    vcpop.m t0, v1
    check t0, 0
    j pass

#elif defined(TEST_mask_alu_policy)
    li s3, 0
    vsetivli zero, 8, e8, m2, tu, mu
    illegal 0x670404d7              /* vmsne.vv v9, v16, v8: high overlap. */
    illegal 0x65000457              /* vmsne.vv v8, v16, v0, v0.t: mixed EEW. */
    illegal 0x6408a157              /* vmand.mm with reserved vm=0. */
    illegal 0x3a80b457              /* vslideup.vi v8, v8, 1: overlap. */
    csrwi vstart, 1
    illegal 0x4228a2d7              /* vfirst.m t0, v2 with nonzero vstart. */
    csrwi vstart, 1
    illegal 0x422822d7              /* vcpop.m t0, v2 with nonzero vstart. */
    csrwi vstart, 0
    check s3, 6

    /* Prestart bits must be preserved under the normal replay policy. */
    li t0, 0x05
    vmv.s.x v2, t0
    csrwi vstart, 3
    vmsne.vv v2, v8, v16
    mask_equals v2, 0x5d
    li t0, 0xff
    vmv.s.x v3, t0
    csrwi vstart, 4
    vmxor.mm v3, v2, v2
    mask_equals v3, 0x0f
    csrr t0, vstart
    check t0, 0
    j pass
#else
#error select a mask ALU test
#endif

.balign 4
trap:
#if defined(TEST_mask_alu_policy)
    csrr t0, mepc
    bne t0, s0, fail
    csrr t0, mcause
    check t0, 2
    csrr t0, mtval
    bne t0, s2, fail
    addi s3, s3, 1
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
left: .byte -1, 1, 0, 127, -128, 2, -1, -1
right: .byte -1, 0, 0, -1, 127, 2, 1, -1
output: .space 16
last_mask: .dword 0, 0x8000000000000000

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
.globl fromhost
fromhost: .dword 0
