/* Directed tests for the opt-in scalar FP state, bit moves and memory ops. */
.option norvc
.option norelax

.macro expect_illegal fault, resume
    la s10, \fault
    la s11, \resume
.endm

/* A clean integer register is enough to inspect both FS and the SD summary. */
.macro check_status csr, fs, sd
    csrr t3, \csr
    srli t4, t3, 13
    andi t4, t4, 3
    li t5, \fs
    bne t4, t5, fail
    srli t4, t3, 63
    li t5, \sd
    bne t4, t5, fail
.endm

.section .text.init,"ax"
.globl _start
_start:
    li s10, 0
    la t0, trap
    csrw mtvec, t0
    csrw medeleg, zero

#if defined(TEST_fp_csrs)
    check_status mstatus, 0, 0
    check_status sstatus, 0, 0
    li s0, 9
    expect_illegal off_read, after_off_read
off_read:
    csrr s0, fcsr
    j fail
after_off_read:
    li t0, 9
    bne s0, t0, fail

    expect_illegal off_write, after_off_write
off_write:
    csrwi fflags, 31
    j fail
after_off_write:
    li t0, 0x2000
    csrs mstatus, t0
    check_status mstatus, 1, 0
    csrr t0, fcsr
    bnez t0, fail
    check_status mstatus, 1, 0

    /* Only frm[2:0] and fflags[4:0] are writable. */
    li t0, 0x103
    csrw frm, t0
    check_status mstatus, 3, 1
    check_status sstatus, 3, 1
    li t0, 0x112
    csrw fflags, t0
    csrsi fflags, 4
    csrci fflags, 2
    csrr t0, fcsr
    li t1, 0x74
    bne t0, t1, fail

    li t0, 0x139
    csrw fcsr, t0
    csrr t0, frm
    li t1, 1
    bne t0, t1, fail
    csrr t0, fflags
    li t1, 0x19
    bne t0, t1, fail
    csrr t0, fcsr
    li t1, 0x39
    bne t0, t1, fail

    /* Shared FS fields and read-only SD in the two CSR views. */
    li t0, 0x6000
    csrc sstatus, t0
    check_status mstatus, 0, 0
    li t0, 0x8000000000004000
    csrs sstatus, t0
    check_status mstatus, 2, 0
    check_status sstatus, 2, 0
    csrr t0, fcsr
    li t1, 0x39
    bne t0, t1, fail
    check_status sstatus, 2, 0
    j pass

#elif defined(TEST_fp_moves)
    li t0, 0x2000
    csrs mstatus, t0
    li t0, 0x1122334481234566
    addi t0, t0, 1
    fmv.d.x f0, t0
    fmv.x.d t1, f0
    addi t2, t1, 1
    li s0, 0x1122334481234568
    bne t2, s0, fail
    check_status mstatus, 3, 1

    /* A word moved into a 64-bit FPR is NaN boxed. Moving it back to
       an integer register sign-extends, independently of the upper bits. */
    fmv.w.x f31, t0
    fmv.x.d t1, f31
    li s0, 0xffffffff81234567
    bne t1, s0, fail
    fmv.x.w t1, f0
    bne t1, s0, fail

    li t1, 0x2000
    csrc mstatus, t1
    fmv.x.d zero, f31
    check_status mstatus, 2, 0
    li t0, 0x6000
    csrc mstatus, t0
    expect_illegal off_move_write, after_off_move_write
off_move_write:
    fmv.d.x f31, zero
    j fail
after_off_move_write:
    li s1, 7
    expect_illegal off_move_read, after_off_move_read
off_move_read:
    fmv.x.d s1, f31
    j fail
after_off_move_read:
    li t0, 7
    bne s1, t0, fail
    check_status mstatus, 0, 0
    li t0, 0x4000
    csrs mstatus, t0
    fmv.x.d t1, f31
    bne t1, s0, fail
    check_status mstatus, 2, 0
    j pass

#elif defined(TEST_fp_memory)
    li t0, 0x2000
    csrs mstatus, t0
    la s2, scratch
    li s0, 0xfedcba9881234567
    sd s0, 0(s2)
    fld f0, 0(s2)
    fmv.x.d t1, f0
    bne t1, s0, fail
    check_status mstatus, 3, 1

    fsd f0, 8(s2)
    ld t1, 8(s2)
    bne t1, s0, fail
    li t0, 0x2000
    csrc mstatus, t0
    fsw f0, 12(s2)
    ld t1, 8(s2)
    li s1, 0x8123456781234567
    bne t1, s1, fail
    check_status mstatus, 2, 0

    flw f31, 12(s2)
    fmv.x.d t1, f31
    li s3, 0xffffffff81234567
    bne t1, s3, fail
    check_status mstatus, 3, 1
    li t0, 0x6000
    csrc mstatus, t0

    expect_illegal off_store, after_off_store
off_store:
    fsd f31, 8(s2)
    j fail
after_off_store:
    ld t1, 8(s2)
    bne t1, s1, fail
    expect_illegal off_load, after_off_load
off_load:
    fld f31, 0(s2)
    j fail
after_off_load:
    check_status sstatus, 0, 0
    li t0, 0x4000
    csrs sstatus, t0
    fmv.x.d t1, f31
    bne t1, s3, fail
    check_status mstatus, 2, 0
    j pass

#elif defined(TEST_fp_load_fault)
    li t0, 0x2000
    csrs mstatus, t0
    la s2, scratch
    li s0, 0x123456789abcdef0
    li s1, 0x3141592653589793
    sd s1, 0(s2)
    sd s1, 8(s2)
    fmv.d.x f12, s0
    li t0, 0x2000
    csrc mstatus, t0

    /* Lock one 8-byte NAPOT region with no access, and the next with
       read-only access, to exercise the ordinary privilege checks. */
    srli t0, s2, 2
    csrw pmpaddr0, t0
    addi t0, t0, 2
    csrw pmpaddr1, t0
    li t0, 0x9998
    csrw pmpcfg0, t0
    sfence.vma
    li s8, 5
    mv s9, s2
    la s10, denied_load
    la s11, after_denied_load
denied_load:
    fld f12, 0(s2)
    j fail
after_denied_load:
    fmv.x.d t1, f12
    bne t1, s0, fail
    check_status sstatus, 2, 0

    li s8, 7
    addi s9, s2, 8
    la s10, denied_store
    la s11, after_denied_store
denied_store:
    fsd f12, 8(s2)
    j fail
after_denied_store:
    ld t1, 8(s2)
    bne t1, s1, fail
    check_status mstatus, 2, 0
    j pass

#elif defined(TEST_fp_supervisor)
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 0x1f
    csrw pmpcfg0, t0
    li t0, 0x1800
    csrc mstatus, t0
    li t0, 0x800
    csrs mstatus, t0
    la t0, supervisor
    csrw mepc, t0
    mret
supervisor:
    li t0, 0x2000
    csrs sstatus, t0
    check_status sstatus, 1, 0
    li t0, 0x123456789abcdef0
    fmv.d.x f4, t0
    fmv.x.d t1, f4
    bne t0, t1, fail
    check_status sstatus, 3, 1
    csrwi fflags, 5
    csrr t0, fcsr
    li t1, 5
    bne t0, t1, fail
    li t0, 0x6000
    csrc sstatus, t0
    expect_illegal supervisor_off, pass
supervisor_off:
    csrr t0, fflags
    j fail

#elif defined(TEST_fp_scope)
    csrr t0, misa
    andi t0, t0, 0x28
    bnez t0, fail
    li t0, 0x2000
    csrs mstatus, t0
    check_status mstatus, 1, 0
    expect_illegal unsupported_arithmetic, pass
unsupported_arithmetic:
    fadd.s f0, f0, f0
    j fail

#elif defined(TEST_fp_arith_control)
    expect_illegal arith_off, after_arith_off
arith_off:
    fadd.s f3, f1, f2, rne
    j fail
after_arith_off:
    check_status mstatus, 0, 0
#if EXPECT_FP_ADVERTISED
    /* The discovery bits are fixed even if an M-mode CSR write tries to clear them. */
    li t1, 0x28
    csrc misa, t1
    csrr t0, misa
    andi t0, t0, 0x28
    bne t0, t1, fail
#else
    csrr t0, misa
    andi t0, t0, 0x28          /* F/D must not be advertised. */
    bnez t0, fail
#endif
    li t0, 0x2000
    csrs mstatus, t0
    li t0, 0x3f800000
    fmv.w.x f1, t0            /* 1.0 */
    li t0, 0x33800000
    fmv.w.x f2, t0            /* 2^-24, half a ULP at 1.0 */
    csrwi fflags, 0
    li t0, 0x2000
    csrc mstatus, t0          /* Dirty -> Clean. */
    check_status mstatus, 2, 0
    fadd.s f3, f1, f2, rmm
    check_status mstatus, 3, 1
    fmv.x.d t0, f3
    li t1, 0xffffffff3f800001
    bne t0, t1, fail
    csrr t0, fflags
    li t1, 1                  /* NX */
    bne t0, t1, fail
    li t0, 0x7f800001
    fmv.w.x f2, t0            /* sNaN */
    fsub.s f3, f1, f2, rne
    fmv.x.d t0, f3
    li t1, 0xffffffff7fc00000
    bne t0, t1, fail
    csrr t0, fflags
    li t1, 17                 /* NV plus the earlier NX */
    bne t0, t1, fail

    /* Trapped operations must not update the destination, flags or FS. */
    fmv.d.x f3, zero
    csrwi fflags, 8
    csrwi frm, 6
    li t0, 0x2000
    csrc mstatus, t0
    expect_illegal bad_static_rm, after_bad_static_rm
bad_static_rm:
    .word 0x0020d1d3          /* fadd.s f3, f1, f2 with rm=5 */
    j fail
after_bad_static_rm:
    expect_illegal bad_dynamic_rm, after_bad_dynamic_rm
bad_dynamic_rm:
    fadd.s f3, f1, f2, dyn
    j fail
after_bad_dynamic_rm:
    expect_illegal unsupported_arith, after_unsupported_arith
unsupported_arith:
    .word 0x402081d3          /* Half-precision source is not implemented. */
    j fail
after_unsupported_arith:
    check_status mstatus, 2, 0
    fmv.x.d t0, f3
    bnez t0, fail
    csrr t0, fflags
    li t1, 8
    bne t0, t1, fail

    /* Exercise LSU -> FPU -> LSU with no intervening instructions. */
    la t0, arith_inputs
    fld f1, 0(t0)
    fld f2, 8(t0)
    fadd.d f1, f1, f2, rne
    fsd f1, 16(t0)
    ld t1, 16(t0)
    li t2, 0x4008000000000000  /* 1.0 + 2.0 = 3.0 */
    bne t1, t2, fail
    j pass

#elif defined(TEST_fp_fused)
    li t0, 0x2000
    csrs mstatus, t0
    li t0, 0x3f800001
    fmv.w.x f1, t0            /* 1 + 2^-23 */
    li t0, 0x3f7ffffe
    fmv.w.x f2, t0            /* 1 - 2^-23 */
    li t0, 0xbf800000
    fmv.w.x f3, t0            /* -1 */

    csrwi fflags, 0
    fmul.s f4, f1, f2, rne
    fadd.s f4, f4, f3, rne    /* rounded product is 1 */
    fmv.x.d t0, f4
    li t1, 0xffffffff00000000
    bne t0, t1, fail
    csrr t0, fflags
    li t1, 1                  /* the multiply was inexact */
    bne t0, t1, fail

    csrwi fflags, 0
    fmadd.s f4, f1, f2, f3, rne
    fmv.x.d t0, f4
    li t1, 0xffffffffa8800000  /* exact result is -2^-46 */
    bne t0, t1, fail
    csrr t0, fflags
    bnez t0, fail

    /* The third source must see the previous instruction's FP write. */
    fmv.w.x f1, zero
    fmadd.s f4, f1, f2, f4, rne
    fmv.x.d t0, f4
    bne t0, t1, fail

    /* infinity * zero is invalid even with a quiet NaN addend. */
    li t0, 0x7f800000
    fmv.w.x f2, t0
    li t0, 0x7fc00042
    fmv.w.x f3, t0
    fmadd.s f4, f1, f2, f3, rne
    fmv.x.d t0, f4
    li t1, 0xffffffff7fc00000
    bne t0, t1, fail
    csrr t0, fflags
    li t1, 16
    bne t0, t1, fail
    j pass

#elif defined(TEST_fp_convert)
    li t0, 0x2000
    csrs mstatus, t0
    csrwi fflags, 0
    li t0, 0x41e0000000000000 /* 2^31, valid as an unsigned word */
    fmv.d.x f1, t0
    fcvt.wu.d t2, f1, rne
    li t1, 0xffffffff80000000 /* RV64 still sign-extends the result. */
    bne t2, t1, fail
    csrr t2, fflags
    bnez t2, fail

    li t0, 0xcafebabeffffffff /* W/WU must ignore the high 32 bits. */
    fcvt.d.wu f1, t0
    fmv.x.d t2, f1
    li t1, 0x41efffffffe00000 /* 4294967295 */
    bne t2, t1, fail
    fcvt.d.w f1, t0
    fmv.x.d t2, f1
    li t1, 0xbff0000000000000 /* -1 */
    bne t2, t1, fail
    csrr t2, fflags
    bnez t2, fail

    li t0, 0x3ff0000010000000 /* 1 + 2^-24 */
    fmv.d.x f1, t0
    fcvt.s.d f2, f1, rmm
    fmv.x.d t2, f2
    li t1, 0xffffffff3f800001 /* NaN-boxed (1 + 2^-23) */
    bne t2, t1, fail
    csrr t2, fflags
    li t1, 1
    bne t2, t1, fail
    csrwi fflags, 0
    fcvt.d.s f1, f2
    fmv.x.d t2, f1
    li t1, 0x3ff0000020000000
    bne t2, t1, fail
    csrr t2, fflags
    bnez t2, fail

    li t0, 0xfff8000000000123 /* NaN clips to the maximum, regardless of sign. */
    fmv.d.x f1, t0
    fcvt.w.d t2, f1, rne
    li t1, 0x7fffffff
    bne t2, t1, fail
    fcvt.lu.d t2, f1, rne
    li t1, -1
    bne t2, t1, fail
    csrr t2, fflags
    li t1, 16
    bne t2, t1, fail

    /* Forward dependencies across both register files. */
    li t1, 42
    li t0, 42
    fcvt.s.w f2, t0, rne
    fcvt.w.s s0, f2, rne
    bne s0, t1, fail

    csrwi frm, 6
    expect_illegal bad_convert, after_bad_convert
bad_convert:
    fcvt.w.d s0, f1, dyn
    j fail
after_bad_convert:
    bne s0, t1, fail
    csrr t2, fflags
    li t1, 16
    bne t2, t1, fail
    j pass

#elif defined(TEST_fp_divsqrt)
    li t0, 0x2000
    csrs mstatus, t0
    csrwi fflags, 0
    li t0, 0x40000000
    fmv.w.x f1, t0            /* 2.0 */
    fmv.w.x f0, zero
    fdiv.s f3, f1, f0, rne
    fmv.x.d t0, f3
    li t1, 0xffffffff7f800000
    bne t0, t1, fail
    csrr t0, fflags
    li t1, 8
    bne t0, t1, fail
    csrwi frm, 0
    fsqrt.s f3, f1, dyn
    fmv.x.d t0, f3
    li t1, 0xffffffff3fb504f3
    bne t0, t1, fail
    csrr t0, fflags
    li t1, 9                  /* sticky DZ plus NX */
    bne t0, t1, fail

    /* An invalid iterative instruction must not start or write its result. */
    csrwi frm, 6
    expect_illegal bad_iterative, after_bad_iterative
bad_iterative:
    fdiv.s f3, f1, f1, dyn
    j fail
after_bad_iterative:
    fmv.x.d t0, f3
    li t1, 0xffffffff3fb504f3
    bne t0, t1, fail
    csrr t0, fflags
    li t1, 9
    bne t0, t1, fail

    csrwi fflags, 0
    li t0, 0x3ff0000000000000 /* 1.0 */
    fmv.d.x f1, t0
    li t0, 0x4010000000000000 /* 4.0 */
    fmv.d.x f2, t0
    fdiv.d f3, f1, f2, rne
    fsqrt.d f3, f3, rne
    fmv.x.d t0, f3
    li t1, 0x3fe0000000000000 /* sqrt(1.0 / 4.0) = 0.5 */
    bne t0, t1, fail
    csrr t0, fflags
    bnez t0, fail
    j pass

#elif defined(TEST_fp_nonround)
    li t0, 0x2000
    csrs mstatus, t0
    li t0, 0x7f800001
    fmv.w.x f1, t0            /* sNaN */
    li t0, 0x3f800000
    fmv.w.x f2, t0            /* 1.0 */
    csrwi fflags, 0
    csrwi frm, 6              /* Non-rounding operations ignore frm. */
    li t0, 0x2000
    csrc mstatus, t0
    fclass.s t0, f1
    li t1, 256
    bne t0, t1, fail
    csrr t0, fflags
    bnez t0, fail
    check_status mstatus, 2, 0

    /* Discarding the GPR result must not discard the invalid flag. */
    feq.s zero, f1, f2
    csrr t0, fflags
    li t1, 16
    bne t0, t1, fail
    check_status mstatus, 3, 1

    li t0, 0x7fc00042
    fmv.w.x f1, t0            /* qNaN */
    csrwi fflags, 0
    feq.s t0, f1, f2
    bnez t0, fail
    csrr t0, fflags
    bnez t0, fail
    flt.s t0, f1, f2
    bnez t0, fail
    csrr t0, fflags
    bne t0, t1, fail

    /* A trapped comparison cannot overwrite its GPR destination. */
    li t0, 0x6000
    csrc mstatus, t0
    li s0, 42
    expect_illegal off_compare, after_off_compare
off_compare:
    feq.s s0, f2, f2
    j fail
after_off_compare:
    li t0, 42
    bne s0, t0, fail
    j pass

#elif defined(TEST_fp_compressed)
    li t2, 0x2000
    csrs mstatus, t2
    la s0, compressed_data
    mv sp, s0
    li t0, 0x7ff800123456789a
    li t1, 0x8000000000000000
    sd t0, 248(s0)
    sd t1, 504(sp)

    /* Place C.FLD at the last halfword of an 8-byte fetch block. */
    .balign 8
    .option push
    .option rvc
    c.nop
    c.nop
    c.nop
    c.fld f8, 248(s0)
    c.fsd f8, 216(s0)
    c.fldsp f0, 504(sp)
    c.fsdsp f0, 488(sp)
    .option pop
    ld t2, 216(s0)
    bne t2, t0, fail
    ld t2, 488(sp)
    bne t2, t1, fail
    fmv.x.d t2, f0
    bne t2, t1, fail

    li t2, 0x6000
    csrc mstatus, t2
    expect_illegal compressed_off_load, after_compressed_off_load
compressed_off_load:
    .option push
    .option rvc
    c.fldsp f0, 0(sp)
    .option pop
    j fail
after_compressed_off_load:
    expect_illegal compressed_off_store, after_compressed_off_store
compressed_off_store:
    .option push
    .option rvc
    c.fsd f8, 192(s0)
    .option pop
    j fail
after_compressed_off_store:
    check_status mstatus, 0, 0
    ld t2, 192(s0)
    bnez t2, fail
    li t2, 0x2000
    csrs mstatus, t2
    fmv.x.d t2, f0
    bne t2, t1, fail
    j pass

#elif defined(TEST_fp_disabled)
    li t0, 0x6000
    csrs mstatus, t0
    check_status mstatus, 0, 0
    expect_illegal disabled_csr, after_disabled_csr
disabled_csr:
    csrr t0, fcsr
    j fail
after_disabled_csr:
    expect_illegal disabled_move, after_disabled_move
disabled_move:
    fmv.d.x f1, a0
    j fail
after_disabled_move:
    expect_illegal disabled_fld, after_disabled_fld
disabled_fld:
    fld f1, 0(zero)
    j fail
after_disabled_fld:
    expect_illegal disabled_fsd, after_disabled_fsd
disabled_fsd:
    fsd f1, 0(zero)
    j fail
after_disabled_fsd:
    expect_illegal disabled_compressed, pass
disabled_compressed:
    .2byte 0x2002             /* c.fldsp f0, 0(sp) */
    j fail

#else
#error Select an FP-state regression
#endif

.option push
.option rvc
.balign 4                    /* Permit a 2-byte pad after compressed tests. */
.option pop
trap:
    beqz s10, fail
    csrr t3, mepc
    bne t3, s10, fail
    csrr t3, mcause
#if defined(TEST_fp_load_fault)
    bne t3, s8, fail
    csrr t3, mtval
    bne t3, s9, fail
#else
    li t4, 2
    bne t3, t4, fail
    csrr t3, mtval
    lhu t4, 0(s10)
    andi t5, t4, 3
    li t6, 3
    bne t5, t6, 1f
    lwu t4, 0(s10)
1:
    bne t3, t4, fail
#endif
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

#if defined(TEST_fp_memory) || defined(TEST_fp_load_fault)
.balign 16
scratch: .dword 0, 0
#endif
#if defined(TEST_fp_arith_control)
.balign 8
arith_inputs: .dword 0x3ff0000000000000, 0x4000000000000000, 0
#endif
#if defined(TEST_fp_compressed)
.balign 8
compressed_data: .zero 512
#endif

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
