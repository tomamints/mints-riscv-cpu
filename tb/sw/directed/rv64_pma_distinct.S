/* Simultaneously exercise pairs separated by 64 MiB in the discovery RAM. */
.option norvc
.option norelax
.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro write_sample base, tag
    li t0, \tag
    sd t0, 0(\base)
    li t0, ((\tag << 20) | 0x513) /* addi a0,zero,tag */
    sw t0, 8(\base)
    li t0, 0x00008067 /* ret */
    sw t0, 12(\base)
.endm

.macro check_sample base, tag
    ld t1, 0(\base)
    check t1, \tag
    jalr ra, 8(\base)
    check a0, \tag
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
    /* Identical low address bits within each pair select the same cache set. */
    li s0, 0x80040000
    li s1, 0x84040000
    li s2, 0x83ffff00
    li s3, 0x87ffff00
    write_sample s0, 0x101
    write_sample s1, 0x202
    write_sample s2, 0x303
    write_sample s3, 0x404
    fence rw,rw
    fence.i
    check_sample s0, 0x101
    check_sample s1, 0x202
    check_sample s2, 0x303
    check_sample s3, 0x404
    li t1, 1
    j report
fail:
    li t1, 3
report:
    la t0, tohost
    sw t1, 0(t0)
    j report
.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
.globl fromhost
fromhost: .dword 0
