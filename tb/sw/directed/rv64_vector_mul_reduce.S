/* The multiplier retains the right half of the product and the reduction
   uses a scalar seed regardless of LMUL. */
.option norvc
.option norelax

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro product8 reg, value
    vse8.v \reg, (a3)
    fence rw, rw
    lwu t0, 0(a3)
    check t0, \value
.endm

.macro product16 reg, value
    vse16.v \reg, (a3)
    fence rw, rw
    ld t0, 0(a3)
    check t0, \value
.endm

.macro lane0 value
    vmv.x.s t0, v21
    check t0, \value
.endm

.macro seed_wide
    vsetivli zero, 4, e16, m2, tu, mu
    li t0, 100
    vmv.v.x v24, t0
    vsetivli zero, 4, e8, m1, tu, mu
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
    li t0, 0x200
    csrs mstatus, t0
    la a1, lhs
    la a2, rhs
    la a3, output

#if defined(TEST_vector_mul)
    vsetivli zero, 4, e8, m1, tu, mu
    vle8.v v8, (a1)
    vle8.v v16, (a2)
    vmul.vv v24, v8, v16
    product8 v24, 0xfeebeb00
    vmulh.vv v24, v8, v16
    product8 v24, 0xffffffff
    vmulhu.vv v24, v8, v16
    product8 v24, 0x01060201
    vmulhsu.vv v24, v8, v16
    product8 v24, 0xff06ffff

    vmv.v.i v24, 5
    vmacc.vv v24, v16, v8
    product8 v24, 0x03f0f005
    vmv.v.i v24, 5
    vnmsac.vv v24, v16, v8
    product8 v24, 0x071a1a05
    vmv.v.i v24, 5
    vmadd.vv v24, v16, v8
    product8 v24, 0x09f8088a
    vmv.v.i v24, 5
    vnmsub.vv v24, v16, v8
    product8 v24, 0xf516ea76

    vwmul.vv v24, v8, v16
    product16 v24, 0xfffeffebffebff00
    vwmulu.vv v24, v8, v16
    product16 v24, 0x01fe06eb02eb0100
    vwmulsu.vv v24, v8, v16
    product16 v24, 0xfffe06ebffebff00
    vmv.v.v v25, v8                 /* Allowed overlap with high group. */
    vwmul.vv v24, v25, v16
    product16 v24, 0xfffeffebffebff00

    seed_wide
    vwmaccsu.vv v24, v16, v8
    product16 v24, 0x0262004f034f0164
    seed_wide
    li a4, 3
    vwmaccus.vx v24, a4, v8
    product16 v24, 0x00610079004ffee4

    /* Masked scalar form tests GPR forwarding and undisturbed lanes. */
    vmv.v.i v24, 1
    li t0, 5
    vmv.s.x v0, t0
    li a4, 2
    vmul.vx v24, v8, a4, v0.t
    product8 v24, 0x010e0100

    vsetivli zero, 1, e64, m1, tu, mu
    vmv.v.i v8, -1
    li a4, 2
    vmulhu.vx v24, v8, a4
    vmv.x.s t0, v24
    check t0, 1
    vmulhsu.vx v24, v8, a4
    vmv.x.s t0, v24
    check t0, -1
    j pass

#elif defined(TEST_vector_wide)
    vsetivli zero, 4, e8, m1, tu, mu
    la a1, wide_lhs
    la a2, wide_rhs
    vle8.v v8, (a1)
    vle8.v v16, (a2)
    li t0, 0x8070605040302010
    sd t0, 8(a3)
    vwaddu.vv v24, v8, v16
    csrr t0, vtype
    check t0, 0  /* e8,m1,tu,mu is unchanged. */
    product16 v24, 0x0003010000780104
    ld t0, 8(a3)
    check t0, 0x8070605040302010

    # EEW comes from the load even though vtype remains e8,m1. Reuse
    # the loaded value in 16-bit arithmetic and compare the stored bytes.
    vle16.v v26, (a3)
    vsetivli zero, 4, e16, m2, tu, mu
    vadd.vi v26, v26, 1
    addi a3, a3, 16
    product16 v26, 0x0004010100790105
    j pass

#elif defined(TEST_vector_reduce)
    vsetivli zero, 4, e8, m2, tu, mu
    vle8.v v8, (a1)
    li t0, 10
    vmv.s.x v17, t0                 /* Scalar source may be odd under m2. */
    vredsum.vs v21, v8, v17
    lane0 -119
    vredand.vs v21, v8, v17
    lane0 0
    vredor.vs v21, v8, v17
    lane0 -1
    vredxor.vs v21, v8, v17
    lane0 -117
    vredminu.vs v21, v8, v17
    lane0 7
    vredmin.vs v21, v8, v17
    lane0 -128
    vredmaxu.vs v21, v8, v17
    lane0 -1
    vredmax.vs v21, v8, v17
    lane0 10

    li t0, 6
    vmv.s.x v0, t0
    vredsum.vs v21, v8, v17, v0.t
    lane0 10
    vmclr.m v0
    vredsum.vs v21, v8, v17, v0.t
    lane0 10                        /* All masked still writes the seed. */

    /* vl=0 must not overwrite the old destination with the seed. */
    li t0, 25
    vmv.s.x v21, t0
    vsetivli zero, 0, e8, m2, tu, mu
    vredsum.vs v21, v8, v17
    lane0 25

    vsetivli zero, 1, e16, m1, tu, mu
    li t0, 256
    vmv.s.x v17, t0
    vsetivli zero, 4, e8, m2, tu, mu
    vwredsum.vs v21, v8, v17
    vwredsumu.vs v23, v8, v17
    vsetivli zero, 1, e16, m1, tu, mu
    lane0 127
    vmv.x.s t0, v23
    check t0, 895

    /* Overlapping vd and the vector source is legal. */
    vsetivli zero, 4, e8, m2, tu, mu
    li t0, 10
    vmv.s.x v17, t0
    vredsum.vs v8, v8, v17
    vmv.x.s t0, v8
    check t0, -119
    j pass
#else
#error select a vector integer test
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
lhs: .byte -128, -7, 7, -1
rhs: .byte 2, 3, -3, 2
wide_lhs: .byte 250, 100, 255, 1
wide_rhs: .byte 10, 20, 1, 2
.balign 8
output: .space 32

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
.globl fromhost
fromhost: .dword 0
