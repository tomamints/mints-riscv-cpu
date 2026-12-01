/* Shared scalar/vector FP datapath and per-instruction flag accumulation. */
.option norvc
.option norelax

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro word_at offset, expected
    lwu t0, \offset(a3)
    check t0, \expected
.endm

.macro four w0, w1, w2, w3
    vse32.v v24, (a3)
    fence rw, rw
    word_at 0, \w0
    word_at 4, \w1
    word_at 8, \w2
    word_at 12, \w3
.endm

.macro splat reg, value
    li t0, \value
    vmv.v.x \reg, t0
.endm

.macro fma op, expect
    splat v24, 0x40a00000
    \op v24, v16, v8
    four \expect, \expect, \expect, \expect
.endm

.macro expect_trap here, next
    la s0, \here
    la s1, \next
    lwu s2, 0(s0)
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    li t0, 0x2200
    csrs mstatus, t0
    li s3, 0
    la a3, output

#if defined(TEST_arith)
    la a1, float32_a
    la a2, float32_b
    csrwi fcsr, 0
    vsetivli zero, 4, e32, m1, tu, mu
    vle32.v v8, (a1)
    vle32.v v16, (a2)
    vfadd.vv v24, v8, v16
    four 0x40600000, 0x3f800000, 0x40600000, 0x00000000
    vfsub.vv v24, v8, v16
    four 0xbf000000, 0xc0a00000, 0x40900000, 0x00000000
    vfmul.vv v24, v8, v16
    four 0x40400000, 0xc0c00000, 0xc0000000, 0x80000000
    vfmin.vv v24, v8, v16
    four 0x3fc00000, 0xc0000000, 0xbf000000, 0x80000000
    vfmax.vv v24, v8, v16
    four 0x40000000, 0x40400000, 0x40800000, 0x00000000
    vfsgnj.vv v24, v8, v16
    four 0x3fc00000, 0x40000000, 0xc0800000, 0x80000000
    vfsgnjn.vv v24, v8, v16
    four 0xbfc00000, 0xc0000000, 0x40800000, 0x00000000
    vfsgnjx.vv v24, v8, v16
    four 0x3fc00000, 0xc0000000, 0xc0800000, 0x80000000
    vfclass.v v24, v8
    four 64, 2, 64, 16

    li t0, 0x40000000
    fmv.w.x ft0, t0
    vfadd.vf v24, v8, ft0
    four 0x40600000, 0, 0x40c00000, 0x40000000
    vfrsub.vf v24, v8, ft0
    four 0x3f000000, 0x40800000, 0xc0000000, 0x40000000
    /* The same unboxed bits must be treated as a quiet NaN. */
    fmv.d.x ft0, t0
    vfadd.vf v24, v8, ft0
    four 0x7fc00000, 0x7fc00000, 0x7fc00000, 0x7fc00000
    csrr t0, fflags
    check t0, 0

    splat v8, 0x40000000
    splat v16, 0x40400000
    fma vfmacc.vv, 0x41300000
    fma vfnmacc.vv, 0xc1300000
    fma vfmsac.vv, 0x3f800000
    fma vfnmsac.vv, 0xbf800000
    fma vfmadd.vv, 0x41880000
    fma vfnmadd.vv, 0xc1880000
    fma vfmsub.vv, 0x41500000
    fma vfnmsub.vv, 0xc1500000
    splat v8, 0x3f800001
    splat v16, 0x3f7ffffe
    splat v24, 0xbf800000
    vfmacc.vv v24, v16, v8
    four 0xa8800000, 0xa8800000, 0xa8800000, 0xa8800000

    /* F64 lanes span more than one register at m2. */
    vsetivli zero, 4, e64, m2, tu, mu
    la a1, float64_a
    la a2, float64_b
    vle64.v v8, (a1)
    vle64.v v16, (a2)
    vfadd.vv v24, v8, v16
    vse64.v v24, (a3)
    fence rw, rw
    ld t0, 0(a3)
    check t0, 0x400c000000000000
    ld t0, 16(a3)
    check t0, 0x400c000000000000
    ld t0, 24(a3)
    check t0, 0
    li t0, 0x4000000000000000
    fmv.d.x ft0, t0
    vfmul.vf v24, v8, ft0
    vse64.v v24, (a3)
    fence rw, rw
    ld t0, 0(a3)
    check t0, 0x4008000000000000
    ld t0, 8(a3)
    check t0, 0xc010000000000000
    ld t0, 16(a3)
    check t0, 0x4020000000000000
    j pass

#elif defined(TEST_flags)
    la a1, flag_a
    la a2, flag_b
    vsetivli zero, 4, e32, m1, tu, mu
    vle32.v v8, (a1)
    vle32.v v16, (a2)
    splat v24, -1
    li t0, 6
    vmv.s.x v0, t0
    csrwi fcsr, 8                   /* Preserve an existing DZ flag. */
    li t0, 0x6000
    csrc mstatus, t0
    li t0, 0x2000
    csrs mstatus, t0                /* FS Initial, VS enabled. */
    vfmul.vv v24, v8, v16, v0.t
    csrr t0, fflags
    check t0, 13                    /* DZ | OF | NX, not NV from masked lane. */
    csrr t0, mstatus
    srli t0, t0, 13
    andi t0, t0, 3
    check t0, 3
    four 0xffffffff, 0x7f800000, 0x3f800000, 0xffffffff
    vfmul.vv v24, v8, v16
    csrr t0, fflags
    check t0, 29                   /* NV from 0 * infinity is now observed. */
    four 0x7fc00000, 0x7f800000, 0x3f800000, 0

    /* Exactly half an ulp rounds differently under RNE and RUP. */
    csrwi fcsr, 0
    splat v8, 0x3f800000
    splat v16, 0x33800000
    vfadd.vv v24, v8, v16
    four 0x3f800000, 0x3f800000, 0x3f800000, 0x3f800000
    csrr t0, fflags
    check t0, 1
    csrwi frm, 3
    vfadd.vv v24, v8, v16
    four 0x3f800001, 0x3f800001, 0x3f800001, 0x3f800001
    csrr t0, fflags
    check t0, 1

    /* Active length zero retires without evaluating any lane. */
    csrwi fcsr, 0
    vsetivli zero, 0, e32, m1, tu, mu
    vfadd.vv v24, v8, v16
    csrr t0, fflags
    check t0, 0
    j pass

#elif defined(TEST_convert)
    /* Binary16 subnormal and signaling NaN widen without FP registers. */
    csrwi fcsr, 0
    vsetivli zero, 4, e16, m1, tu, mu
    la a1, half_a
    vle16.v v8, (a1)
    vfwcvt.f.f.v v24, v8
    four 0x3fc00000, 0xc0000000, 0x33800000, 0x7fc00000
    csrr t0, fflags
    check t0, 16
    vfncvt.f.f.w v8, v24
    vse16.v v8, (a3)
    fence rw, rw
    ld t0, 0(a3)
    check t0, 0x7e000001c0003e00

    csrwi fcsr, 0
    vle16.v v8, (a1)
    li t0, 7
    vmv.s.x v0, t0
    vfwcvt.f.f.v v24, v8, v0.t
    csrr t0, fflags
    check t0, 0                     /* The inactive signaling NaN sets no flag. */

    /* Narrowing exercises round-to-nearest vs upward, with OF/UF/NX. */
    la a1, half_edges
    vle32.v v24, (a1)
    vfncvt.f.f.w v8, v24
    vse16.v v8, (a3)
    fence rw, rw
    ld t0, 0(a3)
    check t0, 0x80007c0000003c00
    csrr t0, fflags
    check t0, 7
    csrwi fcsr, 0
    csrwi frm, 3
    vfncvt.f.f.w v8, v24
    vse16.v v8, (a3)
    fence rw, rw
    ld t0, 0(a3)
    check t0, 0x80007c0000013c01
    csrr t0, fflags
    check t0, 7

    /* At SEW=32 the same encodings convert FP32 to/from FP64. */
    csrwi fcsr, 0
    vsetivli zero, 4, e32, m1, tu, mu
    la a1, single_edges
    vle32.v v8, (a1)
    vfwcvt.f.f.v v24, v8
    vse64.v v24, (a3)
    fence rw, rw
    ld t0, 0(a3)
    check t0, 0x3ff8000000000000
    ld t0, 8(a3)
    check t0, 0x8000000000000000
    ld t0, 16(a3)
    check t0, 0x36a0000000000000
    ld t0, 24(a3)
    check t0, 0x7ff0000000000000
    vfncvt.f.f.w v24, v24           /* Legal narrowing overlap at low end. */
    four 0x3fc00000, 0x80000000, 1, 0x7f800000
    csrr t0, fflags
    check t0, 0
    j pass

#elif defined(TEST_iterative)
    csrwi fcsr, 0
    la a1, div_a
    la a2, div_b
    vsetivli zero, 4, e32, m1, tu, mu
    vle32.v v8, (a1)
    vle32.v v16, (a2)
    vfdiv.vv v24, v8, v16
    four 0x40400000, 0x7f800000, 0, 0x80000000
    csrr t0, fflags
    check t0, 8

    la a1, sqrt_a
    vle32.v v8, (a1)
    splat v24, -1
    li t0, 11
    vmv.s.x v0, t0
    csrwi fcsr, 0
    vfsqrt.v v24, v8, v0.t
    four 0x40400000, 0x40000000, 0xffffffff, 0x80000000
    csrr t0, fflags
    check t0, 0
    vfsqrt.v v24, v8
    four 0x40400000, 0x40000000, 0x7fc00000, 0x80000000
    csrr t0, fflags
    check t0, 16

    la a1, reverse_a
    vle32.v v8, (a1)
    li t0, 0x41400000
    fmv.w.x ft0, t0                 /* 12 divided by each vector lane. */
    vfrdiv.vf v24, v8, ft0
    four 0x40800000, 0x40400000, 0xc0c00000, 0x40000000

    /* Back-to-back scalar/vector uses of the same iterative unit. */
    csrwi fcsr, 0
    vsetivli zero, 4, e64, m2, tu, mu
    la a1, float64_a
    vle64.v v8, (a1)
    li t0, 0x4020000000000000
    fmv.d.x ft0, t0
    li t0, 0x4000000000000000
    fmv.d.x ft1, t0
    fdiv.d ft2, ft0, ft1
    vfdiv.vf v24, v8, ft1
    fsqrt.d ft3, ft2
    fmv.x.d t0, ft2
    check t0, 0x4010000000000000
    fmv.x.d t0, ft3
    check t0, 0x4000000000000000
    vse64.v v24, (a3)
    fence rw, rw
    ld t0, 0(a3)
    check t0, 0x3fe8000000000000
    ld t0, 8(a3)
    check t0, 0xbff0000000000000
    ld t0, 16(a3)
    check t0, 0x4000000000000000
    ld t0, 24(a3)
    check t0, 0
    csrr t0, fflags
    check t0, 0
    j pass

#elif defined(TEST_compare)
    vsetivli zero, 4, e32, m1, tu, mu
    la a1, compare_a
    la a2, compare_b
    vle32.v v8, (a1)
    vle32.v v16, (a2)
    csrwi fcsr, 0
    vmfeq.vv v24, v8, v16
    vsm.v v24, (a3)
    lbu t0, 0(a3)
    andi t0, t0, 15
    check t0, 1
    csrr t0, fflags
    check t0, 16
    vmfne.vv v24, v8, v16
    vsm.v v24, (a3)
    lbu t0, 0(a3)
    andi t0, t0, 15
    check t0, 14

    # Only the quiet NaN is active. EQ is quiet, LT sets NV.
    li t0, 4
    vmv.s.x v0, t0
    csrwi fflags, 0
    vmfeq.vv v24, v8, v16, v0.t
    csrr t0, fflags
    check t0, 0
    vmflt.vv v24, v8, v16, v0.t
    csrr t0, fflags
    check t0, 16
    li t0, 0x3f800000
    fmv.w.x ft0, t0
    vmfgt.vf v24, v8, ft0
    vsm.v v24, (a3)
    lbu t0, 0(a3)
    andi t0, t0, 15
    check t0, 8
    li t0, 0x40000000
    fmv.w.x ft0, t0
    vmfge.vf v24, v8, ft0
    vsm.v v24, (a3)
    lbu t0, 0(a3)
    andi t0, t0, 15
    check t0, 8
    li t0, 0xf
    vmv.s.x v0, t0
    vmfle.vf v0, v8, ft0, v0.t
    vsm.v v0, (a3)
    lbu t0, 0(a3)
    andi t0, t0, 15
    check t0, 9
    vsetivli zero, 2, e64, m1, tu, mu
    la a1, float64_a
    la a2, float64_b
    vle64.v v8, (a1)
    vle64.v v16, (a2)
    csrwi fflags, 0
    vmflt.vv v24, v8, v16
    vsm.v v24, (a3)
    lbu t0, 0(a3)
    andi t0, t0, 3
    check t0, 3
    csrr t0, fflags
    check t0, 0
    j pass

#elif defined(TEST_reduce)
    vsetivli zero, 4, e32, m2, tu, mu
    la a1, reduce_a
    vle32.v v8, (a1)
    li t0, 0x3f800000
    vmv.s.x v17, t0
    csrwi fcsr, 0
    vfredosum.vs v25, v8, v17
    vmv.x.s t0, v25
    check t0, 0x40400000
    csrr t0, fflags
    check t0, 1
    vfredmax.vs v25, v8, v17
    vmv.x.s t0, v25
    check t0, 0x4c000000
    vfredmin.vs v25, v8, v17
    vmv.x.s t0, v25
    check t0, 0xffffffffcc000000

    # An exact sum allows comparison with models that use a different tree.
    li t0, 12
    vmv.s.x v0, t0
    csrwi fflags, 0
    vfredusum.vs v25, v8, v17, v0.t
    vmv.x.s t0, v25
    check t0, 0x40800000
    csrr t0, fflags
    check t0, 0

    # No active lanes copies the seed, including an sNaN's bits, without NV.
    li t0, 0x7f800001
    vmv.s.x v17, t0
    vmv.s.x v0, zero
    vfredosum.vs v25, v8, v17, v0.t
    vmv.x.s t0, v25
    check t0, 0x7f800001
    csrr t0, fflags
    check t0, 0
    vsetivli zero, 0, e32, m2, tu, mu
    vfredmax.vs v25, v8, v27
    vsetivli zero, 4, e32, m2, tu, mu
    vmv.x.s t0, v25
    check t0, 0x7f800001

    # The scalar seed/destination use EEW 64 and EMUL 1.
    vsetivli zero, 2, e64, m1, tu, mu
    li t0, 0x3ff0000000000000
    vmv.s.x v17, t0
    vsetivli zero, 4, e32, m2, tu, mu
    vfwredosum.vs v25, v8, v17
    vfwredusum.vs v27, v8, v17
    vsetivli zero, 2, e64, m1, tu, mu
    vmv.x.s t0, v25
    check t0, 0x4010000000000000
    vmv.x.s t0, v27
    check t0, 0x4010000000000000
    csrr t0, fflags
    check t0, 0
    # A signaling NaN in a widened lane contributes NV during conversion.
    vsetivli zero, 1, e32, m1, tu, mu
    li t0, 0x7f800001
    vmv.s.x v8, t0
    vfwredosum.vs v25, v8, v17
    vsetivli zero, 1, e64, m1, tu, mu
    vmv.x.s t0, v25
    check t0, 0x7ff8000000000000
    csrr t0, fflags
    check t0, 16
    j pass

#elif defined(TEST_integer_convert)
    # Both directions at SEW=32, including the rounding override and
    # the specified saturation values for NaN and unsigned overflow.
    vsetivli zero, 4, e32, m1, tu, mu
    la a1, integer_edges
    vle32.v v8, (a1)
    csrwi fcsr, 0
    vfcvt.x.f.v v24, v8
    four 2, 0xfffffffe, 0x7fffffff, 0x7fffffff
    csrr t0, fflags
    check t0, 17
    csrwi fflags, 0
    csrwi frm, 2
    vfcvt.rtz.xu.f.v v24, v8
    four 1, 0, 0xffffffff, 0xffffffff
    csrr t0, fflags
    check t0, 17
    csrwi fflags, 0
    li t0, 1
    vmv.s.x v0, t0
    vfcvt.x.f.v v24, v8, v0.t
    four 1, 0, 0xffffffff, 0xffffffff
    csrr t0, fflags
    check t0, 1
    csrwi fcsr, 0
    splat v8, 0xffffffff
    vfcvt.f.x.v v24, v8
    four 0xbf800000, 0xbf800000, 0xbf800000, 0xbf800000
    vfcvt.f.xu.v v24, v8
    four 0x4f800000, 0x4f800000, 0x4f800000, 0x4f800000
    csrr t0, fflags
    check t0, 1

    # FP64 into an integer lane and back, preserving a value wider than i32.
    vsetivli zero, 2, e64, m1, tu, mu
    splat v8, 0x41f0000000000000
    csrwi fflags, 0
    vfcvt.x.f.v v24, v8
    vmv.x.s t0, v24
    check t0, 0x100000000
    vfcvt.f.x.v v24, v24
    vmv.x.s t0, v24
    check t0, 0x41f0000000000000
    csrr t0, fflags
    check t0, 0

    # i16->FP32 widening, then FP32->i16 narrowing using the real 16-bit
    # bounds and packed writes. The tail/elements past vl stay unchanged.
    vsetivli zero, 4, e16, m1, tu, mu
    splat v8, -1
    vfwcvt.f.x.v v24, v8
    vsetivli zero, 4, e32, m2, tu, mu
    four 0xbf800000, 0xbf800000, 0xbf800000, 0xbf800000
    vsetivli zero, 4, e16, m1, tu, mu
    vfwcvt.f.xu.v v24, v8
    vsetivli zero, 4, e32, m2, tu, mu
    four 0x477fff00, 0x477fff00, 0x477fff00, 0x477fff00
    la a1, short_edges
    vle32.v v8, (a1)
    vsetivli zero, 4, e16, m1, tu, mu
    csrwi fflags, 0
    vfncvt.x.f.w v24, v8
    vse16.v v24, (a3)
    lhu t0, 0(a3)
    check t0, 0x7fff
    lhu t0, 2(a3)
    check t0, 0x8000
    lhu t0, 4(a3)
    check t0, 0x7fff
    lhu t0, 6(a3)
    check t0, 2
    csrr t0, fflags
    check t0, 17
    csrwi fflags, 0
    vfncvt.rtz.xu.f.w v24, v8
    vse16.v v24, (a3)
    lhu t0, 0(a3)
    check t0, 0x8000
    lhu t0, 2(a3)
    check t0, 0
    lhu t0, 4(a3)
    check t0, 0xffff
    lhu t0, 6(a3)
    check t0, 1
    csrr t0, fflags
    check t0, 17

    # Round-to-odd jam on a halfway value, exact one, finite overflow
    # and tiny nonzero underflow. Use RNE in frm to distinguish the override.
    vsetivli zero, 4, e64, m2, tu, mu
    la a1, odd_edges
    vle64.v v8, (a1)
    vsetivli zero, 4, e32, m1, tu, mu
    csrwi fcsr, 0
    vfncvt.rod.f.f.w v24, v8
    four 0x3f800001, 0x3f800000, 0x7f7fffff, 1
    csrr t0, fflags
    check t0, 7
    j pass

#elif defined(TEST_widen_arith)
    /* Compute in D, rather than rounding to S and widening the result. */
    csrwi fcsr, 0
    vsetivli zero, 4, e32, m1, tu, mu
    la a1, wide32_edges
    vle32.v v8, (a1)
    vfwadd.vv v24, v8, v8
    vsetivli zero, 4, e64, m2, tu, mu
    vse64.v v24, (a3)
    fence rw, rw
    ld t0, 0(a3)
    check t0, 0x47ffffffe0000000
    ld t0, 8(a3)
    check t0, 0x36b0000000000000
    ld t0, 16(a3)
    check t0, 0x8000000000000000
    ld t0, 24(a3)
    check t0, 0x7ff8000000000000
    csrr t0, fflags
    check t0, 16

    /* A wide accumulator retains bits beyond single precision. */
    splat v24, 0x3cf0000000000000
    csrwi fcsr, 0
    vsetivli zero, 4, e32, m1, tu, mu
    splat v8, 0x40000000
    splat v16, 0x40400000
    vfwmacc.vv v24, v8, v16
    li t0, 0x3f800000
    fmv.w.x ft0, t0
    vfwsub.wf v24, v24, ft0
    vsetivli zero, 4, e64, m2, tu, mu
    vse64.v v24, (a3)
    fence rw, rw
    ld t0, 24(a3)
    check t0, 0x4014000000000004
    csrr t0, fflags
    check t0, 0

    /* A masked-out sNaN must not set NV, when supplied as either vector operand. */
    vsetivli zero, 4, e32, m1, tu, mu
    li t0, 1
    vmv.s.x v0, t0
    la a1, wide32_edges
    vle32.v v8, (a1)
    vfwadd.vv v24, v8, v16, v0.t
    vfwadd.vv v24, v16, v8, v0.t
    csrr t0, fflags
    check t0, 1
    csrwi fcsr, 0

    /* Invalid boxing is treated as qNaN, not as the sNaN low bits. */
    li t0, 0x7f800001
    fmv.d.x ft0, t0
    vfwmul.vf v24, v16, ft0
    csrr t0, fflags
    check t0, 0
    vsetivli zero, 4, e64, m2, tu, mu
    vse64.v v24, (a3)
    fence rw, rw
    ld t0, 24(a3)
    check t0, 0x7ff8000000000000
    j pass

#elif defined(TEST_estimate)
    csrwi fcsr, 0
    vsetivli zero, 4, e32, m1, tu, mu
    la a1, est32_limits
    vle32.v v8, (a1)
    vfrec7.v v24, v8
    four 0x7e900000, 0x00214000, 0x7f800000, 0xff800000
    csrr t0, fflags
    check t0, 5             # OF | NX, only from the tiny inputs
    csrwi fflags, 0
    csrwi frm, 1           # RTZ
    vfrec7.v v24, v8
    four 0x7e900000, 0x00214000, 0x7f7fffff, 0xff7fffff
    csrr t0, fflags
    check t0, 5

    csrwi fcsr, 0
    la a1, rsqrt32_inputs
    vle32.v v8, (a1)
    li t0, 3
    vmv.s.x v0, t0
    splat v24, 0xbe800000
    vfrsqrt7.v v24, v8, v0.t
    four 0x3f7f0000, 0x3eff0000, 0xbe800000, 0xbe800000
    csrr t0, fflags
    check t0, 0
    csrwi frm, 3           # RUP does not change rsqrt
    vfrsqrt7.v v24, v8
    four 0x3f7f0000, 0x3eff0000, 0x7fc00000, 0xff800000
    csrr t0, fflags
    check t0, 24           # NV | DZ

    csrwi fcsr, 0
    vsetivli zero, 2, e64, m1, tu, mu
    la a1, est64_special
    vle64.v v8, (a1)
    vfrec7.v v24, v8
    vse64.v v24, (a3)
    fence rw, rw
    ld t0, 0(a3)
    check t0, 0x3fefe00000000000
    ld t0, 8(a3)
    check t0, 0x7ff8000000000000
    csrr t0, fflags
    check t0, 16
    j pass

#elif defined(TEST_permute)
    vsetivli zero, 4, e32, m1, tu, mu
    la a1, float32_a
    vle32.v v8, (a1)
    li t0, 0x7f800055              # A valid FP32 NaN box, signaling payload.
    fmv.w.x ft0, t0
    li t0, 5
    vmv.s.x v0, t0
    csrwi fcsr, 1                 # Keep a preexisting flag; don't add NV.
    vfmerge.vfm v24, v8, ft0, v0
    four 0x7f800055, 0xc0000000, 0x7f800055, 0x00000000
    li t0, 0x3f800000             # Bad FP32 box (upper 32 bits are zero).
    fmv.d.x ft1, t0
    vfmv.v.f v24, ft1
    four 0x7fc00000, 0x7fc00000, 0x7fc00000, 0x7fc00000
    vfmv.v.f v24, ft0
    four 0x7f800055, 0x7f800055, 0x7f800055, 0x7f800055
    vfslide1up.vf v24, v8, ft0
    four 0x7f800055, 0x3fc00000, 0xc0000000, 0x40800000
    li t0, 10
    vmv.s.x v0, t0
    vfslide1down.vf v24, v8, ft1, v0.t
    four 0x7f800055, 0x40800000, 0xc0000000, 0x7fc00000
    csrr t0, fflags
    check t0, 1

    # The 64-bit case spans two registers. A true 64-bit payload has
    # no narrow NaN box and must be copied bit-for-bit.
    vsetivli zero, 3, e64, m2, tu, mu
    la a1, float64_a
    vle64.v v8, (a1)
    li t0, 0x7ff0000000000055
    fmv.d.x ft0, t0
    vfslide1down.vf v8, v8, ft0
    vse64.v v8, (a3)
    fence rw, rw
    ld t0, 0(a3)
    check t0, 0xc000000000000000
    ld t0, 8(a3)
    check t0, 0x4010000000000000
    ld t0, 16(a3)
    check t0, 0x7ff0000000000055
    csrr t0, fflags
    check t0, 1
    j pass

#elif defined(TEST_scalar_move)
    vsetivli zero, 1, e64, m1, tu, mu
    li t0, 0x1234567800000000
    vmv.s.x v9, t0
    vsetivli zero, 3, e32, m2, tu, mu
    li t0, 0x7f800055
    fmv.w.x ft0, t0
    csrwi fcsr, 1
    vfmv.s.f v9, ft0       # v9 is a single register, not an LMUL=2 group.
    fmv.d.x ft0, zero
    li t0, 0x6000
    csrc mstatus, t0
    li t0, 0x2000
    csrs mstatus, t0
    vfmv.f.s ft0, v9       # f0 is writable and the following scalar sees it.
    fmv.x.d t0, ft0
    check t0, 0xffffffff7f800055
    csrr t0, mstatus
    li t1, 0x6000
    and t0, t0, t1
    check t0, 0x6000      # The FP destination write marks FS dirty.
    vsetivli zero, 1, e64, m1, tu, mu
    vmv.x.s t0, v9
    check t0, 0x123456787f800055

    vsetivli zero, 2, e32, m1, tu, mu
    li t0, 0x3f800000
    fmv.d.x ft1, t0       # Invalid FP32 scalar box yields the canonical NaN.
    vfmv.s.f v9, ft1
    vmv.x.s t0, v9
    check t0, 0x7fc00000

    vsetivli zero, 0, e32, m1, tu, mu
    vfmv.s.f v9, ft0      # Insertion with VL=0 must not change v9.
    vfmv.f.s ft2, v9      # Extraction still writes an FP register.
    fmv.x.d t0, ft2
    check t0, 0xffffffff7fc00000
    csrr t0, vl
    check t0, 0

    vsetivli zero, 1, e64, m1, tu, mu
    li t0, 0xfff0000000000055
    fmv.d.x ft1, t0
    vfmv.s.f v9, ft1
    vfmv.f.s ft2, v9
    fmv.x.d t0, ft2
    check t0, 0xfff0000000000055
    csrr t0, fflags
    check t0, 1
    j pass

#elif defined(TEST_policy)
    vsetivli zero, 1, e32, m1, tu, mu
    li t0, 0x6000
    csrc mstatus, t0
    expect_trap fp_off, after_fp_off
fp_off:
    vfadd.vv v24, v8, v16
    j fail
after_fp_off:
    expect_trap perm_fp_off, after_perm_fp_off
perm_fp_off:
    vfmv.v.f v24, ft0
    j fail
after_perm_fp_off:
    li t0, 0x2000
    csrs mstatus, t0
    csrwi frm, 7
    expect_trap bad_rm, after_rm
bad_rm:
    vfadd.vv v24, v8, v16
    j fail
after_rm:
    csrwi frm, 0
    vsetivli zero, 1, e16, m1, tu, mu
    expect_trap small_sew, after_small
small_sew:
    vfadd.vv v24, v8, v16
    j fail
after_small:
    vsetivli zero, 1, e32, m1, tu, mu
    li t0, 0x600
    csrc mstatus, t0
    expect_trap vs_off, after_vs_off
vs_off:
    vfadd.vv v24, v8, v16
    j fail
after_vs_off:
    check s3, 5
    csrr t0, fflags
    check t0, 0
    j pass
#else
#error select a floating point vector test
#endif

.balign 4
trap:
#if defined(TEST_policy)
    csrr t0, mcause
    check t0, 2
    csrr t0, mepc
    bne t0, s0, fail
    csrr t0, mtval
    bne t0, s2, fail
    addi s3, s3, 1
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
est64_special: .dword 0x3ff0000000000000, 0x7ff0000000000001
est32_limits: .word 0x00718abc, 0x7f765432, 0x00000001, 0x80000001
rsqrt32_inputs: .word 0x3f800000, 0x40800000, 0xbf800000, 0x80000000
wide32_edges: .word 0x7f7fffff, 0x00000001, 0x80000000, 0x7f800001
float32_a: .word 0x3fc00000, 0xc0000000, 0x40800000, 0
float32_b: .word 0x40000000, 0x40400000, 0xbf000000, 0x80000000
float64_a: .dword 0x3ff8000000000000, 0xc000000000000000, 0x4010000000000000, 0
float64_b: .dword 0x4000000000000000, 0x4008000000000000, 0xbfe0000000000000, 0x8000000000000000
flag_a: .word 0x7f800000, 0x7f7fffff, 0x3f800000, 0
flag_b: .word 0, 0x40000000, 0x3f800000, 0
half_edges: .word 0x3f801000, 0x33000000, 0x47800000, 0x80000000
single_edges: .word 0x3fc00000, 0x80000000, 1, 0x7f800000
half_a: .half 0x3e00, 0xc000, 1, 0x7c01
div_a: .word 0x41100000, 0x40800000, 0, 0x80000000
div_b: .word 0x40400000, 0, 0x40000000, 0x40400000
sqrt_a: .word 0x41100000, 0x40800000, 0xbf800000, 0x80000000
reverse_a: .word 0x40400000, 0x40800000, 0xc0000000, 0x40c00000
compare_a: .word 0, 0x7f800001, 0x7fc00001, 0x40000000
compare_b: .word 0x80000000, 0x3f800000, 0x3f800000, 0x3f800000
reduce_a: .word 0x4c000000, 0xcc000000, 0x3f800000, 0x40000000
integer_edges: .word 0x3fc00000, 0xbfc00000, 0x7fc00000, 0x4f800000
short_edges: .word 0x47000000, 0xc7000100, 0x477fff00, 0x3fe00000
.balign 8
odd_edges: .dword 0x3ff0000010000000, 0x3ff0000000000000, 0x7fefffffffffffff, 1
output: .space 32

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
.globl fromhost
fromhost: .dword 0
