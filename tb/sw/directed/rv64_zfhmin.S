/* Observe the same half load with and without Zfhmin; never enable full Zfh. */
.option norvc
.option norelax

.macro expect reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro expect_illegal here, after
    la s10, \here
    la s11, \after
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    li s10, 0
    li s0, (3 << 13)
    csrs mstatus, s0
    la s1, samples

#if EXPECT_ZFHMIN
    /* Store in binary16, compute in binary32, return to binary16. */
    flh f0, 2(s1)
    flh f1, 4(s1)
    fcvt.s.h f2, f0
    fcvt.s.h f3, f1
    fadd.s f2, f2, f3
    fcvt.h.s f2, f2, rne
    fsh f2, 6(s1)
    ld t0, 0(s1)
    expect t0, 0x438040803e005aa5    /* 1.5 + 2.25 = 3.75; other lanes unchanged */
    fmv.x.d t0, f2
    expect t0, 0xffffffffffff4380    /* boxed into a 64-bit FPR */

    /* Raw moves/store preserve bits (even a signalling NaN payload). */
    li t0, 0xfc01
    fmv.h.x f0, t0
    fmv.x.h t1, f0
    expect t1, -1023
    fsh f0, 6(s1)
    lhu t1, 6(s1)
    expect t1, 0xfc01

    /* Computational conversion quiets a signalling NaN and raises NV. */
    csrwi fflags, 0
    fcvt.d.h f1, f0
    fmv.x.d t1, f1
    expect t1, 0x7ff8000000000000
    csrr t0, fflags
    expect t0, 16
    /* An unboxed source is a canonical quiet NaN, not that same sNaN. */
    li t0, 0xfc01
    fmv.d.x f0, t0
    csrwi fflags, 0
    fcvt.s.h f1, f0
    fmv.x.w t1, f1
    expect t1, 0x7fc00000
    csrr t0, fflags
    expect t0, 0

    /* Just above the halfway point: direct D -> H, not D -> S -> H. */
    li t0, 0x3ff0020008000000
    fmv.d.x f0, t0
    csrwi fflags, 0
    fcvt.h.d f1, f0, rne
    fmv.x.h t1, f1
    expect t1, 0x3c01
    csrr t0, fflags
    expect t0, 1
    fcvt.s.d f2, f0, rne
    fcvt.h.s f2, f2, rne
    fmv.x.h t1, f2
    expect t1, 0x3c00

    /* 2^-25 ties between zero and the least binary16 subnormal. */
    li t0, 0x33000000
    fmv.w.x f0, t0
    csrwi fflags, 0
    fcvt.h.s f1, f0, rne
    fmv.x.h t1, f1
    expect t1, 0
    csrr t0, fflags
    expect t0, 3
    csrwi fflags, 0
    csrwi frm, 3
    fcvt.h.s f1, f0, dyn
    fmv.x.h t1, f1
    expect t1, 1
    csrr t0, fflags
    expect t0, 3
    csrwi frm, 0

    expect_illegal full_zfh_only, fs_guard
full_zfh_only:
    .word 0x042080d3  /* fadd.h f1, f1, f2 */
    j fail
fs_guard:
    csrc mstatus, s0
    expect_illegal fp_off, pass
fp_off:
    flh f0, 2(s1)
    j fail
#else
    expect_illegal half_not_supported, pass
half_not_supported:
    flh f0, 2(s1)
    j fail
#endif

.balign 4
trap:
    beqz s10, fail
    csrr t0, mepc
    bne t0, s10, fail
    csrr t0, mcause
    expect t0, 2
    lwu t1, 0(s10)
    csrr t0, mtval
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
samples: .dword 0x000040803e005aa5

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
