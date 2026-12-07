/* A split ordinary vector element must not access beyond qualifying RAM. */
.option norvc
.option norelax
.equ LAST_BEAT, 0x87fffff8
.equ AFTER_RAM, 0x88000000
.equ SENTINEL, 0x0123456789abcdef

.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    csrw mie, zero
    li t0, 1 << 9
    csrs mstatus, t0
    li s0, LAST_BEAT
    addi s1, s0, 5
    li s2, SENTINEL
    sd s2, 0(s0)
    vsetivli zero, 1, e64, m1, tu, mu
    vmv.v.i v8, 7
    li s3, 5
    la s4, bad_load
bad_load:
    vle64.v v8, (s1)
    j fail
after_load:
    csrr t0, vstart
    bnez t0, fail
    vmv.x.s t0, v8
    addi t0, t0, -7
    bnez t0, fail
    li s3, 7
    la s4, bad_store
bad_store:
    vse64.v v8, (s1)
    j fail
after_store:
    fence rw, rw
    ld t0, 0(s0)
    bne t0, s2, fail
    li a0, 1
    j report

.balign 4
trap:
    csrr t0, mcause
    bne t0, s3, fail
    csrr t0, mepc
    bne t0, s4, fail
    csrr t0, mtval
    li t1, AFTER_RAM
    bne t0, t1, fail
    csrr t0, vstart
    bnez t0, fail
    li t0, 5
    beq s3, t0, load_fault
    la t0, after_store
    j resume
load_fault:
    la t0, after_load
resume:
    csrw mepc, t0
    mret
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
