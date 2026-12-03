/* Positive and negative ISA reports. No feature inference from DT. */
.option norvc
.option norelax
.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    csrr s0, misa
    /* On these two configurations the extra architectural bits are exact. */
    li t0, ((1 << 21) | (1 << 7) | (1 << 5) | (1 << 3) | (1 << 1))
    and t1, s0, t0
#if EXPECT_DISCOVERY
    bne t1, t0, fail
#else
    bnez t1, fail
#endif

    li t0, (1 << 9)             /* Try to make VS nonzero. */
    csrs mstatus, t0
    csrr t1, mstatus
    and t1, t1, t0
#if EXPECT_DISCOVERY
    bne t1, t0, fail
    csrr t0, vlenb
    li t1, 16
    bne t0, t1, fail
    .word 0xc001f2d7             /* vsetivli t0, 3, e8, m1, tu, mu */
    li t1, 3
    bne t0, t1, fail
#else
    bnez t1, fail
    la s1, absent_vlenb
    la s2, resume_vlenb
    li s3, 0
absent_vlenb:
    csrr t0, vlenb
    j fail
resume_vlenb:
    li t1, 1
    bne s3, t1, fail
#endif
    li a0, 1
    j report
.balign 4
trap:
#if !EXPECT_DISCOVERY
    csrr t0, mcause
    li t1, 2
    bne t0, t1, fail
    csrr t0, mepc
    bne t0, s1, fail
    csrw mepc, s2
    addi s3, s3, 1
    mret
#endif
fail:
    li a0, 3
report:
    la t0, tohost
    sw a0, 0(t0)
    j report
.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
