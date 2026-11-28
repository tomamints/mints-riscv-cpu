/* Runnable before/after checks for opt-in scalar extensions and base hints. */
.option norvc
.option norelax

.macro expect reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro expect_flags value
    csrr t4, fflags
    expect t4, \value
.endm

.macro illegal_at here, next
    la s10, \here
    la s11, \next
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    li s10, 0

#if defined(TEST_zfa)
    li s0, 0x6000
    csrs mstatus, s0
#if EXPECT_ZFA
    /* 0.625 loaded directly, with no literal in RAM or integer staging. */
    fli.s f0, 0.625
    fmv.x.d t0, f0
    expect t0, 0xffffffff3f200000
    csrwi fflags, 0
    fround.s f1, f0, rne
    fmv.x.w t0, f1
    expect t0, 0x3f800000   /* 1.0 still in an FPR */
    expect_flags 0
    froundnx.s f1, f0, rne
    fmv.x.w t0, f1
    expect t0, 0x3f800000
    expect_flags 1

    /* A quiet comparison returns false without raising invalid. */
    csrwi fflags, 0
    fli.d f1, nan
    fli.d f2, 1.0
    fltq.d t0, f1, f2
    expect t0, 0
    expect_flags 0
    flt.d t0, f1, f2
    expect t0, 0
    expect_flags 16
    csrwi fflags, 0
    fminm.d f3, f1, f2
    fmv.x.d t0, f3
    expect t0, 0x7ff8000000000000
    fmin.d f3, f1, f2
    fmv.x.d t0, f3
    expect t0, 0x3ff0000000000000
    expect_flags 0

    /* Truncate 2^32 + 3.75 and keep the low word instead of saturating. */
    li t0, 0x41f00000003c0000
    fmv.d.x f0, t0
    fcvtmod.w.d t1, f0, rtz
    expect t1, 3
    expect_flags 16   /* Same invalid flag as FCVT.W.D for out-of-range input. */
    fcvt.w.d t1, f0, rtz
    expect t1, 0x7fffffff

    illegal_at modular_with_rne, pass
modular_with_rne:
    .word 0xc2800353  /* FCVTMOD.W.D x6, f0 with reserved rm=RNE */
    j fail
#else
    illegal_at fli_off, pass
fli_off:
    fli.s f0, 0.625
    j fail
#endif

#elif defined(TEST_mop)
#if EXPECT_MOP
    li ra, 42
    .2byte 0x6081     /* C.MOP.1 */
    expect ra, 42    /* This previously decoded as LUI x1,0. */
    li t0, 63
    li t1, 19
    csrr s0, mstatus
    .word 0xcdf342f3  /* MOP.R.31 t0, t1 */
    expect t0, 0
    expect t1, 19
    .word 0xce62c373  /* MOP.RR.7 t1, t0, t1 */
    expect t1, 0
    csrr t0, mstatus
    bne t0, s0, fail

    illegal_at other_compressed, illegal_system_check
other_compressed:
    .2byte 0x6201    /* C.LUI x4 with zero immediate is reserved, not C.MOP. */
    j fail
illegal_system_check:
    illegal_at other_system, pass
other_system:
    .word 0x80004073 /* Outside the MOP.R and MOP.RR masks. */
    j fail
#else
    illegal_at mop_off, compressed_mop_check
mop_off:
    .word 0xcdf342f3  /* MOP.R.31 t0, t1 */
    j fail
compressed_mop_check:
    illegal_at compressed_mop_off, pass
compressed_mop_off:
    .2byte 0x6081     /* C.MOP.1 */
    j fail
#endif

#elif defined(TEST_hints)
    la s1, scratch
    li t0, 42
    sd t0, 0(s1)
    ntl.all
    ld t1, 0(s1)
    expect t1, 42
    .option push
    .option rvc
    c.ntl.p1
    .option pop
    ld t1, 0(s1)
    expect t1, 42
    pause
    li t2, -1  /* An ignored prefetch hint must make no access that traps. */
    prefetch.i 0(t2)
    prefetch.r 0(t2)
    prefetch.w 0(t2)
    ld t1, 0(s1)
    expect t1, 42
    j pass
#endif

.balign 4
trap:
    beqz s10, fail
    csrr t0, mepc
    bne t0, s10, fail
    csrr t0, mcause
    expect t0, 2
    lhu t1, 0(s10)
    andi t0, t1, 3
    li t2, 3
    bne t0, t2, 1f
    lhu t2, 2(s10)
    slli t2, t2, 16
    or t1, t1, t2
1:  csrr t0, mtval
    bne t0, t1, fail
    li s10, 0
    csrw mepc, s11
    mret

fail:
    li a0, 3
    j report
pass:
    li a0, 1
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.balign 8
scratch: .dword 0

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
