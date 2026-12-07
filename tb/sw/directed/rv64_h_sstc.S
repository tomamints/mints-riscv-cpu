/* VS-mode Sstc alias, machine/hypervisor gates, and real virtual timer IRQ. */
.option norvc
.option norelax
.equ MENVCFG, 0x30a
.equ HENVCFG, 0x60a
.equ STIMECMP, 0x14d
.equ VSTIMECMP, 0x24d
.equ STCE, 1 << 63
#ifndef TEST_TIME_DELTA
#define TEST_TIME_DELTA 0x100000
#endif
.equ DELTA, TEST_TIME_DELTA
.equ VSTIP, 64

.macro expect reg, val
    li t6, \val
    bne \reg, t6, fail
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
#if EXPECT_STATEEN
    li t0, 1 << 62
    csrw mstateen0, t0
#endif
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    csrw STIMECMP, t0
    csrw VSTIMECMP, t0
    csrw HENVCFG, t0       /* STCE is masked while machine STCE is clear. */
    csrr t1, HENVCFG
    srli t1, t1, 63
    bnez t1, fail
    csrw HENVCFG, zero
    li t0, STCE
    csrw MENVCFG, t0
    csrwi mcounteren, 2
    csrw hcounteren, zero
    li t0, DELTA
    csrw htimedelta, t0
    li t0, VSTIP
    csrw mideleg, t0
#if TEST_VSTI_TO_HS
    csrw hideleg, zero
#else
    csrw hideleg, t0
#endif
    li t0, (1 << 22) | (1 << 10)
    csrw medeleg, t0
    li t0, 1 << 11
    csrw mstatus, t0
    la t0, host
    csrw mepc, t0
    li s0, 0
    mret

host:
#if TEST_VSTI_TO_HS
    li t1, VSTIP
    csrs hie, t1
    csrr t0, hie
    and t0, t0, t1
    expect t0, VSTIP
#endif
    la t0, host_trap
    csrw stvec, t0
    la t0, guest_irq
    csrw vstvec, t0
    la t0, guest
    csrw sepc, t0
    li t0, 0x180          /* SPV and SPVP. */
    csrs hstatus, t0
    li t0, 0x100
    csrs sstatus, t0
    /* HS reads physical time. The guest's first permitted time
       read must fall inside the host bracket after adding DELTA. */
    li t0, DELTA
    rdtime s1
    add s1, s1, t0
    sret

guest:
    csrr t0, STIMECMP      /* First henvcfg, and then hcounteren deny this. */
    expect t0, -1
    expect s0, 2
    la sp, guest_stack_top
    addi sp, sp, -16
    li t0, 0x0123456789abcdef
    sd t0, 0(sp)
    li s2, 0
#if !TEST_VSTI_TO_HS
    li t0, 32
    csrs sie, t0
    csrsi sstatus, 2
#endif
    rdtime s3
    bltu s3, s1, fail
    addi t0, s3, 1024
    csrw STIMECMP, t0
guest_wait:
    beqz s2, guest_wait   /* The compare, not hvip injection, wakes us. */

    /* The interrupted guest must retain its own stack frame after SRET. */
    expect s2, 1
    la t0, guest_stack_top
    addi t0, t0, -16
    bne sp, t0, fail
    ld t0, 0(sp)
    expect t0, 0x0123456789abcdef
    csrr t0, sstatus
    andi t0, t0, 2
#if TEST_VSTI_TO_HS
    expect t0, 0
#else
    expect t0, 2
#endif
    ecall
    j fail

guest_irq:
#if TEST_VSTI_TO_HS
    j fail
#endif
    addi sp, sp, -16
    sd ra, 8(sp)
    csrr t0, sepc
    la t1, guest_wait
    bne t0, t1, fail
    csrr t0, scause
    expect t0, ((1 << 63) | 5)
    li t0, -1
    csrw STIMECMP, t0
2:  csrr t0, sip
    andi t0, t0, 32
    bnez t0, 2b
    ld ra, 8(sp)
    addi sp, sp, 16
    addi s2, s2, 1
    sret

host_trap:
    csrr t0, scause
#if TEST_VSTI_TO_HS
    li t1, ((1 << 63) | 6)
    beq t0, t1, host_timer
#endif
    li t1, 2
    beq s0, t1, done
    expect t0, 22
    csrr t0, sepc
    la t1, guest
    bne t0, t1, fail
    bnez s0, counter_gate
    li t0, STCE
    csrw HENVCFG, t0
    li s0, 1
    sret
counter_gate:
    csrwi hcounteren, 2
    li s0, 2
    sret

#if TEST_VSTI_TO_HS
host_timer:
    /* Without hideleg.VSTI, the pending timer preempts VS even
       though guest SIE is zero. The host sees cause 6, not cause 5. */
    expect s0, 2
    expect s2, 0
    csrr t0, sepc
    la t1, guest_wait
    bne t0, t1, fail
    csrr t0, hstatus
    andi t0, t0, 0x180
    expect t0, 0x180
    csrr t0, stval
    expect t0, 0
    li t0, -1
    csrw VSTIMECMP, t0
1:  csrr t0, hip
    andi t0, t0, VSTIP
    bnez t0, 1b
    addi s2, s2, 1
    sret
#endif

done:
    expect t0, 10
    rdtime t0
    li t1, DELTA
    add t0, t0, t1
    bltu t0, s3, fail
    csrr t0, VSTIMECMP
    expect t0, -1
    /* HIP is a live view, not the injection register. Modifying its
       writable software bit while the timer is pending must not stick. */
    csrw VSTIMECMP, zero
    li t1, VSTIP
3:  csrr t0, hip
    and t0, t0, t1
    beqz t0, 3b
    csrwi hip, 4
    li t0, -1
    csrw VSTIMECMP, t0
    csrwi hip, 0
    csrr t0, hvip
    andi t0, t0, VSTIP
    bnez t0, fail
    li t1, VSTIP
    csrs hvip, t1
    csrr t0, hip
    andi t0, t0, VSTIP
    bne t0, t1, fail
    /* Observe the hardware source first, with no injection masking it. */
    csrc hvip, t1
7:  csrr t0, hip
    andi t0, t0, VSTIP
    bnez t0, 7b
    csrw VSTIMECMP, zero
8:  csrr t0, hip
    andi t0, t0, VSTIP
    beqz t0, 8b
    /* With both sources set, moving compare into the future must not
       undo the injection. Clearing the last source must lower HIP. */
    csrs hvip, t1
    li t0, -1
    csrw VSTIMECMP, t0
    csrr t0, hip
    andi t0, t0, VSTIP
    bne t0, t1, fail
    csrc hvip, t1
4:  csrr t0, hip
    andi t0, t0, VSTIP
    bnez t0, 4b

    /* In the opposite order, removing injection must leave the live
       compare interrupt pending. */
    csrw VSTIMECMP, zero
5:  csrr t0, hip
    andi t0, t0, VSTIP
    beqz t0, 5b
    csrs hvip, t1
    csrc hvip, t1
    csrr t0, hip
    andi t0, t0, VSTIP
    bne t0, t1, fail
    li t0, -1
    csrw VSTIMECMP, t0
6:  csrr t0, hip
    andi t0, t0, VSTIP
    bnez t0, 6b
    li a0, 1
    j report

.balign 4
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

.section .bss,"aw",@nobits
.balign 16
.space 64
guest_stack_top:
