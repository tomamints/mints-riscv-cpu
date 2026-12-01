/* RVV integer slice. Observe vector elements through architectural instructions. */
.option norvc
.option norelax
.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro first vec, value
    vmv.x.s t5, \vec
    check t5, \value
.endm

/* v24 is aligned for any supported LMUL. */
.macro element vec, index, value
    li t4, \index
    vslidedown.vx v24, \vec, t4
    first v24, \value
.endm

.macro saturation expected
    csrr t5, vxsat
    check t5, \expected
.endm

.macro illegal pc, next
    la s0, \pc
    la s1, \next
    lwu s2, 0(s0)
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    li t0, 0x200
    csrs mstatus, t0

#if defined(TEST_integer)
    vsetivli zero, 2, e64, m1, tu, mu
    li t0, -10
    vmv.v.x v8, t0
    vmv.v.i v9, 3
    vmv.v.v v10, v8
    first v10, -10
    vadd.vv v10, v8, v9
    first v10, -7
    vadd.vx v10, v9, t0
    first v10, -7
    vadd.vi v10, v9, -2
    first v10, 1
    vsub.vv v10, v8, v9
    first v10, -13
    vsub.vx v10, v9, t0
    first v10, 13
    vrsub.vx v10, v9, t0
    first v10, -13
    vrsub.vi v10, v8, -2
    first v10, 8

    vand.vv v10, v8, v9
    first v10, 2
    vand.vx v10, v9, t0
    first v10, 2
    vand.vi v10, v8, 7
    first v10, 6
    vor.vv v10, v8, v9
    first v10, -9
    vor.vx v10, v9, t0
    first v10, -9
    vor.vi v10, v8, 7
    first v10, -9
    vxor.vv v10, v8, v9
    first v10, -11
    vxor.vx v10, v9, t0
    first v10, -11
    vxor.vi v10, v8, 7
    first v10, -15

    vmin.vv v10, v8, v9
    first v10, -10
    vmin.vx v10, v9, t0
    first v10, -10
    vminu.vv v10, v8, v9
    first v10, 3
    vminu.vx v10, v9, t0
    first v10, 3
    vmax.vv v10, v8, v9
    first v10, 3
    vmax.vx v10, v9, t0
    first v10, 3
    vmaxu.vv v10, v8, v9
    first v10, -10
    vmaxu.vx v10, v9, t0
    first v10, -10

    li t0, 67                         /* SEW=64, take low 6 bits. */
    vsll.vv v10, v8, v9
    first v10, -80
    vsll.vx v10, v8, t0
    first v10, -80
    vsll.vi v10, v9, 31
    first v10, 0x180000000
    vsrl.vv v10, v8, v9
    first v10, 0x1ffffffffffffffe
    vsrl.vx v10, v8, t0
    first v10, 0x1ffffffffffffffe
    vsrl.vi v10, v8, 31
    first v10, 0x1ffffffff
    vsra.vv v10, v8, v9
    first v10, -2
    vsra.vx v10, v8, t0
    first v10, -2
    vsra.vi v10, v8, 31
    first v10, -1

    vsetivli zero, 4, e32, m1, tu, mu
    li t0, 0x80000000
    vmv.v.x v8, t0
    vsra.vi v10, v8, 31
    first v10, -1
    vsrl.vi v10, v8, 31
    first v10, 1
    vadd.vv v10, v8, v8
    first v10, 0
    vmv.x.s t1, v8
    addi t1, t1, 1                   /* Immediately consume the scalar result. */
    check t1, -2147483647
    j pass

#elif defined(TEST_layout)
    vsetivli zero, 2, e64, m1, tu, mu
    vmv.v.i v0, -1
    li t0, 0x5555555555555555
    vmv.s.x v0, t0                   /* Low 64 mask bits alternate; high 64 stay one. */

    vsetvli t0, zero, e8, m8, tu, mu
    check t0, 128
    vid.v v8
    vmv.v.i v16, -1
    vadd.vi v16, v8, 1, v0.t
    element v16, 0, 1
    element v16, 1, -1
    element v16, 62, 63
    element v16, 63, -1
    element v16, 64, 65
    element v16, 127, -128

    vsetivli zero, 1, e8, m8, tu, mu
    element v16, 127, -128          /* Slide reads elements < VLMAX even if >= VL. */
    element v16, 128, 0
    element v16, -1, 0

    vsetivli zero, 0, e8, m8, tu, mu
    li t0, 42
    vmv.s.x v16, t0                 /* VL=0 suppresses the write, not the read. */
    first v16, 1

    vsetvli t0, zero, e16, m2, tu, mu
    check t0, 16
    vid.v v8
    vadd.vi v8, v8, -3              /* In-place arithmetic across v8 and v9. */
    element v8, 0, -3
    element v8, 8, 5
    vslidedown.vi v8, v8, 7         /* In-place slide: read above each write. */
    element v8, 0, 4
    element v8, 8, 12
    element v8, 9, 0

    vsetvli t0, zero, e16, mf2, tu, mu
    check t0, 4
    vid.v v8
    vadd.vi v16, v8, -1
    element v16, 0, -1
    element v16, 3, 2
    element v16, 4, 0
    vsetvli t0, zero, e8, mf8, tu, mu
    check t0, 2
    vid.v v9
    element v9, 1, 1

    vsetvli t0, zero, e64, m2, tu, mu
    li t0, -44
    vmv.s.x v9, t0                 /* These scalar moves ignore group alignment. */
    first v9, -44
    j pass

#elif defined(TEST_resume)
    vsetvli t0, zero, e8, m8, tu, mu
    vid.v v8
    vmv.v.i v16, 0
    li t0, 31
    csrw vstart, t0
    vadd.vi v16, v8, 2
    csrr t1, vstart
    check t1, 0
    element v16, 30, 0             /* Prestart element is untouched. */
    element v16, 31, 33
    element v16, 127, -127

    vsetivli zero, 32-1, e8, m8, tu, mu
    li t0, 31
    csrw vstart, t0
    vadd.vi v16, v8, 5              /* vstart >= vl, no body. */
    csrr t1, vstart
    check t1, 0
    first v16, 0
    element v16, 127, -127          /* Slide-down reads an element < VLMAX, not just < VL. */
    element v16, 128, 0
    element v16, -1, 0

    # A resumed permutation preserves the destination's prestart lanes.
    vsetivli zero, 6, e8, m1, tu, mu
    vid.v v8
    vmv.v.i v16, -7
    li t0, 42
    csrwi vstart, 2
    vslide1up.vx v16, v8, t0
    csrr t1, vstart
    check t1, 0
    first v16, -7
    element v16, 1, -7
    element v16, 2, 1
    element v16, 5, 4

    # Whole copies resume by SEW, not by byte or register number.
    vsetvli t0, zero, e8, m2, tu, mu
    vid.v v8
    vmv.v.i v16, -1
    vsetivli zero, 0, e16, m1, tu, mu
    csrwi vstart, 5
    vmv2r.v v16, v8
    csrr t0, vl
    check t0, 0
    csrr t0, vstart
    check t0, 0
    vsetvli t0, zero, e8, m2, tu, mu
    element v16, 9, -1
    element v16, 10, 10
    element v16, 15, 15
    element v16, 16, 16
    element v16, 31, 31

    j pass

#elif defined(TEST_interrupt)
    vsetvli t0, zero, e8, m8, tu, mu
    vid.v v8
    vmv.v.i v16, 0
    li s5, 0x02004000                /* ACLINT mtimecmp */
    li t0, 128
    csrs mie, t0
    csrsi mstatus, 8
    la s0, after_long
    li s4, 0
    .balign 32
    rdtime t0
    addi t0, t0, 96
    sd t0, 0(s5)
    vadd.vi v16, v8, 1               /* 128 lanes, expires with the unit active. */
after_long:
    nop
    check s4, 1
    j pass

#elif defined(TEST_zvbb)
    vsetivli zero, 1, e64, m1, tu, mu
    vmv.v.i v8, 1
    vror.vi v10, v8, 37              /* The immediate includes bit 26. */
    first v10, 0x8000000
    li t0, 63
    vrol.vx v10, v8, t0
    first v10, (1 << 63)
    li t0, 65
    vror.vx v10, v8, t0
    first v10, (1 << 63)
    li t0, -1
    vandn.vx v10, v8, t0
    first v10, 0

    vsetivli zero, 1, e16, m1, tu, mu
    li t0, 0x1201
    vmv.v.x v8, t0
    vbrev.v v10, v8
    first v10, -32696
    vbrev8.v v10, v8
    first v10, 0x4880
    vrev8.v v10, v8
    first v10, 0x0112
    vclz.v v10, v8
    first v10, 3
    vctz.v v10, v8
    first v10, 0
    vcpop.v v10, v8
    first v10, 3
    vmv.v.i v8, 0
    vclz.v v10, v8
    first v10, 16
    vctz.v v10, v8
    first v10, 16

    vsetvli t0, zero, e8, m1, tu, mu
    vid.v v9
    li t0, 17
    vwsll.vx v10, v9, t0             /* Low log2(2*SEW) bits of the shift count. */
    vwsll.vi v8, v9, 9               /* Legal overlap with the high register only. */
    vsetivli zero, 1, e16, m2, tu, mu
    element v8, 8, 4096
    element v8, 15, 7680
    element v10, 15, 30

    vsetivli zero, 2, e64, m1, tu, mu
    vmv.v.i v0, 1
    vsetivli zero, 16, e16, m2, tu, mu
    vmv.v.i v10, -1
    vsetvli t0, zero, e8, m1, tu, mu
    vmv.v.i v8, 3
    vwsll.vi v10, v8, 5, v0.t
    vsetivli zero, 1, e16, m2, tu, mu
    first v10, 96
    element v10, 1, -1
    j pass

#elif defined(TEST_gather)
    vsetivli zero, 8, e32, m2, tu, mu
    vid.v v8
    vadd.vi v8, v8, 10
    vmv.v.i v16, -1
    vsetivli zero, 4, e32, m2, tu, mu
    vid.v v4
    vrsub.vi v4, v4, 7
    vrgather.vv v16, v8, v4
    first v16, 17
    element v16, 1, 16
    element v16, 3, 14
    element v16, 4, -1

    # Read a tail index from the second source register. A large XLEN
    # index whose low 32 bits are valid must still give zero.
    vrgather.vi v16, v8, 7
    element v16, 3, 17
    li t0, 0x100000001
    vrgather.vx v16, v8, t0
    element v16, 3, 0
    li t0, -1
    vrgather.vx v16, v8, t0
    first v16, 0

    # EI16 has EMUL=1 (v5) while the data has LMUL=2.
    # Lay out the four indices without depending on vector load support.
    vsetivli zero, 1, e64, m1, tu, mu
    li t0, 0x0004000800010007
    vmv.s.x v5, t0
    vsetivli zero, 4, e32, m2, tu, mu
    vmv.v.i v16, -1
    li t0, 13
    vmv.s.x v0, t0
    vrgatherei16.vv v16, v8, v5, v0.t
    first v16, 17
    element v16, 1, -1
    element v16, 2, 0
    element v16, 3, 14

    # The 5-bit immediate is unsigned.
    li t0, 32
    vsetvli zero, t0, e8, m2, tu, mu
    vid.v v8
    vsetivli zero, 2, e8, m2, tu, mu
    vrgather.vi v16, v8, 31
    first v16, 31
    element v16, 1, 31
    j pass

#elif defined(TEST_pack)
    vsetivli zero, 8, e32, m2, tu, mu
    vid.v v8
    vadd.vi v8, v8, 10
    vmv.v.i v16, -1
    li t0, 0xad
    vmv.s.x v3, t0
    vcompress.vm v16, v8, v3
    first v16, 10
    element v16, 1, 12
    element v16, 2, 13
    element v16, 3, 15
    element v16, 4, 17
    element v16, 5, -1
    element v16, 7, -1

    # Reverse the packing by generating indices and gathering under the
    # original predicate. Unselected lanes must keep their old values.
    viota.m v4, v3
    first v4, 0
    element v4, 1, 1
    element v4, 3, 2
    element v4, 7, 4
    vmv.s.x v0, t0
    vmv.v.i v20, -7
    vrgather.vv v20, v16, v4, v0.t
    first v20, 10
    element v20, 1, -7
    element v20, 5, 15
    element v20, 6, -7
    element v20, 7, 17

    # Masking iota suppresses both destination writes and count increments.
    li t0, 0x85
    vmv.s.x v0, t0
    vmv.v.i v4, -2
    viota.m v4, v3, v0.t
    first v4, 0
    element v4, 3, -2
    element v4, 7, 2

    vmv.s.x v3, zero
    vcompress.vm v20, v8, v3
    first v20, 10
    element v20, 7, 17
    vsetivli zero, 0, e32, m2, tu, mu
    vcompress.vm v20, v8, v0
    vsetivli zero, 8, e32, m2, tu, mu
    first v20, 10
    element v20, 7, 17
    j pass

#elif defined(TEST_fixed)
    vsetivli zero, 4, e8, m1, tu, mu
    csrwi vcsr, 0
    li t0, 127
    vmv.v.x v8, t0
    vmv.v.i v16, -7
    vmv.s.x v0, zero
    vsadd.vi v16, v8, 1, v0.t
    first v16, -7
    saturation 0
    li t0, 2
    vmv.s.x v0, t0
    vsadd.vi v16, v8, 1, v0.t
    first v16, -7
    element v16, 1, 127
    saturation 1
    vadd.vi v16, v8, 0
    saturation 1
    csrwi vxsat, 0
    saturation 0

    # The unsigned operation sign-extends its immediate before adding.
    vmv.v.i v8, 1
    vsaddu.vi v16, v8, -1
    first v16, -1
    saturation 1
    csrwi vxsat, 0
    li t0, 2
    vssubu.vx v16, v8, t0
    first v16, 0
    saturation 1
    csrwi vxsat, 0
    li t0, -128
    vmv.v.x v8, t0
    vmv.v.i v4, 1
    vssub.vv v16, v8, v4
    first v16, -128
    saturation 1

    # The average wraps, rather than saturating, when RNU rounds up.
    csrwi vcsr, 0
    li t0, 127
    vmv.v.x v8, t0
    li t0, -128
    vasub.vx v16, v8, t0
    first v16, -128
    saturation 0
    csrwi vxrm, 2
    vmv.v.i v8, 0
    vmv.v.i v4, 1
    vasubu.vv v16, v8, v4
    first v16, -1
    saturation 0

    # One tie across all four modes, plus a nonzero sticky bit and a
    # negative arithmetic shift. Neither scaling shift may set vxsat.
    vmv.v.i v8, 5
    csrwi vxrm, 0
    vssrl.vi v16, v8, 1
    first v16, 3
    csrwi vxrm, 1
    vssrl.vi v16, v8, 1
    first v16, 2
    li t0, 21
    vmv.v.x v4, t0
    vssrl.vi v16, v4, 3
    first v16, 3
    csrwi vxrm, 2
    vssrl.vi v16, v8, 1
    first v16, 2
    csrwi vxrm, 3
    vssrl.vi v16, v8, 1
    first v16, 3
    vmv.v.i v8, -5
    csrwi vxrm, 0
    vssra.vi v16, v8, 1
    first v16, -2
    csrwi vxrm, 2
    vssra.vi v16, v8, 1
    first v16, -3
    saturation 0

    # Fractional multiplying rounds a full signed product. A masked-off
    # lane would saturate for -128 * -128, but must leave vxsat unchanged.
    vmv.v.i v8, -3
    li t0, 64
    vsmul.vx v16, v8, t0
    first v16, -2
    csrwi vxrm, 0
    vsmul.vx v16, v8, t0
    first v16, -1
    li t0, -128
    vmv.v.x v8, t0
    vmv.s.x v0, zero
    vsmul.vv v16, v8, v8, v0.t
    first v16, -1
    saturation 0
    vsmul.vv v16, v8, v8
    first v16, 127
    saturation 1

    # SEW=64 exercises unsigned carry, a signed sum wider than XLEN,
    # and signed product bits above the low 64.
    vsetivli zero, 2, e64, m1, tu, mu
    csrwi vcsr, 0
    vmv.v.i v8, -1
    vaaddu.vv v16, v8, v8
    first v16, -1
    vsaddu.vi v16, v8, 1
    first v16, -1
    saturation 1
    csrwi vxsat, 0
    li t0, 0x7fffffffffffffff
    vmv.v.x v8, t0
    vaadd.vv v16, v8, v8
    first v16, 0x7fffffffffffffff
    vsadd.vi v16, v8, 1
    first v16, 0x7fffffffffffffff
    saturation 1
    csrwi vxsat, 0
    li t0, 0x8000000000000000
    vmv.v.x v8, t0
    li t0, 0x4000000000000000
    vsmul.vx v16, v8, t0
    first v16, 0xc000000000000000
    saturation 0
    vsmul.vv v16, v8, v8
    first v16, 0x7fffffffffffffff
    saturation 1

    csrwi vxsat, 0
    vsetivli zero, 0, e64, m1, tu, mu
    vsmul.vv v16, v8, v8
    saturation 0
    j pass

#elif defined(TEST_clip)
    vsetivli zero, 4, e64, m2, tu, mu
    li t0, 0xffffffff
    vmv.v.x v8, t0
    vsetivli zero, 4, e32, m1, tu, mu
    csrwi vcsr, 0
    vmv.v.i v4, 1
    vnclip.wv v16, v8, v4
    first v16, 0x7fffffff
    saturation 1
    # With RDN the rounded result fits exactly. The same wide input
    # is also legal when the narrow destination overlaps its low register.
    csrwi vcsr, 4
    vnclip.wi v8, v8, 1
    first v8, 0x7fffffff
    element v8, 3, 0x7fffffff
    saturation 0

    vsetivli zero, 4, e64, m2, tu, mu
    li t0, -4294967297
    vmv.v.x v8, t0
    vsetivli zero, 4, e32, m1, tu, mu
    csrwi vcsr, 0
    vnclip.wi v16, v8, 1
    first v16, -2147483648
    saturation 0
    csrwi vxrm, 2
    vnclip.wi v16, v8, 1
    first v16, -2147483648
    saturation 1
    csrwi vxsat, 0
    vnsra.wi v16, v8, 1
    first v16, 2147483647
    saturation 0

    vsetivli zero, 4, e64, m2, tu, mu
    li t0, 0x8000000000000000
    vmv.v.x v8, t0
    vsetivli zero, 4, e32, m1, tu, mu
    li t0, 127
    vnclipu.wx v16, v8, t0
    first v16, 1
    element v16, 3, 1
    vnsrl.wx v16, v8, t0
    first v16, 1
    saturation 0
    vmv.s.x v0, zero
    vnclipu.wi v16, v8, 0, v0.t
    saturation 0
    vnclipu.wi v16, v8, 0
    first v16, -1
    saturation 1
    j pass

#elif defined(TEST_widen)
    vsetivli zero, 1, e64, m1, tu, mu
    li t0, 0x01ff64fa
    vmv.s.x v8, t0
    li t0, 0x0201140a
    vmv.s.x v16, t0
    vsetivli zero, 4, e8, m1, tu, mu
    vwaddu.vv v20, v8, v16
    vsetivli zero, 4, e16, m2, tu, mu
    first v20, 260
    element v20, 1, 120
    element v20, 2, 256
    element v20, 3, 3
    vsetivli zero, 4, e8, m1, tu, mu
    vwadd.vv v20, v8, v16
    vsetivli zero, 4, e16, m2, tu, mu
    first v20, 4
    element v20, 1, 120
    element v20, 2, 0
    vsetivli zero, 4, e8, m1, tu, mu
    vwsubu.vv v20, v8, v16
    vsetivli zero, 4, e16, m2, tu, mu
    first v20, 240
    element v20, 3, -1

    # Signed input -128 in the 8-bit source and -1 from only the low
    # byte of the GPR. A .w operation can consume its own wide result.
    vsetivli zero, 4, e8, m1, tu, mu
    li t0, -128
    vmv.v.x v8, t0
    li t0, 0x8ff
    vwadd.vx v20, v8, t0
    vwsub.wx v20, v20, t0
    vwadd.wv v20, v20, v8
    vsetivli zero, 4, e16, m2, tu, mu
    first v20, -256
    element v20, 3, -256

    # The narrow source may alias the high register of the destination.
    # Exercise both physical registers in the result.
    vsetivli zero, 16, e8, m1, tu, mu
    vid.v v21
    li t0, 255
    vwaddu.vx v20, v21, t0
    vsetivli zero, 16, e16, m2, tu, mu
    first v20, 255
    element v20, 7, 262
    element v20, 8, 263
    element v20, 15, 270
    j pass

#elif defined(TEST_extend)
    vsetivli zero, 1, e64, m1, tu, mu
    li t0, 0x01ff7f80
    vmv.s.x v9, t0
    vsetivli zero, 4, e16, m1, tu, mu
    vzext.vf2 v16, v9
    first v16, 128
    element v16, 1, 127
    element v16, 2, 255
    vsext.vf2 v16, v9
    first v16, -128
    element v16, 2, -1

    # Fractional source EMUL under both vf4 and vf8. An unrelated mask
    # leaves the preexisting destination in its unselected lane.
    vsetivli zero, 4, e32, m2, tu, mu
    vmv.v.i v16, -7
    li t0, 5
    vmv.s.x v0, t0
    vsext.vf4 v16, v9, v0.t
    first v16, -128
    element v16, 1, -7
    element v16, 2, -1
    vsetivli zero, 4, e64, m4, tu, mu
    vzext.vf8 v16, v9
    first v16, 128
    element v16, 2, 255

    # In an m8 destination, a vf4 source may overlap the highest two
    # registers and remain live even after earlier lanes have written.
    li t0, 32
    vsetvli zero, t0, e8, m2, tu, mu
    vid.v v22
    li t0, -128
    vadd.vx v22, v22, t0
    li t0, 32
    vsetvli zero, t0, e32, m8, tu, mu
    vsext.vf4 v16, v22
    first v16, -128
    element v16, 16, -112
    element v16, 31, -97
    j pass

#elif defined(TEST_permute)
    vsetivli zero, 8, e8, m1, tu, mu
    vmv.v.i v20, -7
    vmv.v.i v8, 10
    vmv.v.i v16, -4
    vsetivli zero, 4, e8, m1, tu, mu
    li t0, 5
    vmv.s.x v0, t0
    vmerge.vvm v20, v8, v16, v0
    first v20, -4
    element v20, 1, 10
    element v20, 2, -4
    element v20, 3, 10
    element v20, 4, -7
    li t0, 255
    vmerge.vxm v20, v8, t0, v0
    first v20, -1
    element v20, 1, 10
    vmerge.vim v20, v8, -8, v0
    first v20, -8
    element v20, 1, 10

    # Full vs2 contains elements after VL. Slide1down inserts the
    # scalar at VL - 1 rather than loading a valid tail source.
    vsetivli zero, 16, e8, m1, tu, mu
    vid.v v8
    vmv.v.i v20, -7
    vsetivli zero, 6, e8, m1, tu, mu
    li t0, 55
    vslide1up.vx v20, v8, t0
    first v20, 55
    element v20, 1, 0
    element v20, 5, 4
    element v20, 6, -7
    li t0, 0x2a
    vmv.s.x v0, t0
    li t0, 99
    vslide1down.vx v20, v8, t0, v0.t
    first v20, 55
    element v20, 1, 2
    element v20, 2, 1
    element v20, 3, 4
    element v20, 4, 3
    element v20, 5, 99
    element v20, 6, -7
    vslide1down.vx v8, v8, t0
    first v8, 1
    element v8, 4, 5
    element v8, 5, 99

    vsetivli zero, 8, e32, m2, tu, mu
    vid.v v8
    vslide1up.vx v20, v8, t0
    first v20, 99
    element v20, 4, 3
    element v20, 7, 6
    vslide1down.vx v20, v8, t0
    element v20, 3, 4
    element v20, 7, 99

    vsetivli zero, 0, e32, m2, tu, mu
    vslide1up.vx v20, v8, zero
    vsetivli zero, 8, e32, m2, tu, mu
    first v20, 1
    element v20, 7, 99
    j pass

#elif defined(TEST_carry)
    vsetivli zero, 1, e64, m1, tu, mu
    li t0, 0x070101800000ffff
    vmv.s.x v8, t0
    li t0, 0x0701028000010001
    vmv.s.x v16, t0
    vsetivli zero, 8, e8, m1, tu, mu

    # Carry bits from the low words become input to independent high
    # words. Both mask states must write a result, including zeros in v0.
    vmadc.vv v0, v8, v16
    first v0, 0x11
    vmv.v.i v4, 10
    li t0, 20
    vmv.v.x v5, t0
    vmv.v.i v12, -7
    vadc.vvm v12, v4, v5, v0
    first v12, 31
    element v12, 1, 30
    element v12, 4, 31
    element v12, 7, 30

    # vmadc can read and write v0 in the same instruction.
    li t0, 0xa
    vmv.s.x v0, t0
    vmadc.vvm v0, v8, v16, v0
    first v0, 0x13
    vadc.vim v12, v4, -1, v0
    first v12, 10
    element v12, 2, 9
    element v12, 4, 10

    vmsbc.vv v0, v8, v16
    first v0, 0x24
    vmv.v.i v5, 3
    vsbc.vvm v12, v4, v5, v0
    first v12, 7
    element v12, 2, 6
    element v12, 5, 6
    element v12, 7, 7
    li t0, 0xc8
    vmv.s.x v0, t0
    vmsbc.vvm v0, v8, v16, v0
    first v0, -20             /* 0xec */

    # Check the carry beyond XLEN, and the extreme borrow case
    # 0 - UINT64_MAX - 1, whose low word is zero.
    vsetivli zero, 2, e64, m1, tu, mu
    li t0, 1
    vmv.s.x v0, t0
    vmv.v.i v8, -1
    vmadc.vxm v9, v8, zero, v0
    vmv.x.s t5, v9
    andi t5, t5, 3
    check t5, 1
    vadc.vxm v12, v8, zero, v0
    first v12, 0
    element v12, 1, -1
    vmv.v.i v8, 0
    li t0, -1
    vmsbc.vxm v9, v8, t0, v0
    vmv.x.s t5, v9
    andi t5, t5, 3
    check t5, 3
    vsbc.vxm v12, v8, t0, v0
    first v12, 0
    element v12, 1, 1
    j pass

#elif defined(TEST_prefix)
    # Mask sources/destinations are single registers, independent of LMUL.
    vsetivli zero, 8, e8, m2, tu, mu
    li t0, 0x24
    vmv.s.x v3, t0
    vmsbf.m v5, v3
    first v5, 3
    vmsif.m v5, v3
    first v5, 7
    vmsof.m v5, v3
    first v5, 4

    # Source bit 2 is excluded by v0, so the first active bit is bit 5.
    # Under mask-undisturbed policy, bits 2, 4 and 7 stay set in the output.
    li t0, 0x6b
    vmv.s.x v0, t0
    li t0, 0x94
    vmv.s.x v5, t0
    vmsbf.m v5, v3, v0.t
    first v5, -97             /* 0x9f */
    vmsif.m v5, v3, v0.t
    first v5, -65             /* 0xbf */
    vmsof.m v5, v3, v0.t
    first v5, -76             /* 0xb4 */

    vmv.s.x v3, zero
    vmsbf.m v5, v3
    first v5, -1
    vmsif.m v5, v3
    first v5, -1
    vmsof.m v5, v3
    first v5, 0
    li t0, 0x5a
    vmv.s.x v5, t0
    vsetivli zero, 0, e8, m2, tu, mu
    vmsbf.m v5, v3
    vsetivli zero, 8, e8, m2, tu, mu
    first v5, 0x5a
    j pass

#elif defined(TEST_whole_copy)
    vsetvli t0, zero, e8, m8, tu, mu
    vid.v v8
    vmv.v.i v16, -1
    vsetivli zero, 0, e32, mf2, tu, mu
    csrr s4, vtype
    vmv8r.v v16, v8
    csrr t0, vtype
    bne t0, s4, fail
    csrr t0, vl
    check t0, 0
    vsetvli t0, zero, e8, m8, tu, mu
    first v16, 0
    element v16, 15, 15
    element v16, 16, 16
    element v16, 127, 127
    vmv8r.v v16, v16
    element v16, 127, 127

    vsetivli zero, 1, e64, m1, ta, ma
    vmv4r.v v16, v12
    vmv2r.v v20, v10
    vmv1r.v v22, v15
    vsetvli t0, zero, e8, m4, tu, mu
    first v16, 64
    element v16, 63, 127
    vsetvli t0, zero, e8, m2, tu, mu
    first v20, 32
    element v20, 31, 63
    vsetvli t0, zero, e8, m1, tu, mu
    first v22, 112
    element v22, 15, 127
    j pass

#elif defined(TEST_whole_end)
    # This implementation accepts this vstart, which is within the
    # current m2 VLMAX but at the effective end of the one-register move.
    vsetvli t0, zero, e8, m2, tu, mu
    vid.v v8
    vmv.v.i v16, -1
    csrwi vstart, 16
    vmv1r.v v16, v8
    csrr t0, vstart
    check t0, 0
    first v16, -1
    element v16, 15, -1
    element v16, 16, -1
    element v16, 31, -1
    j pass

#elif defined(TEST_traps)
    vsetivli zero, 4, e8, m1, tu, mu
    illegal copy_bad_dest, after_copy_bad_dest
copy_bad_dest:
    .insn r 0x57, 3, 0x4f, x17, x1, x8 /* vmv2r: vd must be even */
    j fail
after_copy_bad_dest:
    illegal copy_bad_source, after_copy_bad_source
copy_bad_source:
    .insn r 0x57, 3, 0x4f, x16, x3, x9 /* vmv4r: vs2 must be a multiple of four */
    j fail
after_copy_bad_source:
    illegal copy_bad_size, after_copy_bad_size
copy_bad_size:
    .insn r 0x57, 3, 0x4f, x16, x2, x8 /* group of three registers is reserved */
    j fail
after_copy_bad_size:
    illegal copy_masked, after_copy_masked
copy_masked:
    .insn r 0x57, 3, 0x4e, x16, x0, x8 /* vm=0 is reserved */
    j fail
after_copy_masked:
    li t0, 0x100
    li t1, 4
    vsetvl zero, t1, t0
    illegal copy_vill, after_copy_vill
copy_vill:
    vmv1r.v v16, v8
    j fail
after_copy_vill:
    vsetivli zero, 4, e8, m2, tu, mu
    illegal carry_bad_vm, after_carry_bad_vm
carry_bad_vm:
    .insn r 0x57, 0, 0x21, x12, x4, x8 /* vadc with vm=1 */
    j fail
after_carry_bad_vm:
    illegal carry_bad_dest, after_carry_bad_dest
carry_bad_dest:
    .insn r 0x57, 0, 0x20, x0, x4, x8 /* vadc overwrites its carry register */
    j fail
after_carry_bad_dest:
    illegal carry_bad_overlap, after_carry_bad_overlap
carry_bad_overlap:
    .insn r 0x57, 0, 0x23, x9, x4, x8 /* mask destination in high half of source */
    j fail
after_carry_bad_overlap:
    illegal prefix_alias, after_prefix_alias
prefix_alias:
    .insn r 0x57, 2, 0x29, x5, x2, x5 /* vmsof uses the same source and destination */
    j fail
after_prefix_alias:
    illegal prefix_bad_dest, after_prefix_bad_dest
prefix_bad_dest:
    .insn r 0x57, 2, 0x28, x0, x1, x5 /* masked vmsbf cannot overwrite v0 */
    j fail
after_prefix_bad_dest:
    csrwi vstart, 1
    illegal prefix_vstart, after_prefix_vstart
prefix_vstart:
    vmsif.m v5, v3
    j fail
after_prefix_vstart:
    csrwi vstart, 0
    vsetivli zero, 4, e8, m1, tu, mu
    illegal slide1up_overlap, after_slide1up_overlap
slide1up_overlap:
    .insn r 0x57, 6, 0x1d, x8, x4, x8 /* vslide1up.vx aliases vs2 */
    j fail
after_slide1up_overlap:
    illegal merge_writes_mask, after_merge_writes_mask
merge_writes_mask:
    .insn r 0x57, 0, 0x2e, x0, x4, x8 /* vmerge writes the same v0 used as mask */
    j fail
after_merge_writes_mask:
    illegal wide_low_overlap, after_wide_low_overlap
wide_low_overlap:
    .insn r 0x57, 2, 0x61, x8, x4, x8 /* narrow v8 overlaps the low half of wide vd */
    j fail
after_wide_low_overlap:
    illegal wide_mixed_src, after_wide_mixed_src
wide_mixed_src:
    .insn r 0x57, 2, 0x69, x16, x9, x8 /* wide v8-v9 overlaps the narrow second input */
    j fail
after_wide_mixed_src:
    illegal wide_input_align, after_wide_input_align
wide_input_align:
    .insn r 0x57, 2, 0x69, x16, x4, x9 /* an already-wide input must name an even register */
    j fail
after_wide_input_align:
    vsetivli zero, 4, e32, m8, tu, mu
    illegal ext_nonhighest, after_ext_nonhighest
ext_nonhighest:
    .insn r 0x57, 2, 0x25, x16, x5, x20 /* vf4 aliases the middle rather than the high registers */
    j fail
after_ext_nonhighest:
    vsetivli zero, 4, e16, m1, tu, mu
    illegal ext_below_min, after_ext_below_min
ext_below_min:
    vzext.vf4 v16, v8 /* would read 4-bit lanes */
    j fail
after_ext_below_min:
    vsetivli zero, 4, e32, m1, tu, mu
    illegal clip_high_overlap, after_clip_high_overlap
clip_high_overlap:
    .insn r 0x57, 3, 0x5f, x9, x1, x8 /* vnclip.wi in the high half of the source */
    j fail
after_clip_high_overlap:
    illegal clip_mixed_source, after_clip_mixed_source
clip_mixed_source:
    .insn r 0x57, 0, 0x5f, x16, x9, x8 /* v9 is a shift count and part of the wide source */
    j fail
after_clip_mixed_source:
    vsetivli zero, 1, e64, m1, tu, mu
    illegal clip_source_e128, after_clip_source_e128
clip_source_e128:
    vnclipu.wi v16, v8, 1
    j fail
after_clip_source_e128:
    vsetivli zero, 4, e32, m2, tu, mu
    illegal compress_dest_overlap, after_compress_dest_overlap
compress_dest_overlap:
    .insn r 0x57, 2, 0x2f, x8, x3, x8  /* vcompress.vm v8,v8,v3 */
    j fail
after_compress_dest_overlap:
    illegal compress_mask_overlap, after_compress_mask_overlap
compress_mask_overlap:
    .insn r 0x57, 2, 0x2f, x16, x17, x8 /* mask v17 inside destination group */
    j fail
after_compress_mask_overlap:
    illegal compress_masked, after_compress_masked
compress_masked:
    .insn r 0x57, 2, 0x2e, x16, x3, x8  /* vcompress with vm=0 is reserved */
    j fail
after_compress_masked:
    csrwi vstart, 1
    illegal compress_vstart, after_compress_vstart
compress_vstart:
    vcompress.vm v16, v8, v3
    j fail
after_compress_vstart:
    csrwi vstart, 0
    illegal gather_dest_overlap, after_gather_dest_overlap
gather_dest_overlap:
    .insn r 0x57, 0, 0x19, x8, x4, x8  /* vrgather.vv v8,v8,v4 */
    j fail
after_gather_dest_overlap:
    illegal gather_index_overlap, after_gather_index_overlap
gather_index_overlap:
    .insn r 0x57, 0, 0x1d, x16, x9, x8 /* EI16 v9 overlaps e32 data v8-v9 */
    j fail
after_gather_index_overlap:
    vsetivli zero, 4, e8, m8, tu, mu
    illegal gather_emul_overflow, after_gather_emul_overflow
gather_emul_overflow:
    .insn r 0x57, 0, 0x1d, x24, x16, x8 /* e8,m8 with EI16 requires EMUL=16 */
    j fail
after_gather_emul_overflow:
    vsetivli zero, 4, e32, m1, tu, mu
    vmv.v.i v8, 9
    vmv.v.i v0, -1
    illegal masked_v0, after_masked_v0
masked_v0:
    .insn r 0x57, 3, 0, x0, x1, x8  /* vadd.vi v0,v8,1,v0.t, assembler rejects it. */
    j fail
after_masked_v0:
    first v0, -1

    vsetvli t0, zero, e8, m2, tu, mu
    illegal vd_align, after_vd_align
vd_align:
    vadd.vi v9, v8, 1
    j fail
after_vd_align:
    illegal vs2_align, after_vs2_align
vs2_align:
    vadd.vi v8, v9, 1
    j fail
after_vs2_align:
    illegal vs1_align, after_vs1_align
vs1_align:
    vadd.vv v8, v8, v9
    j fail
after_vs1_align:

    vsetvli t0, zero, e8, m1, tu, mu
    illegal widen_overlap, after_overlap
widen_overlap:
    .insn r 0x57, 3, 0x6b, x8, x3, x8 /* vwsll.vi v8,v8,3, low overlap. */
    j fail
after_overlap:
    vsetvli t0, zero, e64, m1, tu, mu
    illegal widen_elen, after_elen
widen_elen:
    vwsll.vi v8, v16, 3
    j fail
after_elen:
    vsetvli t0, zero, e8, m8, tu, mu
    illegal widen_group, after_widen_group
widen_group:
    vwsll.vi v8, v16, 3
    j fail
after_widen_group:

    li t0, 0x100
    vsetvl t1, zero, t0
    illegal vill_add, after_vill
vill_add:
    vadd.vi v8, v8, 1
    j fail
after_vill:
    vsetivli zero, 4, e32, m1, tu, mu
    first v8, 9

    li t0, 0x600
    csrc mstatus, t0
    illegal vs_off, after_vs_off
vs_off:
    vadd.vi v8, v8, 1
    j fail
after_vs_off:
    li t0, 0x200
    csrs mstatus, t0
    first v8, 9
    j pass
#endif

.balign 4
trap:
#if defined(TEST_traps)
    csrr t0, mcause
    check t0, 2
    csrr t0, mepc
    bne t0, s0, fail
    csrr t0, mtval
    bne t0, s2, fail
    csrw mepc, s1
    mret
#elif defined(TEST_interrupt)
    csrr t0, mcause
    check t0, ((1 << 63) | 7)
    csrr t0, mepc
    bne t0, s0, fail                 /* Interrupt belongs to the following PC. */
    li t0, -1
    sd t0, 0(s5)
    csrr t0, vstart
    check t0, 0
    /* The handler must see the last lane, not a partly written result. */
    vsetivli zero, 1, e8, m1, tu, mu
    element v23, 15, -128
    li s4, 1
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

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
.balign 8
.globl fromhost
fromhost: .dword 0
