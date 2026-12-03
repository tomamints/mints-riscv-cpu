// Timer assertion must overlap an outstanding vector element access; the
// separate RTL probe checks that stimulus rather than assuming it happened.
#ifndef IRQ_LEAD
#define IRQ_LEAD 500
#endif
.option norvc
.option norelax
.section .text.init,"ax"
.globl _start, vector_access, after_vector, handler_entry
_start:
    la t0, handler_entry
    csrw mtvec, t0
    li t0, 0x200
    csrs mstatus, t0                    // VS=Initial
    li s0, 0x02004000                  // ACLINT mtimecmp
    li t0, -1
    sd t0, 0(s0)
    li t0, 128
    csrw mie, t0
    csrsi mstatus, 8
    li s1, 0                           // Count delivered timer interrupts
    li s3, 64
    vsetvli t0, zero, e64, m8, tu, mu
    li t1, 16
    bne t0, t1, fail
#ifdef TEST_STORE
    la s2, destination
    vid.v v8
    vadd.vi v8, v8, 1
#else
    la s2, source
    vmv.v.i v8, 0
#endif
    .balign 64
    rdtime t0
    addi t0, t0, IRQ_LEAD
    sd t0, 0(s0)
vector_access:
#ifdef TEST_STORE
    vsse64.v v8, (s2), s3
#else
    vlse64.v v8, (s2), s3
#endif
after_vector:
    // This instruction must execute only after the interrupt and mret.
    li t0, 1
    bne s1, t0, fail
    csrr t0, vstart
    bnez t0, fail
#ifndef TEST_STORE
    la s2, scratch
    vse64.v v8, (s2)
    li s3, 8
#endif
    fence rw, rw
    li t0, 1
    li t1, 17
check_result:
    ld t2, 0(s2)
    bne t2, t0, fail
#ifdef TEST_STORE
    ld t2, 8(s2)
    li t3, 0x5aa55aa55aa55aa5
    bne t2, t3, fail
#endif
    add s2, s2, s3
    addi t0, t0, 1
    bne t0, t1, check_result
    li a0, 1
    j report

.balign 4
handler_entry:
    csrr t0, mcause
    li t1, 0x8000000000000007
    bne t0, t1, fail
    csrr t0, mepc
    la t1, after_vector
    bne t0, t1, fail
    csrr t0, vstart
    bnez t0, fail
    bnez s1, fail
    addi s1, s1, 1
    li t0, -1
    sd t0, 0(s0)
    mret

fail:
    li a0, 3
report:
    la t0, tohost
    sw a0, 0(t0)
1:  j 1b

.balign 64
.globl source, destination
source:
    .set value, 1
    .rept 16
    .dword value
    .zero 56
    .set value, value + 1
    .endr
destination:
    .rept 16
    .dword 0, 0x5aa55aa55aa55aa5
    .zero 48
    .endr
scratch:
    .zero 128

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
