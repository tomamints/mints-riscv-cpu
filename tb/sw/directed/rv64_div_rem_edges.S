/* Directed signed/unsigned division pairs. Each row checks that W
 * operations ignore upper source bits and sign-extend their result.
 */
.option norvc
.option norelax

.macro expect op, value
    \op t2, t0, t1
    li t3, \value
    bne t2, t3, failed
.endm

.macro pair a,b,ds,rs,du,ru,dws,rws,dwu,rwu
    li t0, \a
    li t1, \b
    expect div,   \ds
    expect rem,   \rs
    expect divu,  \du
    expect remu,  \ru
    expect divw,  \dws
    expect remw,  \rws
    expect divuw, \dwu
    expect remuw, \rwu
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, failed
    csrw mtvec, t0
    /* zeros */
    pair 0x0, 0x0, 0xffffffffffffffff, 0x0, 0xffffffffffffffff, 0x0, 0xffffffffffffffff, 0x0, 0xffffffffffffffff, 0x0
    /* nonzero over zero */
    pair 0x8765432187654321, 0x0, 0xffffffffffffffff, 0x8765432187654321, 0xffffffffffffffff, 0x8765432187654321, 0xffffffffffffffff, 0xffffffff87654321, 0xffffffffffffffff, 0xffffffff87654321
    /* signed XLEN overflow */
    pair 0x8000000000000000, 0xffffffffffffffff, 0x8000000000000000, 0x0, 0x0, 0x8000000000000000, 0x0, 0x0, 0x0, 0x0
    /* signed W overflow */
    pair 0x1908000080000000, 0xabc00000ffffffff, 0x0, 0x1908000080000000, 0x0, 0x1908000080000000, 0xffffffff80000000, 0x0, 0x0, 0xffffffff80000000
    /* negative dividend */
    pair 0xffffffffffffffed, 0x5, 0xfffffffffffffffd, 0xfffffffffffffffc, 0x333333333333332f, 0x2, 0xfffffffffffffffd, 0xfffffffffffffffc, 0x3333332f, 0x2
    /* negative divisor */
    pair 0x13, 0xfffffffffffffffb, 0xfffffffffffffffd, 0x4, 0x0, 0x13, 0xfffffffffffffffd, 0x4, 0x0, 0x13
    /* two negative operands */
    pair 0xffffffffffffffed, 0xfffffffffffffffb, 0x3, 0xfffffffffffffffc, 0x0, 0xffffffffffffffed, 0x3, 0xfffffffffffffffc, 0x0, 0xffffffffffffffed
    /* W-only zero divisor */
    pair 0xffffffff00000001, 0x98abcdef00000000, 0x0, 0xffffffff00000001, 0x1, 0x6754321000000001, 0xffffffffffffffff, 0x1, 0xffffffffffffffff, 0x1
    /* unsigned high dividend */
    pair 0xffffffffffffffff, 0x2, 0x0, 0xffffffffffffffff, 0x7fffffffffffffff, 0x1, 0x0, 0xffffffffffffffff, 0x7fffffff, 0x1
    /* large positive operands */
    pair 0x7fffffffffffffff, 0x4000000000000000, 0x1, 0x3fffffffffffffff, 0x1, 0x3fffffffffffffff, 0xffffffffffffffff, 0xffffffffffffffff, 0xffffffffffffffff, 0xffffffffffffffff
    /* unsigned W sign-extension on quotient */
    pair 0xffffffffffffffff, 0x3, 0x0, 0xffffffffffffffff, 0x5555555555555555, 0x0, 0x0, 0xffffffffffffffff, 0x55555555, 0x0
    /* positive division */
    pair 0x13, 0x5, 0x3, 0x4, 0x3, 0x4, 0x3, 0x4, 0x3, 0x4
    li a0, 1
    j report
failed:
    li a0, 3
report:
    la t0, tohost
    sw a0, 0(t0)
1:  j 1b

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
