/* HS must deliver supervisor software before virtual timer when both
 * are pending on entry to an interrupt-disabled VS guest.
 */
.option norvc
.option norelax
.equ SSIP, 1 << 1
.equ VSTIP, 1 << 6
.equ STCE, 1 << 63
.equ MENVCFG, 0x30a
.equ HENVCFG, 0x60a
.equ VSTIMECMP, 0x24d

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
    li t0, SSIP | VSTIP
    csrw mideleg, t0
    csrw hideleg, zero
    csrw mie, zero
    li t0, STCE
    csrw MENVCFG, t0
    csrw HENVCFG, t0
    csrwi mcounteren, 2
    la t0, host
    csrw mepc, t0
    li t0, 1 << 11
    csrw mstatus, t0
    mret

host:
    la t0, host_irq
    csrw stvec, t0
    csrw vsstatus, zero
    csrw vsie, zero
    csrci sstatus, 2
    csrsi sie, SSIP
    li t0, VSTIP
    csrs hie, t0
    csrsi sip, SSIP
    csrw VSTIMECMP, zero
    li t1, SSIP | VSTIP
1:  csrr t0, hip
    csrr t2, sip
    or t0, t0, t2
    and t0, t0, t1
    bne t0, t1, 1b

    /* Both sources are pending while HS SIE is clear. The HS interrupts
       take effect when sret switches to lower privilege. */
    li s0, 0
    la t0, guest
    csrw sepc, t0
    li t0, 0x180
    csrs hstatus, t0
    li t0, 0x100
    csrs sstatus, t0
    sret

.balign 4
host_irq:
    csrr t0, sepc
    la t1, guest
    bne t0, t1, fail
    csrr t0, scause
    beqz s0, software_first
    expect s0, 1
    expect t0, ((1 << 63) | 6)
    li t0, -1
    csrw VSTIMECMP, t0
1:  csrr t0, hip
    andi t0, t0, VSTIP
    bnez t0, 1b
    li s0, 2
    sret

software_first:
    expect t0, ((1 << 63) | 1)
    csrci sip, SSIP
    csrr t0, hip
    andi t0, t0, VSTIP
    expect t0, VSTIP
    li s0, 1
    sret

guest:
    expect s0, 2
    csrr t0, sstatus
    andi t0, t0, 2
    expect t0, 0
    li a0, 1
    j report

.balign 4
fail:
    li a0, 3
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.section .tohost,"aw",@progbits
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
