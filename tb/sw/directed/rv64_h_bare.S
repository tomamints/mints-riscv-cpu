/* Future H smoke tests. Both translation stages stay Bare. */
.option norvc
.option norelax

.macro expect reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro expect_pc reg, label
    la t6, \label
    bne \reg, t6, fail
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_trap
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
#if defined(TEST_vs)
    li t0, (1 << 10) | (1 << 3)
#elif defined(TEST_hs)
    li t0, (1 << 10)
#else
    li t0, 0
#endif
    csrw medeleg, t0
    li t0, 1 << 11
    csrw mstatus, t0
    la t0, host
    csrw mepc, t0
    li s0, 0
    li s1, 0
    mret

.balign 4
host:
    csrw vsatp, zero
    csrw hgatp, zero
#if defined(TEST_vs)
    csrwi hedeleg, 8              /* EBREAK goes to VS. VS ECALL cannot. */
    la t0, guest_trap
    csrw vstvec, t0
#else
    csrw hedeleg, zero
#endif
    li t0, 0x111
    csrw sscratch, t0
    li t0, 0x222
    csrw vsscratch, t0
    la t0, host_trap
    csrw stvec, t0
    li t0, 0x180                 /* hstatus.SPV and SPVP */
    csrs hstatus, t0
    li t0, 0x100                 /* sstatus.SPP = Supervisor */
    csrs sstatus, t0
    la t0, guest
    csrw sepc, t0
    sret

guest:
    csrr t0, sscratch
    expect t0, 0x222
    li t0, 0x333
    csrw sscratch, t0
#if defined(TEST_vs)
guest_break:
    ebreak
    expect s1, 1
#endif
guest_ecall:
    ecall
    expect s0, 1
    csrr t0, sscratch
    expect t0, 0x444
guest_again:
    ecall
    j fail

#if defined(TEST_vs)
.balign 4
guest_trap:
    csrr t0, scause
    expect t0, 3
    csrr t0, sepc
    expect_pc t0, guest_break
    csrr t1, sscratch
    expect t1, 0x333
    addi t0, t0, 4
    csrw sepc, t0
    addi s1, s1, 1
    sret
#endif

.balign 4
host_trap:
#if defined(TEST_hs) || defined(TEST_vs)
    csrr t0, scause
    expect t0, 10
    csrr t0, hstatus
    andi t0, t0, 0x180
    expect t0, 0x180             /* Came from VS, not HS or VU. */
    csrr t0, sscratch
    expect t0, 0x111
    csrr t0, sepc
    bnez s0, host_done
    expect_pc t0, guest_ecall
    csrr t1, vsscratch
    expect t1, 0x333
    addi t0, t0, 4
    csrw sepc, t0
    li t0, 0x444
    csrw vsscratch, t0
    addi s0, s0, 1
    sret
host_done:
    expect_pc t0, guest_again
    j pass
#else
    j fail
#endif

.balign 4
machine_trap:
#if defined(TEST_machine)
    csrr t0, mcause
    expect t0, 10
    csrr t0, mstatus
    srli t1, t0, 39
    andi t1, t1, 1
    expect t1, 1                 /* MPV */
    srli t1, t0, 11
    andi t1, t1, 3
    expect t1, 1                 /* MPP */
    csrr t0, sscratch
    expect t0, 0x111
    csrr t0, mepc
    bnez s0, machine_done
    expect_pc t0, guest_ecall
    csrr t1, vsscratch
    expect t1, 0x333
    addi t0, t0, 4
    csrw mepc, t0
    li t0, 0x444
    csrw vsscratch, t0
    addi s0, s0, 1
    mret
machine_done:
    expect_pc t0, guest_again
    j pass
#else
    j fail
#endif

pass:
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
