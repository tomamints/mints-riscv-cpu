/* Check B width rules, Zcb expansion, and nearby non-B encodings. */
.option norvc
.option norelax

.macro expect reg, value
    li t6, \value
    bne \reg, t6, fail
.endm
.macro trap_at fault, resume
    la s10, \fault
    la s11, \resume
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    li s10, 0
    csrr t0, misa
    andi t0, t0, 2
#if EXPECT_BITMANIP
    expect t0, 2
    csrci misa, 2
    csrr t0, misa
    andi t0, t0, 2
    expect t0, 2

    li t0, 0x12340000ffffffff
    li t1, 1
    add.uw t2, t0, t1
    expect t2, 0x100000000
    sh3add.uw t2, t0, t1
    expect t2, 0x7fffffff9
    slli.uw t2, t0, 63
    expect t2, 0x8000000000000000

    clz t2, zero
    expect t2, 64
    ctzw t2, zero
    expect t2, 32
    clzw t2, t1
    expect t2, 31
    cpopw t2, t0
    expect t2, 32
    roriw t2, t1, 1
    expect t2, 0xffffffff80000000
    rori t2, t1, 63
    expect t2, 2
    ror t2, t0, zero
    bne t2, t0, fail

    bseti t0, zero, 63
    expect t0, 0x8000000000000000
    li t1, -1
    bext t2, t0, t1
    expect t2, 1
    bclr t2, t0, t1
    bnez t2, fail
    binvi t2, t0, 63
    bnez t2, fail

    la s1, scratch
    .option push
    .option rvc
    c.lbu s0, 1(s1)
    .option pop
    expect s0, 0x7f
    .option push
    .option rvc
    c.lbu s0, 2(s1)
    .option pop
    expect s0, 0xff
    .option push
    .option rvc
    c.lhu s0, 2(s1)
    .option pop
    expect s0, 0x80ff
    .option push
    .option rvc
    c.lh s0, 2(s1)
    .option pop
    expect s0, 0xffffffffffff80ff
    li s0, 0x12345678
    .option push
    .option rvc
    c.sb s0, 1(s1)
    c.sh s0, 2(s1)
    .option pop
    lwu t0, 0(s1)
    expect t0, 0x56787811
    li s0, -2
    li s1, 5
    .option push
    .option rvc
    c.mul s0, s1
    c.zext.w s0
    .option pop
    expect s0, 0x00000000fffffff6

    /* packw with nonzero rs2 is Zbkb, not the B form of zext.h. */
    trap_at packw, after_packw
packw:
    .word 0x08b542bb
    j fail
after_packw:
    trap_at reserved_csh, pass
reserved_csh:
    .2byte 0x8de8
    j fail
#else
    bnez t0, fail
    trap_at b_off, after_b_off
b_off:
    sh2add t0, a0, a1
    j fail
after_b_off:
    trap_at zcb_off, pass
zcb_off:
    .2byte 0x81c8
    j fail
#endif

.option push
.option rvc
.balign 4
.option pop
trap:
    beqz s10, fail
    csrr t0, mepc
    bne t0, s10, fail
    csrr t0, mcause
    expect t0, 2
    lhu t1, 0(s10)
    andi t0, t1, 3
    li t2, 3
    bne t0, t2, 1f
    lhu t2, 2(s10)
    slli t2, t2, 16
    or t1, t1, t2
1:  csrr t0, mtval
    bne t0, t1, fail
    li s10, 0
    csrw mepc, s11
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

.balign 8
scratch: .dword 0xfeed000080ff7f11

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
