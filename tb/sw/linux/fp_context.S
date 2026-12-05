#include <asm/unistd.h>

    .text
    .globl _start
_start:
    mv a0, sp
    call test_main
    li a7, __NR_exit
    ecall
1:  j 1b

    .globl lp64d_add
    .type lp64d_add, @function
lp64d_add:
    fadd.d fa0, fa0, fa1, rne
    ret

    .globl fp_exchange
    .type fp_exchange, @function
fp_exchange:
    /* Preserve the LP64D callee-saved FP registers and caller's FP environment. */
    addi sp, sp, -128
    .set save_off, 0
    .irp reg,8,9,18,19,20,21,22,23,24,25,26,27
        fsd f\reg, save_off(sp)
        .set save_off, save_off+8
    .endr
    frcsr t0
    sw t0, 96(sp)
    sd a1, 104(sp)  /* observed */
    sd a3, 112(sp)  /* inbound pipe */
    li t0, 'K'
    sb t0, 120(sp)

    .irp reg,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
        .if (\reg & 1)
            flw f\reg, (8*\reg)(a0)
        .else
            fld f\reg, (8*\reg)(a0)
        .endif
    .endr
    lw t0, 256(a0)
    fscsr t0

    /* No userspace code may write FPRs between the seed and the snapshot. */
    mv a0, a2
    addi a1, sp, 120
    li a2, 1
    li a7, __NR_write
    ecall
    li t0, 1
    bne a0, t0, .Lexchange_error
    ld a0, 112(sp)
    addi a1, sp, 120
    li a2, 1
    li a7, __NR_read
    ecall
    li t0, 1
    bne a0, t0, .Lexchange_error
    lbu t1, 120(sp)
    li t0, 'K'
    bne t1, t0, .Lexchange_error

    ld a1, 104(sp)
    .irp reg,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
        fsd f\reg, (8*\reg)(a1)
    .endr
    frcsr t0
    sw t0, 256(a1)
    li a0, 0
    j .Lexchange_return
.Lexchange_error:
    li a0, -1
.Lexchange_return:
    .set save_off, 0
    .irp reg,8,9,18,19,20,21,22,23,24,25,26,27
        fld f\reg, save_off(sp)
        .set save_off, save_off+8
    .endr
    lw t0, 96(sp)
    fscsr t0
    addi sp, sp, 128
    ret
