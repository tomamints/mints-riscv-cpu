/* Bare-mode guest edge cases, shared with independent reference simulators. */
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
    csrw vsatp, zero
    csrw hgatp, zero
    li s0, 0                   /* Guest handler entries. */
    li s1, 0                   /* Host handler entries. */
#if defined(TEST_vu)
    li t0, (1 << 8) | (1 << 3)
#elif defined(TEST_guards)
    li t0, (1 << 10) | (1 << 22) | (1 << 2)
#elif defined(TEST_bare_mem)
    li t0, 1 << 13
#else
    li t0, 1 << 10
#endif
    csrw medeleg, t0
    csrwi mcounteren, 2
#if defined(TEST_irq_hs)
    csrwi mideleg, 2
#elif defined(TEST_irq_vs)
    li t0, 0x444
    csrw mideleg, t0
#endif
#if defined(TEST_bare_mem)
    /* HS maps only the first 2 MiB of RAM. The guest lives in the next. */
    la t0, host_pmd
    srli t0, t0, 2
    ori t0, t0, 1
    la t1, host_pgd
    sd t0, 16(t1)
    li t0, 0x200000cf          /* 2 MiB identity leaf, RWXAD. */
    la t2, host_pmd
    sd t0, 0(t2)
    la t0, guest_payload
    li a1, 0x80200000
    ld t2, 0(t0)
    sd t2, 0(a1)
    li t2, 0x123456789abc
    sd t2, 8(a1)
    fence.i
    srli t1, t1, 12
    li t0, 1 << 63
    or t0, t0, t1
    csrw satp, t0
    sfence.vma
#endif
    li t0, 1 << 11
#if defined(TEST_guards)
    /* HS TVM must not prevent an allowed guest satp access. */
    li t1, 1 << 20
    or t0, t0, t1
#endif
    csrw mstatus, t0
    la t0, host
    csrw mepc, t0
    mret

.balign 4
host:
    la t0, host_trap
    csrw stvec, t0
    csrw sstatus, zero
    csrw vsstatus, zero
    csrw hideleg, zero
    csrw hedeleg, zero
    la t0, guest_handler
    csrw vstvec, t0
    li t2, 0x180              /* Enter VS with SPV=SPVP=1. */
#if defined(TEST_vu)
    li t0, 1 << 8
    csrw hedeleg, t0
    li t2, 0x80               /* Enter VU with SPP=SPVP=0. */
#elif defined(TEST_guards)
    /* Machine TVM is set, but the HS access to the guest bank is legal. */
    csrw vsatp, zero
    csrr t0, vsatp
    expect t0, 0
    li t0, (1 << 20) | (1 << 21) | (1 << 22)
    or t2, t2, t0
    csrw hcounteren, zero
    li t0, 1 << 48
    csrw htimedelta, t0
#elif defined(TEST_irq_vs)
    li t0, 1 << (VS_IRQ_CODE + 1)
    csrw hideleg, t0
    csrw hvip, t0
    csrr t0, hip
    expect t0, (1 << (VS_IRQ_CODE + 1))
    li t0, 1 << VS_IRQ_CODE
    csrw vsie, t0
    csrr t0, hie
    expect t0, (1 << (VS_IRQ_CODE + 1))
    csrr t0, sip
    expect t0, 0
    la t0, guest_vectors
    ori t0, t0, 1
    csrw vstvec, t0
#elif defined(TEST_irq_hs)
    csrwi hie, 4
    csrwi hvip, 4
    csrwi sie, 2
    csrwi sip, 2
#elif defined(TEST_bare_mem)
host_unmapped:
    ld t0, 8(a1)              /* Must fault in HS, not in the guest. */
    expect s1, 1
#endif
    csrw hstatus, t2
#if !defined(TEST_vu)
    li t0, 1 << 8
    csrs sstatus, t0
#endif
#if defined(TEST_bare_mem)
    csrw sepc, a1
#else
    la t0, guest
    csrw sepc, t0
#endif
    sret

guest:
#if defined(TEST_vu)
vu_ecall:
    ecall
    expect s0, 1
vu_exit:
    ebreak
#elif defined(TEST_guards)
guard0:
    csrr t0, hstatus
guard1:
    csrr t0, satp
guard2:
    sret
guard3:
    wfi
guard4:
    rdtime t0
    rdtime t0
    srli t0, t0, 48
    expect t0, 1
    csrr t0, satp
    expect t0, 0
guard5:
    rdcycle t0                /* mcounteren.CY=0, so illegal, not virtual. */
    expect s1, 6
    ecall
#elif defined(TEST_irq_vs)
    csrr t0, sip
    expect t0, (1 << VS_IRQ_CODE)
    csrsi sstatus, 2
    nop
    expect s0, 1
    csrr t0, sip
#if VS_IRQ_CODE == 1
    expect t0, 0
#else
    expect t0, (1 << VS_IRQ_CODE)
#endif
    ecall
#elif defined(TEST_irq_hs)
    expect s1, 2
    ecall
#endif
    j fail

.balign 4
guest_handler:
#if defined(TEST_vu)
    csrr t0, scause
    expect t0, 8
    csrr t0, sstatus
    andi t0, t0, 0x100
    expect t0, 0
    csrr t0, sepc
    expect_pc t0, vu_ecall
    addi t0, t0, 4
    csrw sepc, t0
    addi s0, s0, 1
    sret
#elif defined(TEST_irq_vs)
    csrr t0, scause
    expect t0, (1 << 63) | VS_IRQ_CODE
#if VS_IRQ_CODE == 1
    csrci sip, 2
#else
    li t0, 1 << VS_IRQ_CODE
    /* Timer and external pendings are read-only to VS. Mask locally. */
    csrc sip, t0
    csrc sie, t0
#endif
    addi s0, s0, 1
    sret
#else
    j fail
#endif

.balign 4
guest_vectors:
    .rept VS_IRQ_CODE
        j fail
    .endr
    j guest_handler           /* Slot uses the translated VS cause. */

.balign 4
host_trap:
    csrr t0, scause
#if defined(TEST_vu)
    expect t0, 3
    csrr t0, sepc
    expect_pc t0, vu_exit
    csrr t0, hstatus
    andi t0, t0, 0x180
    expect t0, 0x80
    expect s0, 1
    j pass
#elif defined(TEST_guards)
    li t1, 10
    beq t0, t1, guards_done
    li t1, 5
    beq s1, t1, guard_illegal
    expect t0, 22
    csrr t0, sepc
    la t1, guard0
    slli t3, s1, 2
    add t1, t1, t3
    bne t0, t1, fail
    li t1, 4
    bne s1, t1, guard_resume
    csrwi hcounteren, 2
    li t1, 1 << 20
    csrc hstatus, t1
    j guard_resume
guard_illegal:
    expect t0, 2
    csrr t0, sepc
    expect_pc t0, guard5
guard_resume:
#if EXPECT_GUARD_TVAL
    /* Both virtual-instruction and illegal-instruction traps carry the
       original instruction in HS stval. Neither is a G-stage fault. */
    lwu t3, 0(t0)
    csrr t2, stval
    bne t2, t3, fail
    csrr t2, htval
    bnez t2, fail
#endif
    addi t0, t0, 4
    csrw sepc, t0
    addi s1, s1, 1
    sret
guards_done:
    expect s1, 6
    j pass
#elif defined(TEST_irq_vs)
    expect t0, 10
    expect s0, 1
    csrr t0, hvip
#if VS_IRQ_CODE == 1
    expect t0, 0
#else
    expect t0, (1 << (VS_IRQ_CODE + 1))
    csrw hvip, zero
#endif
    j pass
#elif defined(TEST_irq_hs)
    li t1, 10
    beq t0, t1, irq_hs_done
    csrr t3, hstatus
    andi t3, t3, 0x180
    expect t3, 0x180
    bnez s1, irq_hs_second
    expect t0, (1 << 63) | 1
    csrci sip, 2
    j irq_hs_resume
irq_hs_second:
    expect t0, (1 << 63) | 2
    csrci hip, 4
irq_hs_resume:
    addi s1, s1, 1
    sret
irq_hs_done:
    expect s1, 2
    j pass
#elif defined(TEST_bare_mem)
    expect t0, 13
    csrr t0, sepc
    expect_pc t0, host_unmapped
    csrr t1, stval
    addi t3, a1, 8
    bne t1, t3, fail
    addi t0, t0, 4
    csrw sepc, t0
    addi s1, s1, 1
    sret
#endif

.balign 4
machine_trap:
#if defined(TEST_bare_mem)
    csrr t0, mcause
    expect t0, 10
    csrr t0, mepc
    expect t0, 0x80200004
    expect s1, 1
    expect a0, 0x123456789abc
    /* MPRV with MPV=1 also uses the guest's Bare data view. */
    csrr t0, mstatus
    srli t0, t0, 39
    andi t0, t0, 1
    expect t0, 1
    li t1, 1 << 17
    csrs mstatus, t1
    ld t0, 8(a1)
    csrc mstatus, t1
    expect t0, 0x123456789abc
    j pass
#else
    j fail
#endif

.balign 8
guest_payload:
    ld a0, 8(a1)
    ecall

pass:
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

#if defined(TEST_bare_mem)
.section .data,"aw"
.balign 4096
host_pgd: .zero 4096
host_pmd: .zero 4096
#endif
