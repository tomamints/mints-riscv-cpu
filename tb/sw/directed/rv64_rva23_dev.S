/* Directed checks for supervisor timer control and cache-block operations. */
.option norvc
.option norelax

.macro expect reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro fault_at here, resume, cause, value
    la s0, \here
    la s1, \resume
    li s2, \cause
    mv s3, \value
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_trap
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 0x1f
    csrw pmpcfg0, t0

#if defined(TEST_zicboz)
    la a0, target
    li a1, -1
    addi a2, a0, -8
    addi a3, a0, CACHE_BLOCK_BYTES
    mv t0, a2
1:  sd a1, 0(t0)
    addi t0, t0, 8
    bleu t0, a3, 1b
    fence rw, rw
    ld t0, 0(a0)                      /* Warm the target in the D-cache. */
    bne t0, a1, fail
    addi a4, a3, -1                    /* Use the last byte, not the base. */
    .insn i 0x0f, 2, zero, a4, 4
    mv t0, a0
2:  ld t1, 0(t0)
    bnez t1, fail
    addi t0, t0, 8
    bltu t0, a3, 2b
    ld t0, 0(a2)
    bne t0, a1, fail
    ld t0, 0(a3)
    bne t0, a1, fail

    li a4, 0x10000007                   /* MMIO must not receive zero stores. */
    fault_at zero_io, zero_io_done, 7, a4
zero_io:
    .insn i 0x0f, 2, zero, a4, 4
    j fail
zero_io_done:
    la t0, sup_zero
    csrw mepc, t0
    li t0, 0x1800
    csrc mstatus, t0
    li t0, 0x800
    csrs mstatus, t0
    sd a1, 0(a0)
    mret
sup_zero:
    addi a4, a0, 3
    li t0, 0x0047200f                  /* cbo.zero (a4), exact mtval. */
    fault_at zero_disabled, zero_disabled_done, 2, t0
zero_disabled:
    .insn i 0x0f, 2, zero, a4, 4
    j fail
zero_disabled_done:
    ld t0, 0(a0)
    bne t0, a1, fail
    la s1, sup_zero_enabled
    li s2, 9
    ecall                              /* Ask M-mode to set menvcfg.CBZE. */
sup_zero_enabled:
    .insn i 0x0f, 2, zero, a4, 4
    ld t0, 0(a0)
    bnez t0, fail
    j pass

#elif defined(TEST_zicbom)
    la a0, target
    la a1, target + CACHE_BLOCK_BYTES
    li a2, 0x30000000                 /* DMA is a non-coherent RAM master. */
    li a3, 123
    sd a3, 0(a0)
    .insn i 0x0f, 2, zero, a0, 1      /* cbo.clean orders the posted store. */
    sd a0, 0x10(a2)
    sd a1, 0x18(a2)
    jal ra, dma_copy_word
    ld t0, 0(a1)
    bne t0, a3, fail                  /* DMA really saw the new data. */

    la a4, target - 8
    li a3, 456
    sd a3, 0(a4)
    fence rw, rw
    ld t0, 0(a0)                      /* Warm the destination before DMA. */
    expect t0, 123
    sd a4, 0x10(a2)
    sd a0, 0x18(a2)
    jal ra, dma_copy_word
    addi a5, a0, 7                    /* Operate on the containing block. */
    .insn i 0x0f, 2, zero, a5, 2      /* cbo.flush makes next load refill. */
    ld t0, 0(a0)
    bne t0, a3, fail

    li a3, 789
    sd a3, 0(a4)
    fence rw, rw
    jal ra, dma_copy_word
    .insn i 0x0f, 2, zero, a5, 0      /* cbo.inval must also discard the copy. */
    ld t0, 0(a0)
    bne t0, a3, fail
    j pass

dma_copy_word:
    li t0, 8
    sd t0, 0x20(a2)
    li t0, 3
    sd t0, 0(a2)
1:  ld t0, 8(a2)
    andi t1, t0, 1
    bnez t1, 1b
    expect t0, 2
    ret

#elif defined(TEST_ssnpm)
    la a0, pointer_data
    li a1, 0x7e00000000000000
    or a1, a1, a0                   /* 7 tag bits, Bare translation. */
    li s5, 0x12345678
    sd s5, 0(a0)
    li t0, (2 << 32)
    csrw 0x10a, t0
    li t1, (1 << 32)
    csrw 0x10a, t1                   /* Reserved PMM writes retain a legal setting. */
    csrr t1, 0x10a
    bne t1, t0, fail
    li s4, (1 << 17)                 /* MPRV with MPP=U uses the same user setting. */
    li t0, 0x1800
    csrc mstatus, t0
    csrs mstatus, s4
    ld t0, 0(a1)
    bne t0, s5, fail
    csrc mstatus, s4

    la t0, pointer_root
    li t1, 0x200000df                /* 1 GiB leaf for PA 0x80000000, U/R/W/X/A/D. */
    sd t1, 16(t0)                    /* Identity mapping, for code and user data. */
    li t2, 2064
    add t2, t2, t0
    sd t1, 0(t2)                     /* Same mapping in the upper Sv39 half. */
    srli t0, t0, 12
    li t1, (8 << 60)
    or t0, t0, t1
    csrw satp, t0
    fence rw, rw
    sfence.vma
    li t0, (3 << 32)
    csrw 0x10a, t0
    li t0, 0xabcdffc000000000
    or a2, a0, t0                    /* 16 tag bits, preserve the sign of bit 47. */
    csrs mstatus, s4                 /* Warm that normalized alias in the DTLB. */
    ld t1, 0(a2)
    bne t1, s5, fail
    csrc mstatus, s4
    li t0, (1 << 19)
    csrs mstatus, t0                  /* MXR disables masking, even with PMM on. */
    fault_at pointer_mxr, pointer_mxr_done, 13, a2
    csrs mstatus, s4
pointer_mxr:
    ld t1, 0(a2)
    j fail
pointer_mxr_done:
    li t0, (1 << 19) | 0x1800
    csrc mstatus, t0
    la t0, user_pointer
    csrw mepc, t0
    mret
user_pointer:
    ld t0, 0(a2)
    bne t0, s5, fail
    li s5, 0xabcdef
    sd s5, 0(a2)
    ld t0, 0(a0)
    bne t0, s5, fail
    j pass

#elif defined(TEST_zawrs)
    .word 0x00d00073                   /* WRS.NTO without an LR completes. */
    la a0, wrs_destination
    lr.d t0, (a0)
    rdcycle t1
    .word 0x01d00073                   /* WRS.STO waits briefly then retires. */
    rdcycle t2
    sub t2, t2, t1
    li t6, 16
    bltu t2, t6, fail

    /* Local STIE wakes WRS even with the global MIE bit clear. */
    li t0, 32
    csrs mie, t0
    csrci mstatus, 8
    li t0, 0x8000000000000000
    csrs 0x30a, t0
    rdtime t0
    addi t0, t0, 128
    csrw 0x14d, t0
    lr.d t0, (a0)
    .word 0x00d00073
    csrr t0, mip
    andi t0, t0, 32
    expect t0, 32
    li t0, -1
    csrw 0x14d, t0

    /* An enabled interrupt can also trap after WRS has already stalled. */
    li s6, 0
    li t0, 32
    csrs mie, t0
    csrsi mstatus, 8
    la s0, wrs_irq
    mv s1, s0
    li s2, 0x8000000000000005
    li s3, 0
    rdtime t0
    addi t0, t0, 1024
    csrw 0x14d, t0
    lr.d t0, (a0)
wrs_irq:
    .word 0x00d00073
    expect s6, 1
    csrw mie, zero

    /* Non-coherent DMA updates the last word of a delayed RAM copy. */
    li a2, 0x30000000
    la t0, wrs_source
    sd t0, 0x10(a2)
    sd a0, 0x18(a2)
    li t0, 256
    sd t0, 0x20(a2)
    addi a1, a0, 248
    lr.d t0, (a1)
    li t0, 3
    sd t0, 0(a2)
    .word 0x00d00073
    sc.d t0, zero, (a1)
    beqz t0, fail

    /* TW traps NTO to M, but not a bounded STO in lower privilege. */
    la t0, user_wrs
    csrw mepc, t0
    li t0, 0x1800
    csrc mstatus, t0
    li t0, (1 << 21)
    csrs mstatus, t0
    mret
user_wrs:
    lr.d t0, (a0)
    .word 0x01d00073
    li t0, 0x00d00073
    fault_at wrs_tw, pass, 2, t0
wrs_tw:
    .word 0x00d00073
    j fail

#elif defined(TEST_sstc)
    li t0, -1
    csrw 0x14d, t0                     /* M can use stimecmp with STCE=0. */
    li t1, 32
    csrs mip, t1
    csrr t2, mip
    andi t2, t2, 32
    expect t2, 32                      /* Legacy M-mode emulation still works. */
    li t0, 0x8000000000000000
    csrw 0x30a, t0
    csrr t1, 0x30a
    bne t1, t0, fail
    li t1, 32
    csrs mip, t1
    csrr t2, mip
    andi t2, t2, 32
    expect t2, 0                       /* STIP cannot be set via MIP now. */
    csrw 0x14d, zero
    csrc mip, t1
    csrr t2, mip
    andi t2, t2, 32
    expect t2, 32                      /* Nor cleared while the comparator is true. */
    li t0, -1
    csrw 0x14d, t0
    csrw mideleg, t1
    la t0, s_trap
    csrw stvec, t0
    la t0, s_timer
    csrw mepc, t0
    li t0, 0x1800
    csrc mstatus, t0
    li t0, 0x800
    csrs mstatus, t0
    mret
s_timer:
    li t0, 0x14d022f3                 /* csrr t0, stimecmp */
    fault_at no_tm, timer_enable, 2, t0
no_tm:
    csrr t0, 0x14d
    j fail
timer_enable:
    la s1, timer_enabled
    li s2, 9
    ecall
timer_enabled:
    csrr t0, 0x14d
    expect t0, -1
    li s4, 0
    csrw sip, zero
    li t0, 32
    csrs sie, t0
    csrsi sstatus, 2
    rdtime t0
    addi t0, t0, 64
    csrw 0x14d, t0
3:  beqz s4, 3b
    csrr t0, sip
    andi t0, t0, 32
    bnez t0, fail
    expect s4, 1
    j pass

.balign 4
s_trap:
    csrr t0, scause
    expect t0, 0x8000000000000005
    li t0, -1
    csrw 0x14d, t0
    addi s4, s4, 1
    sret
#else
#error Select a test
#endif

.balign 4
machine_trap:
    csrr t0, mcause
    bne t0, s2, fail
    li t1, 9
    beq t0, t1, machine_enable
    csrr t0, mepc
    bne t0, s0, fail
    csrr t0, mtval
    bne t0, s3, fail
#if defined(TEST_zawrs)
    bgez s2, machine_return
    li t0, -1
    csrw 0x14d, t0
    addi s6, s6, 1
#endif
    j machine_return
machine_enable:
#if defined(TEST_zicboz)
    li t0, 128
    csrs 0x30a, t0
#elif defined(TEST_sstc)
    csrsi mcounteren, 2
#endif
machine_return:
    csrw mepc, s1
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

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0

#if defined(TEST_zicboz) || defined(TEST_zicbom)
.section .data,"aw"
.balign CACHE_BLOCK_BYTES
.space CACHE_BLOCK_BYTES
target: .space CACHE_BLOCK_BYTES
.space CACHE_BLOCK_BYTES
#endif

#if defined(TEST_zawrs)
.section .data,"aw"
.balign 8
wrs_source: .space 256
wrs_destination: .space 256
#endif

#if defined(TEST_ssnpm)
.section .data,"aw"
.balign 4096
pointer_root: .space 4096
pointer_data: .dword 0
#endif
