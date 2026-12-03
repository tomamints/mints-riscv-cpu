/* The configuration stage does not claim V or execute vector data instructions. */
.option norvc
.option norelax
.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm
.macro illegal here, resume
    la s0, \here
    la s1, \resume
    lwu s2, 0(s0)
    li s3, 0
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    csrr t0, misa
    li t1, (1 << 21)
    and t0, t0, t1
#if EXPECT_MISA_V
    beqz t0, fail
#else
    bnez t0, fail
#endif

    illegal off_csr, after_off_csr
off_csr:
    csrr t0, vlenb
    j fail
after_off_csr:
    check s3, 1
    illegal off_set, after_off_set
off_set:
    vsetivli t0, 3, e8, m1, ta, ma
    j fail
after_off_set:
    check s3, 1
    li t0, (1 << 9)
    csrs mstatus, t0
    csrr t0, vlenb
    check t0, 16
    csrr t0, vtype
    check t0, (1 << 63)
    csrr t0, vl
    check t0, 0

    vsetivli t0, 3, e8, m1, ta, ma
    addi t1, t0, 1                     /* Check the integer result hazard. */
    check t1, 4
    csrr t0, vtype
    check t0, 0xc0
    vsetvli zero, zero, e16, m2, tu, mu /* Same VLMAX, keep VL=3. */
    csrr t0, vl
    check t0, 3
    csrr t0, vtype
    check t0, 9

    vsetvli t0, zero, e8, m8, ta, ma    /* VLMAX=128. */
    check t0, 128
    li t1, 0x4f                        /* e16,mf2,ta,mu. */
    vsetvl t0, zero, t1
    check t0, 4
    csrr t0, vtype
    check t0, 0x4f
    li t1, 0
    vsetvli t0, t1, e64, m1, ta, ma
    check t0, 0
    vsetivli t0, 31, e64, m1, ta, ma
    check t0, 2

    li t1, -1
    csrw vstart, t1
    csrr t0, vstart
    check t0, 127
    vsetivli t0, 1, e16, m1, tu, mu
    csrr t0, vstart
    check t0, 0
    csrwi vcsr, 7
    csrr t0, vxrm
    check t0, 3
    csrr t0, vxsat
    check t0, 1
    csrwi vxrm, 1
    csrwi vxsat, 0
    csrr t0, vcsr
    check t0, 2
    csrr t0, mstatus
    srli t1, t0, 63
    check t1, 1
    srli t1, t0, 9
    andi t1, t1, 3
    check t1, 3

    vsetvli t0, zero, e8, mf8, tu, mu  /* Smallest supported LMUL. */
    check t0, 2
    vsetvli zero, zero, e8, m1, tu, mu /* x0/x0 may not change VLMAX. */
    csrr t0, vtype
    check t0, (1 << 63)
    li t1, 0x100                       /* A reserved vtype bit. */
    vsetvl t0, zero, t1
    check t0, 0
    csrr t0, vtype
    check t0, (1 << 63)
    csrr t0, vl
    check t0, 0

    illegal vl_write, after_vl_write
vl_write:
    csrwi vl, 1
    j fail
after_vl_write:
    check s3, 1
    vsetivli t0, 1, e8, m1, ta, ma
    illegal vector_add, after_vector_add
vector_add:
#if EXPECT_VECTOR_INT
    .word 0x5e10b0d7                /* vmv.v.i requires the reserved vs2 field to be zero. */
#else
    vadd.vv v1, v2, v3
#endif
    j fail
after_vector_add:
    check s3, 1
    csrr t0, vl
    check t0, 1
    j pass

.balign 4
trap:
    csrr t0, mcause
    check t0, 2
    csrr t0, mepc
    bne t0, s0, fail
    csrr t0, mtval
    bne t0, s2, fail
    li s3, 1
    csrw mepc, s1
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

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
