/* Standard access-fault and misaligned-atomic trap reporting.
 * The memory map is the bounded simulator's ordinary RAM. The invalid
 * access target is outside that map, with no devices assigned there.
 */
.option norvc
.option norelax
#if !defined(TEST_MODE) || TEST_MODE < 0 || TEST_MODE > 5
#error Invalid trap-value fixture mode
#endif

#if TEST_MODE == 2 || TEST_MODE == 3
#define VS_DELEGATED 1
#elif TEST_MODE == 4 || TEST_MODE == 5
#define HS_FROM_GUEST 1
#endif
#if TEST_MODE >= 2
#define GUEST_CASE 1
#endif
#if TEST_MODE == 0 || TEST_MODE == 2 || TEST_MODE == 4
#define PRIOR_SUPERVISOR 1
#endif

.equ MEM_FAULTS, (1 << 1) | (1 << 4) | (1 << 5) | (1 << 6) | (1 << 7)
.equ FETCH_HOLE, 0x90001234
.equ DATA_HOLE, 0x90001258
.equ PRESET0, 0x7654321001234567
.equ PRESET1, 0x0123456789abcdef

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

/* Describe the next precise exception, independent of trap routing. */
.macro prepare cause, instruction, resume, alternative=0
    li s1, \cause
    li s6, \alternative
    la s2, \instruction
    la s4, \resume
    li s5, 0x12345
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, final_trap
    csrw mtvec, t0
    la t0, supervisor_trap
#ifdef VS_DELEGATED
    csrw vstvec, t0
    la t0, fail
    csrw stvec, t0
    li t0, MEM_FAULTS
    csrw hedeleg, t0
    la s7, matrix
    csrw sepc, s7
    li s8, 11
    csrw scause, s8
    la s9, sample_word
    csrw stval, s9
    srli s10, s9, 2
    csrw htval, s10
#else
    csrw stvec, t0
    csrw hedeleg, zero
#endif
    csrw satp, zero
    csrw vsatp, zero
    csrw hgatp, zero
    li t0, MEM_FAULTS
    csrw medeleg, t0
    csrw mie, zero
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31

    li t0, 0
#ifdef PRIOR_SUPERVISOR
    li t0, 1 << 11
#endif
#ifdef GUEST_CASE
    li t1, 1 << 39
    or t0, t0, t1
#endif
    csrw mstatus, t0
    la t0, matrix
    csrw mepc, t0
    li s0, 0
    mret

matrix:
    li s1, 1
    li s6, 0
    li s2, FETCH_HOLE
    mv s3, s2
    la s4, after_fetch
    li s5, 0x12345
    jr s2
after_fetch:
    check s0, 1

    prepare 5, bad_load, after_load
    li s3, DATA_HOLE
bad_load:
    ld s5, 0(s3)
    j fail
after_load:
    check s0, 2

    prepare 7, bad_store, after_store
    li s3, DATA_HOLE
bad_store:
    sd s5, 0(s3)
    j fail
after_store:
    check s0, 3

    /* The A extension permits address misaligned or access fault here.
     * Either is acceptable only with the exact original address. */
    prepare 4, bad_lr, after_lr, 5
    la s3, sample_word
    addi s3, s3, 2
bad_lr:
    lr.d s5, (s3)
    j fail
after_lr:
    check s0, 4

    prepare 6, bad_sc, after_sc, 7
    la t0, sample_word
    lr.d t1, (t0)
    check t1, PRESET0
    addi s3, t0, 4
bad_sc:
    sc.d s5, s0, (s3)
    j fail
after_sc:
    check s0, 5

    prepare 6, bad_amo, after_amo, 7
    la s3, sample_word
    addi s3, s3, 2
bad_amo:
    amoadd.w s5, s0, (s3)
    j fail
after_amo:
    check s0, 6
    la t0, sample_word
    ld t1, 0(t0)
    check t1, PRESET0
    ld t1, 8(t0)
    check t1, PRESET1
done:
    ecall
    j fail

.balign 4
supervisor_trap:
    csrr t0, scause
    beq t0, s1, cause_ok
    beqz s6, fail
    bne t0, s6, fail
cause_ok:
    csrr t0, sepc
    bne t0, s2, fail
    csrr t0, stval
    bne t0, s3, fail
    csrr t0, sstatus
    andi t0, t0, 0x100
#ifdef PRIOR_SUPERVISOR
    check t0, 0x100
#else
    check t0, 0
#endif
#ifndef VS_DELEGATED
    csrr t0, htval
    check t0, 0
    csrr t0, hstatus
    andi t0, t0, 0xc0         /* SPV and GVA. */
#ifdef HS_FROM_GUEST
    check t0, 0xc0
#else
    check t0, 0
#endif
#endif
    check s5, 0x12345          /* A faulting load or AMO cannot change rd. */
    addi s0, s0, 1
    csrw sepc, s4
    sret

.balign 4
final_trap:
    csrr t0, mepc
    la t1, done
    bne t0, t1, fail
    check s0, 6
    csrr t0, mcause
#if TEST_MODE == 0
    check t0, 9
#elif TEST_MODE == 2 || TEST_MODE == 4
    check t0, 10
#else
    check t0, 8
#endif
#ifdef VS_DELEGATED
    csrr t0, sepc
    bne t0, s7, fail
    csrr t0, scause
    bne t0, s8, fail
    csrr t0, stval
    bne t0, s9, fail
    csrr t0, htval
    bne t0, s10, fail
    csrr t0, vstval
    bne t0, s3, fail
#endif
    li a0, 1
    j report
fail:
    li a0, 3
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
.balign 16
sample_word:
    .dword PRESET0
    .dword PRESET1
