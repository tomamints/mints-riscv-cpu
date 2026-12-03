.option norvc
.option norelax
.section .text.init,"ax"
.globl _start, amo_target
_start:
    la t0, fail
    csrw mtvec, t0
    la s0, amo_target
#ifdef AMO_RACE
    // Independently committed DMA and an AMO of the same word must give
    // one of the two serial results, not a lost DMA write.
    li s1, 0x30000000
    la t0, dma_source
    sd t0, 0x10(s1)
    sd s0, 0x18(s1)
    li t0, 512
    sd t0, 0x20(s1)
    fence iorw, iorw
    li t0, 3
    sd t0, 0(s1)
    fence iorw, iorw
    la s2, old_values
    li s3, 64
    li s4, 1
.globl amo_race_instruction
1:
amo_race_instruction:
    amoadd.d.aqrl t0, s4, (s0)
    sd t0, 0(s2)
    addi s0, s0, 8
    addi s2, s2, 8
    addi s3, s3, -1
    bnez s3, 1b
2:  ld t0, 8(s1)
    andi t1, t0, 4
    bnez t1, fail
    andi t0, t0, 2
    beqz t0, 2b
    fence iorw, iorw
    la s0, amo_target
    la s2, old_values
    li s3, 64
    li t2, 5
    li t3, 42
    li t4, 43
3:  ld t0, 0(s2)
    ld t1, 0(s0)
    beq t0, t2, 4f
    bne t0, t3, fail
    bne t1, t4, fail
    j 5f
4:  bne t1, t3, fail
5:  addi s0, s0, 8
    addi s2, s2, 8
    addi s3, s3, -1
    bnez s3, 3b
#else
    .macro exercise op, original, operand, result
#ifdef AMO_WORD
    li t0, ((\original << 32) | 0x01234567)
#else
    li t0, \original
#endif
    sd t0, 0(s0)
    fence rw, rw
    li t1, \operand
#ifdef AMO_WORD
    addi t2, s0, 4
    \op\().w.aqrl t3, t1, (t2)
#else
    \op\().d.aqrl t3, t1, (s0)
#endif
    li t4, \original
    bne t3, t4, fail
    fence rw, rw
    ld t3, 0(s0)
#ifdef AMO_WORD
    li t4, ((\result << 32) | 0x01234567)
#else
    li t4, \result
#endif
    bne t3, t4, fail
    addi s0, s0, 8
    .endm
    exercise amoswap, 7, 5, 5
    exercise amoadd, 7, 5, 12
    exercise amoxor, 7, 5, 2
    exercise amoand, 7, 5, 5
    exercise amoor, 7, 8, 15
    exercise amomin, -3, 4, -3
    exercise amomax, -3, 4, 4
    exercise amominu, -3, 4, 4
    exercise amomaxu, -3, 4, -3
#endif
    li a0, 1
    j report
fail:
    li a0, 3
report:
    la t0, tohost
    sw a0, 0(t0)
6:  j 6b

.balign 64
amo_target:
#ifdef AMO_RACE
    .fill 64, 8, 5
dma_source:
    .fill 64, 8, 42
old_values:
    .fill 64, 8, 0
#else
    .fill 9, 8, 0
#endif

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
