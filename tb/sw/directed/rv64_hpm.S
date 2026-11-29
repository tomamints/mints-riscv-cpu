/* Direct RV64 HPM checks, independent of the ACT4 reference model. */
.option norvc
.option norelax
.equ LCOFI, (1 << 13)
.equ OF, (1 << 63)
.equ MINH, (1 << 62)
.equ SINH, (1 << 61)
.equ UINH, (1 << 60)
.equ HPM3, (1 << 3)

.macro expect reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, unexpected_trap
    csrw mtvec, t0

    /* An unsupported slot remains zero, including when its selector is written. */
    li t0, -1
    csrw mhpmcounter7, t0
    csrw mhpmevent7, t0
    csrr t1, mhpmcounter7
    expect t1, 0
    csrr t1, mhpmevent7
    expect t1, 0
    csrw mcounteren, t0
    csrr t1, mcounteren
    expect t1, 0x7f
    csrw scounteren, t0
    csrr t1, scounteren
    expect t1, 0x7f
    csrw 0x320, t0
    csrr t1, 0x320
    expect t1, 0x78
    csrw 0x320, zero

#if defined(TEST_count)
    csrr t1, mhpmcounter3
    expect t1, 0
    csrwi mhpmevent3, 1
    csrwi mhpmevent4, 2
    csrwi mhpmevent5, 3
    fence rw, rw
    csrr t1, mhpmcounter3
    expect t1, 1
    csrsi 0x320, HPM3
    fence rw, rw
    csrr t1, mhpmcounter3
    expect t1, 1
    csrci 0x320, HPM3
    li t0, (MINH | 1)
    csrw mhpmevent3, t0
    fence rw, rw
    csrr t1, mhpmcounter3
    expect t1, 1
    csrr t2, mhpmcounter5
    csrr t3, mhpmcounter5
    sub t3, t3, t2
    expect t3, 1
    csrr t1, mhpmcounter4
    beqz t1, fail
    la a1, scratch
    csrwi mhpmevent3, 4
    csrwi mhpmevent6, 5
    sd t1, 0(a1)
    ld t2, 0(a1)
    csrr t3, mhpmcounter3
    expect t3, 2
    csrr t3, mhpmcounter6
    expect t3, 1
    j pass

#elif defined(TEST_overflow)
    li t0, -1
    csrw mhpmcounter3, t0
    csrwi mhpmevent3, 1
    fence rw, rw
    csrr t1, mhpmcounter3
    expect t1, 0
    csrr t1, mhpmevent3
    expect t1, (OF | 1)
    csrr t1, 0xda0
    expect t1, HPM3
    li t0, LCOFI
    csrr t1, mip
    and t1, t1, t0
    expect t1, LCOFI
    csrc mip, t0
    li t2, -1
    csrw mhpmcounter3, t2
    fence rw, rw                       /* Sticky OF suppresses further IRQs. */
    csrr t1, mhpmcounter3
    expect t1, 0
    csrr t1, mip
    and t1, t1, t0
    expect t1, 0
    csrwi mhpmevent3, 1                 /* Rearm. */
    csrw mhpmcounter3, t2
    fence rw, rw
    /* LCOFIP may become visible after OF. Bound the wait for this DUT. */
    li t3, 16
1:  csrr t1, mip
    and t1, t1, t0
    bnez t1, 2f
    addi t3, t3, -1
    bnez t3, 1b
    j fail
2:  la t1, machine_irq
    csrw mtvec, t1
    csrw mie, t0
    csrsi mstatus, 8
    nop
    nop
    nop
    nop
    expect s4, 1
    j pass

.balign 4
machine_irq:
    csrr t1, mcause
    expect t1, (OF | 13)
    li t0, LCOFI
    csrc mip, t0
    li s4, 1
    mret

#elif defined(TEST_privilege)
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    la t0, machine_trap
    csrw mtvec, t0
    la t0, supervisor_irq
    csrw stvec, t0
    li t0, LCOFI
    csrw mideleg, t0
    csrw mie, t0
    li t0, (MINH | UINH | 1)
    csrw mhpmevent3, t0
    li t0, -1
    csrw mhpmcounter3, t0
    csrw mcounteren, zero
    csrw scounteren, zero
    fence rw, rw                       /* MINH prevents a premature overflow. */
    csrr t1, mhpmcounter3
    expect t1, -1

    la t0, supervisor
    csrw mepc, t0
    li t0, 0x800                       /* MPP=S. */
    csrs mstatus, t0
    mret

supervisor:
    csrr t1, 0xda0
    expect t1, 0
s_counter_disabled:
    csrr t1, hpmcounter3              /* Trap with mcounteren clear. */
    j fail
s_counter_enabled:
    csrr t1, hpmcounter3
    expect t1, -1
    csrsi sstatus, 2
    fence rw, rw
    nop
    nop
    nop
    nop
    beqz s4, fail
    csrr t1, hpmcounter3
    expect t1, 0
    csrr t1, sip
    li t0, LCOFI
    and t1, t1, t0
    expect t1, 0
    la t0, user
    csrw sepc, t0
    li t0, 0x100
    csrc sstatus, t0
    sret

supervisor_irq:
    csrr t1, scause
    expect t1, (OF | 13)
    csrr t1, 0xda0
    expect t1, HPM3
    li t0, LCOFI
    csrc sip, t0
    li s4, 1
    sret

user:
    fence rw, rw                       /* UINH prevents the event. */
u_counter_disabled:
    csrr t1, hpmcounter3              /* Trap with scounteren clear. */
    j fail
u_counter_enabled:
    csrr t1, hpmcounter3
    expect t1, 0
    ecall
    j fail

.balign 4
machine_trap:
    csrr t0, mepc
    la t2, s_counter_disabled
    beq t0, t2, 1f
    la t2, u_counter_disabled
    beq t0, t2, 2f
    csrr t1, mcause
    expect t1, 8                       /* Only the final U-mode ecall is legal here. */
    j pass
1:  csrr t1, mcause
    expect t1, 2
    csrsi mcounteren, HPM3
    la t0, s_counter_enabled
    csrw mepc, t0
    mret
2:  csrr t1, mcause
    expect t1, 2
    csrsi scounteren, HPM3
    la t0, u_counter_enabled
    csrw mepc, t0
    mret
#else
#error Select a test
#endif

.balign 4
unexpected_trap:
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
.balign 8
scratch: .dword 0

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
