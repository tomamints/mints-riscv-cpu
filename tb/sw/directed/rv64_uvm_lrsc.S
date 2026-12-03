// Boot in M-mode with the ordinary test ROM. All measured destinations are RAM.
.option norvc
.option norelax
.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    li a2, 0x30000000
    la s0, lrsc_word
#ifdef TEST_word
    addi s0, s0, 4
#endif
    li s1, 0xf
    li s2, 32

#if defined(TEST_overlap) || defined(TEST_adjacent)
    // Deliberately unconstrained: the ordered MMIO accesses let a real DMA
    // write complete after the LR but before the first SC.
    la t0, dma_source
    sd t0, 0x10(a2)
#ifdef TEST_adjacent
    la t0, adjacent_word
#else
    la t0, lrsc_word
#endif
    sd t0, 0x18(a2)
    li t0, 8
    sd t0, 0x20(a2)
.globl overlap_lr
overlap_lr:
#ifdef TEST_word
    lr.w a0, (s0)
#else
    lr.d a0, (s0)
#endif
    li t0, 5
    li gp, 3
    bne a0, t0, fail
    jal ra, start_dma
    jal ra, wait_dma
#ifdef TEST_adjacent
    // A successful identical-value write leaves the constrained loops
    // below on the same initial value as the quiet case.
    li s1, 5
#endif
.globl overlap_sc
overlap_sc:
#ifdef TEST_word
    sc.w a0, s1, (s0)
#else
    sc.d a0, s1, (s0)
#endif
    li gp, 5
#ifdef TEST_adjacent
    bnez a0, fail
    li t0, 5
#else
    beqz a0, fail
    li t0, 42
#endif
#ifdef TEST_word
    lwu t1, (s0)
#else
    ld t1, (s0)
#endif
    li gp, 7
    bne t1, t0, fail
#ifdef TEST_overlap
    li s2, 1
#endif
#elif defined(TEST_disjoint)
    // A disjoint copy supplies traffic but does not touch the reservation set.
    la t0, dma_source
    sd t0, 0x10(a2)
    la t0, dma_disjoint
    sd t0, 0x18(a2)
    li t0, 512
    sd t0, 0x20(a2)
    jal ra, start_dma
#endif

    // No loads, stores, fences, CSRs, or inner backward branches.
    // The four instructions from LR through the retry branch are contiguous.
.globl loop_lr, loop_sc
loop_round:
    .balign 16
loop_lr:
#ifdef TEST_word
    lr.w.aq a0, (s0)
#else
    lr.d.aq a0, (s0)
#endif
    addi a1, a0, 1
loop_sc:
#ifdef TEST_word
    sc.w.rl t0, a1, (s0)
#else
    sc.d.rl t0, a1, (s0)
#endif
    bnez t0, loop_lr
    addi s2, s2, -1
    bnez s2, loop_round

    // A successful SC also consumes the reservation.
.globl consumed_sc
consumed_sc:
#ifdef TEST_word
    sc.w a0, s1, (s0)
#else
    sc.d a0, s1, (s0)
#endif
    li gp, 9
    beqz a0, fail
#ifdef TEST_disjoint
    jal ra, wait_dma
#endif
    la t0, lrsc_word
    ld t1, (t0)
#ifdef TEST_overlap
#ifdef TEST_word
    li t2, 0x0000002b0000002a  // Keep the low word from the DMA write.
#else
    li t2, 43
#endif
#else
#ifdef TEST_word
    li t2, 0x0000002501234567  // Keep the original low word.
#else
    li t2, 37
#endif
#endif
    li gp, 11
    bne t1, t2, fail
    li gp, 1
fail:
    fence rw, rw
    la t0, tohost
    sw gp, 0(t0)
1:  j 1b

start_dma:
    li t0, 3
    fence iorw, iorw
    sd t0, 0(a2)
    fence iorw, iorw
    ret

wait_dma:
    ld t0, 8(a2)
    andi t1, t0, 4
    li gp, 13
    bnez t1, fail
    andi t0, t0, 2
    beqz t0, wait_dma
    fence iorw, iorw
    ret

.balign 4
trap:
    li gp, 15
    j fail

.balign 64
.globl lrsc_word, dma_disjoint, adjacent_word
lrsc_word:
#ifdef TEST_word
    .dword 0x0000000501234567
#else
    .dword 5
#endif
adjacent_word:
    .dword 0
.balign 64
dma_source:
#ifdef TEST_word
    .dword 0x0000002a0000002a
#else
    .dword 42
#endif
    .fill 63, 8, 42
.balign 64
dma_disjoint:
    .fill 64, 8, 0

.section .tohost,"aw"
.balign 8
.globl tohost
tohost:
    .dword 0
