/* Check the architectural outcomes of WFI in VS/VU for TW x VTW.
 * TEST_VU, TEST_TW and TEST_VTW are binary compile-time options.
 * The unconstrained VS case has a locally enabled, globally disabled
 * virtual timer already pending, so it can resume without taking it.
 */
.option norvc
.option norelax

.equ ECALL_CAUSE, (10 - 2 * TEST_VU)
#if TEST_TW
.equ EXPECT_CAUSE, 2
#else
.equ EXPECT_CAUSE, 22
#endif

.macro equal reg, val
    li t6, \val
    bne \reg, t6, fail
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, m_trap
    csrw mtvec, t0
    li t0, (1 << 22) | (1 << 10) | (1 << 8) | (1 << 2)
    csrw medeleg, t0
    csrw mie, zero
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    li t0, (1 << 11) | (TEST_TW << 21)
    csrw mstatus, t0
    la t0, hs_start
    csrw mepc, t0
    mret

hs_start:
    la t0, hs_trap
    csrw stvec, t0
    la t0, fail
    csrw vstvec, t0
    csrw hedeleg, zero
    csrw vsstatus, zero
    csrw hvip, zero
    csrw vsie, zero
#if !TEST_VU && !TEST_TW && !TEST_VTW
    li t0, 1 << 6
    csrw hideleg, t0
    li t0, 1 << 5
    csrw vsie, t0
    li t0, 1 << 6
    csrw hvip, t0
#endif
    li s0, 0
    li t0, (1 - TEST_VU) << 8
    csrw sstatus, t0
    /* HS SRET uses SPP and SPV for the return mode. */
    li t0, (TEST_VTW << 21) | (1 << 7)
    csrw hstatus, t0
    la t0, guest_wfi
    csrw sepc, t0
    sret

guest_wfi:
    wfi
guest_done:
    ecall
    j fail

.balign 4
hs_trap:
    csrr t0, sstatus
    andi t0, t0, 0x100
    equal t0, (1 - TEST_VU) << 8
    csrr t0, hstatus
    andi t0, t0, 0x180
    equal t0, 0x80 | ((1 - TEST_VU) << 8)
    csrr t0, scause
    li t1, ECALL_CAUSE
    beq t0, t1, completed
#if TEST_TW || TEST_VTW || TEST_VU
        equal t0, EXPECT_CAUSE
        bnez s0, fail
        csrr t0, sepc
        la t1, guest_wfi
        bne t0, t1, fail
        csrr t0, stval
        equal t0, 0x10500073
        li s0, 1
        la t0, guest_done
        csrw sepc, t0
        sret
#else
    j fail
#endif

completed:
    csrr t0, sepc
    la t1, guest_done
    bne t0, t1, fail
#if TEST_VU && !TEST_TW
    beqz s0, fail
#endif
    csrw hvip, zero
success:
    ecall
    j fail

fail:
    ecall
    j fail

.balign 4
m_trap:
    li a0, 3
    csrr t0, mcause
    li t1, 9
    bne t0, t1, report
    csrr t0, mepc
    la t1, success
    bne t0, t1, report
    li a0, 1
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
