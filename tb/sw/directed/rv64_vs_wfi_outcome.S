/* Check architectural outcomes, not the reference's chosen WFI policy.
 * TW is clear and VTW is set. The guest may complete WFI or take the
 * corresponding virtual-instruction exception. An unrelated exception,
 * an incorrect PC/value, or failure to reach the next instruction fails.
 */
.option norvc
.option norelax

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_trap
    csrw mtvec, t0
    li t0, (1 << 22) | (1 << 10)
    csrw medeleg, t0
    csrw mie, zero
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    li t0, 1 << 11
    csrw mstatus, t0
    la t0, host
    csrw mepc, t0
    mret

host:
    la t0, host_trap
    csrw stvec, t0
    la t0, fail
    csrw vstvec, t0
    csrw hedeleg, zero
    csrw hvip, zero
    li t0, 1 << 6
    csrw hideleg, t0
    li s0, 0

next:
    /* Exercise both SIE and virtual guest STIE settings. */
    andi t0, s0, 1
    slli t0, t0, 1
    csrw vsstatus, t0
    andi t0, s0, 2
    slli t0, t0, 4
    csrw vsie, t0
    csrr t1, vsie
    bne t0, t1, fail

    li s1, 0
    li t0, 1 << 8
    csrw sstatus, t0
    li t0, (1 << 21) | 0x180      /* VTW, SPV, SPVP. */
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
host_trap:
    csrr t0, hstatus
    andi t0, t0, 0x180
    li t1, 0x180
    bne t0, t1, fail

    csrr t0, scause
    li t1, 10
    beq t0, t1, guest_completed
    li t1, 22
    bne t0, t1, fail
    bnez s1, fail                 /* No repeat trap when resuming past WFI. */
    csrr t0, sepc
    la t1, guest_wfi
    bne t0, t1, fail
    csrr t0, stval
    li t1, 0x10500073             /* Sstvala requires the faulting instruction. */
    bne t0, t1, fail
    li s1, 1
    la t0, guest_done
    csrw sepc, t0
    sret

guest_completed:
    csrr t0, sepc
    la t1, guest_done
    bne t0, t1, fail
    addi s0, s0, 1
    li t1, 4
    bltu s0, t1, next
success_call:
    ecall
    j fail

fail:
    ecall
    j fail

.balign 4
machine_trap:
    li a0, 3
    csrr t0, mcause
    li t1, 9
    bne t0, t1, report
    csrr t0, mepc
    la t1, success_call
    bne t0, t1, report
    li a0, 1
report:
    la t0, tohost
    sw a0, 0(t0)
halt:
    j halt

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
