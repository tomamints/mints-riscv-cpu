/* Start a finite DMA burst before, not inside, a constrained LR/SC loop.
 * Sweep DMA length and entry delay until an actual failed SC is retried.
 * Width: 0 = doubleword, 1 = low word, 2 = high word.
 * TEST_GUEST runs the loop on a distinct VA in VS under active Sv39x4.
 */
.option norvc
.option norelax
#if !defined(TEST_WIDTH) || TEST_WIDTH < 0 || TEST_WIDTH > 2
#error Invalid LR/SC operand width
#endif

.equ DMA, 0x30000000
.equ TRIES, 8
.equ BEATS, 16
.equ ENTRY_DELAYS, 24
#if TEST_WIDTH == 0
.equ FIRST, 5
.equ DMA_VALUE, 42
#else
.equ FIRST, 0x0000000500000005
.equ DMA_VALUE, 0x0000002a0000002a
#endif

.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    csrw mie, zero
#if TEST_GUEST
    csrw medeleg, zero
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31

    la t0, vs_root
    li t1, 0xcf
    sd t1, 0(t0)                    /* Identity MMIO superpage. */
    li t1, ((0x80000000 >> 2) | 0xcf)
    sd t1, 8(t0)                    /* Distinct VA for LR/SC. */
    sd t1, 16(t0)                   /* Identity code and test data. */
    srli t0, t0, 12
    li t1, 1 << 63
    or t0, t0, t1
    csrw vsatp, t0
    la t0, g_root
    li t1, 0xdf
    sd t1, 0(t0)
    li t1, ((0x80000000 >> 2) | 0xdf)
    sd t1, 16(t0)                   /* Both GPA regions accessible. */
    fence rw, rw
    srli t0, t0, 12
    li t1, 1 << 63
    or t0, t0, t1
    csrw hgatp, t0
    hfence.gvma zero, zero
    hfence.vvma zero, zero
    li t0, (1 << 39) | (1 << 11)
    csrw mstatus, t0
    la t0, enter
    csrw mepc, t0
    mret
#endif
enter:
    li s1, DMA
    la s2, dma_destination
    la s3, dma_source
    li s4, 1
    li s5, 0

trial:
    slli t0, s4, 3
    add s6, s2, t0
    addi s6, s6, -8
    li t1, FIRST
    sd t1, 0(s6)
#if TEST_WIDTH == 2
    addi s0, s6, 4
#else
    mv s0, s6
#endif
#if TEST_GUEST
    li t1, 0x40000000
    sub s0, s0, t1
    sfence.vma s0, zero             /* Cold VS translation before the LR. */
#endif
    sd s3, 0x10(s1)
    sd s2, 0x18(s1)
    sd t0, 0x20(s1)
    li a3, TRIES
    li t0, 3
    fence iorw, iorw
    sd t0, 0(s1)
    mv t1, s5
    beqz t1, loop_lr
1:  addi t1, t1, -1
    bnez t1, 1b

    .balign 64
.globl loop_lr, loop_sc, loop_end
loop_lr:
#if TEST_WIDTH == 0
    lr.d.aq a0, (s0)
#else
    lr.w.aq a0, (s0)
#endif
    addi a1, a0, 1
    .rept 10
    nop
    .endr
loop_sc:
#if TEST_WIDTH == 0
    sc.d.rl a4, a1, (s0)
#else
    sc.w.rl a4, a1, (s0)
#endif
    beqz a4, loop_end
    addi a3, a3, -1
    bnez a3, loop_lr
loop_end:
    bnez a4, fail

    // A single burst has a finite end. Check the actual final contents
    // and count a retry only when the loop itself observed a nonzero SC.
1:  ld t0, 8(s1)
    andi t1, t0, 4
    bnez t1, fail
    andi t0, t0, 2
    beqz t0, 1b
    fence iorw, iorw
    ld t2, 0(s6)
    li t0, 42
    beq a0, t0, dma_before_success
    li t0, 5
    bne a0, t0, fail
    li t0, TRIES
    bne a3, t0, fail
    li t0, DMA_VALUE
    bne t2, t0, fail
    j next_trial

dma_before_success:
#if TEST_WIDTH == 0
    li t0, 43
#elif TEST_WIDTH == 1
    li t0, 0x0000002a0000002b
#else
    li t0, 0x0000002b0000002a
#endif
    bne t2, t0, fail
    li t0, TRIES
    bne a3, t0, passed

next_trial:
    addi s5, s5, 1
    li t0, ENTRY_DELAYS
    bltu s5, t0, trial
    li s5, 0
    addi s4, s4, 1
    li t0, BEATS
    bleu s4, t0, trial
    // No retry was reached: a lucky schedule is not evidence.
    j fail

.balign 4
trap:
fail:
    li a0, 3
    j report
passed:
    li a0, 1
report:
    fence rw, rw
    la t0, tohost
    sw a0, 0(t0)
halt:
    j halt

.balign 64
.globl dma_source, dma_destination
dma_source:
    .rept BEATS
    .dword DMA_VALUE
    .endr
.balign 64
dma_destination:
    .zero 8 * BEATS

#if TEST_GUEST
.section .bss,"aw",@nobits
.balign 4096
vs_root: .zero 4096
.balign 16384
g_root: .zero 16384
#endif

.section .tohost,"aw",@progbits
.balign 8
.globl tohost
tohost: .dword 0
