/* Whole-register and packed-mask transfers independent of normal EEW/LMUL. */
.option norvc
.option norelax

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro load_all base
    mv t0, \base
    vl8re8.v v0, (t0)
    addi t0, t0, 128
    vl8re8.v v8, (t0)
    addi t0, t0, 128
    vl8re8.v v16, (t0)
    addi t0, t0, 128
    vl8re8.v v24, (t0)
.endm

.macro save_all base
    mv t0, \base
    vs8r.v v0, (t0)
    addi t0, t0, 128
    vs8r.v v8, (t0)
    addi t0, t0, 128
    vs8r.v v16, (t0)
    addi t0, t0, 128
    vs8r.v v24, (t0)
.endm

.macro compare left, right, size
    mv a0, \left
    mv a1, \right
    li a2, \size
    jal ra, compare_bytes
.endm

.macro roundtrip n, eew, vreg
    vl\n\()re\eew\().v \vreg, (s0)
    vs\n\()r.v \vreg, (s3)
    fence rw, rw
    compare s0, s3, (16 * \n)
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_trap
    csrw mtvec, t0
    li t0, 0x200
    csrs mstatus, t0

#if defined(TEST_context)
    la s0, image_a
    la s1, image_b
    la s2, saved_a
    la s3, scratch

    /* Fill each image with different contents in every byte and register. */
    mv t0, s0
    mv t1, s1
    li t2, 0
    li t3, 0x123456789abcdef0
    li t4, 0x9e3779b97f4a7c15
1:
    sd t3, 0(t0)
    not t5, t3
    sd t5, 0(t1)
    add t3, t3, t4
    addi t0, t0, 8
    addi t1, t1, 8
    addi t2, t2, 8
    li t5, 512
    bne t2, t5, 1b
    fence rw, rw

    /* Every EEW and NFIELDS encoding, including the top register group.
       Invalid vtype and vl=0 must not prevent whole-register transfers. */
    li t0, (1 << 63)
    vsetvl t1, zero, t0
    check t1, 0
    roundtrip 1, 8, v31
    roundtrip 1, 16, v31
    roundtrip 1, 32, v31
    roundtrip 1, 64, v31
    roundtrip 2, 8, v30
    roundtrip 2, 16, v30
    roundtrip 2, 32, v30
    roundtrip 2, 64, v30
    roundtrip 4, 8, v28
    roundtrip 4, 16, v28
    roundtrip 4, 32, v28
    roundtrip 4, 64, v28
    roundtrip 8, 8, v24
    roundtrip 8, 16, v24
    roundtrip 8, 32, v24
    roundtrip 8, 64, v24
    csrr t1, vtype
    check t1, (1 << 63)
    csrr t1, vl
    check t1, 0

    /* Save context A, run with context B, then recover all 32 registers.
       Save/restore the CSRs explicitly, as a supervisor would. */
    load_all s0
    vsetivli zero, 3, e32, m2, tu, mu
    csrwi vcsr, 7
    csrwi vstart, 1
    csrr s4, vl
    csrr s5, vtype
    csrr s6, vcsr
    csrr s7, vstart
    csrwi vstart, 0
    save_all s2
    fence rw, rw
    compare s0, s2, 512

    vsetivli zero, 0, e8, m8, ta, ma
    csrwi vcsr, 0
    load_all s1
    save_all s3
    fence rw, rw
    compare s1, s3, 512

    load_all s2
    vsetvl zero, s4, s5
    csrw vcsr, s6
    csrw vstart, s7
    csrr t0, vl
    bne t0, s4, fail
    csrr t0, vtype
    bne t0, s5, fail
    csrr t0, vcsr
    bne t0, s6, fail
    csrr t0, vstart
    bne t0, s7, fail
    csrwi vstart, 0
    save_all s3
    fence rw, rw
    compare s0, s3, 512

    /* The final byte in an eight-register group is index 127. */
    vsetivli zero, 1, e8, m8, tu, mu
    addi a3, s0, 384
    addi a4, s3, 384
    lbu t1, 126(a3)
    lbu t2, 127(a3)
    not t3, t1
    not t4, t2
    sb t3, 126(a4)
    sb t4, 127(a4)
    li t0, 127
    csrw vstart, t0
    vs8r.v v24, (a4)
    csrr t0, vstart
    check t0, 0
    fence rw, rw
    lbu t0, 126(a4)
    andi t3, t3, 255
    bne t0, t3, fail
    lbu t0, 127(a4)
    bne t0, t2, fail
    sb t1, 126(a4)
    compare s0, s3, 512

    j pass

#elif defined(TEST_whole_empty)
    /* The widths give different evl values despite the same VLEN. Use a
       legal vstart for the current vtype, but beyond the transfer length. */
    vsetivli zero, 1, e8, m8, tu, mu
    li a3, 0x50000000
    csrwi vstart, 2
    vl1re64.v v0, (a3)
    csrwi vstart, 16
    vs1r.v v0, (a3)
    csrr t0, vstart
    check t0, 0
    j pass

#elif defined(TEST_mask_state)
    la s0, mask_input
    la s1, mask_saved
    la s2, mask_zero
    li t0, -1
    sd t0, 0(s1)
    sd t0, 8(s1)
    fence rw, rw

    /* vl=13 -> two full memory bytes, including bits 13--15. */
    vsetivli zero, 13, e8, m2, tu, mu
    vlm.v v31, (s0)
    vsm.v v31, (s1)
    fence rw, rw
    ld t0, 0(s1)
    check t0, 0xffffffffffffdba5

    /* Prestart skips bytes, not individual mask bits. */
    vl1re8.v v31, (s2)
    sd zero, 0(s1)
    csrwi vstart, 1
    vlm.v v31, (s0)
    csrr t0, vstart
    check t0, 0
    vsm.v v31, (s1)
    fence rw, rw
    lhu t0, 0(s1)
    check t0, 0xdb00

    vlm.v v31, (s0)
    li t0, -1
    sd t0, 0(s1)
    csrwi vstart, 1
    vsm.v v31, (s1)
    fence rw, rw
    ld t0, 0(s1)
    check t0, 0xffffffffffffdbff

    /* Zero effective length means no request even for an unmapped base. */
    li a3, 0x50000000
    csrwi vstart, 2
    vlm.v v31, (a3)
    csrwi vstart, 2
    vsm.v v31, (a3)
    vsetivli zero, 0, e8, m2, tu, mu
    vlm.v v31, (a3)
    vsm.v v31, (a3)
    csrr t0, vstart
    check t0, 0
    j pass
#else
#error Select a test
#endif

compare_bytes:
    lbu t0, 0(a0)
    lbu t1, 0(a1)
    bne t0, t1, fail
    addi a0, a0, 1
    addi a1, a1, 1
    addi a2, a2, -1
    bnez a2, compare_bytes
    ret

.balign 4
machine_trap:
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
image_a: .space 512
image_b: .space 512
saved_a: .space 512
scratch: .space 512
mask_input: .dword 0x887766554433dba5
            .dword 0x1122334455667788
mask_zero: .dword 0, 0
mask_saved: .dword 0, 0

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
.globl fromhost
fromhost: .dword 0
