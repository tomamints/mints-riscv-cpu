// A DMA copy races normal instruction-cache refills. Both the original
// and replacement instructions are ordinary register-only operations.
.option norvc
.option norelax
.section .text.init,"ax"
#ifdef FETCH16
#define OLD0 -13
#define OLD1 14
#define NEW0 9
#define NEW1 -10
#else
#define OLD0 0x123
#define OLD1 0x234
#define NEW0 0x456
#define NEW1 0x567
#define NEW_BASE 16
#endif
.globl _start, fetch_targets, fetch_replacement, fetch_race_begin, fetch_race_end
_start:
    la t0, fail
    csrw mtvec, t0
#ifndef FETCH16
    li s5, NEW_BASE
#endif
    la s0, fetch_targets
    jalr ra, s0, 0
    li t0, OLD0
    bne a0, t0, fail
    li t0, OLD1
    bne a1, t0, fail

    li s1, 0x30000000
    la t0, fetch_replacement
    sd t0, 0x10(s1)
    sd s0, 0x18(s1)
    li t0, 512
    sd t0, 0x20(s1)
    fence iorw, iorw
    li t0, 3
    sd t0, 0(s1)
    fence iorw, iorw

fetch_race_begin:
    addi s2, s0, 448
    li s3, 8
    // Sweep back towards the first updated line. The fence drops cached
    // copies but does not itself wait for the independent DMA engine.
1:  fence.i
    jalr ra, s2, 0
    li t0, OLD0
    beq a0, t0, 2f
    li t0, NEW0
    bne a0, t0, fail
2:  li t0, OLD1
    beq a1, t0, 3f
    li t0, NEW1
    bne a1, t0, fail
3:  addi s2, s2, -64
    addi s3, s3, -1
    bnez s3, 1b
fetch_race_end:
    ld t0, 8(s1)
    andi t1, t0, 4
    bnez t1, fail
    andi t0, t0, 2
    beqz t0, fetch_race_end

    fence iorw, iorw
    fence.i
    mv s2, s0
    li s3, 8
4:  jalr ra, s2, 0
    li t0, NEW0
    bne a0, t0, fail
    li t0, NEW1
    bne a1, t0, fail
    addi s2, s2, 64
    addi s3, s3, -1
    bnez s3, 4b

    li a0, 1
    j report
fail:
    li a0, 3
report:
    la t0, tohost
    sw a0, 0(t0)
5:  j 5b

.macro slot r0, r1, replacement=0
.Lslot\@:
#ifdef FETCH16
    .option push
    .option rvc
    c.li a0, \r0
    c.li a1, \r1
    c.jr ra
    .option pop
#else
    .if \replacement
    // Change both 16-bit parcels. A mixed word must not decode as
    // either complete ADDI, even though the opcode is unchanged.
    addi a0, s5, \r0 - NEW_BASE
    addi a1, s5, \r1 - NEW_BASE
    .else
    addi a0, zero, \r0
    addi a1, zero, \r1
    .endif
    jalr zero, ra, 0
#endif
    .zero 64-(.-.Lslot\@)
.endm
.balign 64
fetch_targets:
    .rept 8
    slot OLD0, OLD1
    .endr
fetch_replacement:
    .rept 8
    slot NEW0, NEW1, 1
    .endr

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
