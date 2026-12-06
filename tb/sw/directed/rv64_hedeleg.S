/* The 1.13 discovery profile adds two writable hedeleg bits. Check
 * their independent set/clear behavior in M and HS without generating
 * either exception or changing the machine delegator.
 */
.option norvc
.option norelax

#if EXPECT_HEDELEG_113 == 1
.equ SW_CHECK, 1 << 18
.equ HW_ERROR, 1 << 19
#elif EXPECT_HEDELEG_113 == 0
.equ SW_CHECK, 0
.equ HW_ERROR, 0
#else
#error Invalid hedeleg profile
#endif
.equ EXPECT_MASK, 0xb1ff | SW_CHECK | HW_ERROR

.macro expect reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro exercise
    csrr t0, hedeleg
    expect t0, 0

    li t1, (1 << 18) | (1 << 22)
    csrrs t0, hedeleg, t1
    expect t0, 0
    csrr t0, hedeleg
    expect t0, SW_CHECK

    li t1, (1 << 19) | (1 << 23)
    csrrs t0, hedeleg, t1
    expect t0, SW_CHECK
    csrr t0, hedeleg
    expect t0, SW_CHECK | HW_ERROR

    li t1, 1 << 18
    csrrc t0, hedeleg, t1
    expect t0, SW_CHECK | HW_ERROR
    csrr t0, hedeleg
    expect t0, HW_ERROR

    li t1, -1
    csrrw t0, hedeleg, t1
    expect t0, HW_ERROR
    csrr t0, hedeleg
    expect t0, EXPECT_MASK
    csrrw t0, hedeleg, zero
    expect t0, EXPECT_MASK
    csrr t0, hedeleg
    expect t0, 0
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_report
    csrw mtvec, t0
    csrw mie, zero
    csrwi medeleg, 8
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    li s0, 0
    exercise
    csrr t0, medeleg
    expect t0, 8

    la t0, supervisor
    csrw mepc, t0
    li t0, 1 << 11
    csrw mstatus, t0
    mret

supervisor:
    exercise
    li s0, 1
done:
    ecall
fail:
    li a0, 3
    j report

.balign 4
machine_report:
    li a0, 3
    beqz s0, report
    csrr t0, mcause
    li t1, 9
    bne t0, t1, report
    csrr t0, mepc
    la t1, done
    bne t0, t1, report
    csrr t0, medeleg
    li t1, 8
    bne t0, t1, report
    li a0, 1
report:
    la t0, tohost
    sw a0, 0(t0)
1:  j 1b

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
