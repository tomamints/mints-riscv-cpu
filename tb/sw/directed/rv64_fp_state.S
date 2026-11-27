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
    expect_illegal disabled_fsd, pass
disabled_fsd:
    fsd f1, 0(zero)
    j fail

#else
#error Select an FP-state regression
#endif

.balign 4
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
    lwu t4, 0(s10)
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

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
