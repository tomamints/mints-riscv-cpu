/* Ordinary RAM only. Test one 256-byte scratch window selected by the fixture. */
.option norvc
.option norelax

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
    li s0, PMA_TEST_BASE

    /* Misaligned loads and stores across a 64-byte block boundary. */
    li t0, 0x5a
    sb t0, 60(s0)
    sb t0, 69(s0)
    li t0, 0x8234
    sh t0, 63(s0)
    lhu t1, 63(s0)
    check t1, 0x8234
    li t0, 0x89abcdef
    sw t0, 62(s0)
    lwu t1, 62(s0)
    check t1, 0x89abcdef
    li t0, 0x0123456789abcdef
    sd t0, 61(s0)
    ld t1, 61(s0)
    check t1, 0x0123456789abcdef
    lbu t1, 60(s0)
    check t1, 0x5a
    lbu t1, 69(s0)
    check t1, 0x5a

    /* Aligned word and doubleword atomics, plus a short LR/SC loop. */
    addi a1, s0, 0xa0
    li t0, 0x0000008a00000013
    sd t0, 0(a1)
    li t0, 7
    amoadd.w t1, t0, (a1)
    check t1, 19
    ld t1, 0(a1)
    check t1, 0x0000008a0000001a
    amoadd.d t1, t0, (a1)
    check t1, 0x0000008a0000001a
    li a2, 32
1:  lr.d t0, (a1)
    addi t0, t0, 1
    sc.d t1, t0, (a1)
    beqz t1, 2f
    addi a2, a2, -1
    bnez a2, 1b
    j fail
2:  ld t1, 0(a1)
    check t1, 0x0000008a00000022

    /* The tested window must also supply naturally aligned instruction fetch. */
    addi t2, s0, 0x80
    li t0, 0x05b00513 /* addi a0,zero,91 */
    sw t0, 0(t2)
    li t0, 0x00008067 /* ret */
    sw t0, 4(t2)
    fence.i
    jalr ra, 0(t2)
    check a0, 91

    li t1, 1
    j done
fail:
    li t1, 3
done:
    la t0, tohost
    sw t1, 0(t0)
    j done

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
