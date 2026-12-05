/* Single-hart discovery fixture for direct vectors, CSR readback and ECALL. */
.option norvc
.option norelax

.equ VSTVEC, 0x205
.equ VSATP, 0x280
.equ HCOUNTEREN, 0x606
.equ HGATP, 0x680
.equ COUNTERS, 0x78 /* Four nonconstant HPM counters in the discovery build. */

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro rw_roundtrip csr, value
    li t0, \value
    csrw \csr, t0
    csrr t1, \csr
    bne t0, t1, fail
.endm

.section .text.init,"ax"
.globl _start
_start:
    li s0, 0
    la t0, machine_trap
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 0x1f
    csrw pmpcfg0, t0
    li t0, (1 << 8)
    csrw medeleg, t0
    csrw mie, zero
    csrw satp, zero
    li t0, COUNTERS
    csrw mcounteren, t0
    csrw mcountinhibit, t0
    /* Prove each checked enable bit belongs to a nonconstant counter. */
    rw_roundtrip 0xb03, 0x31
    rw_roundtrip 0xb04, 0x42
    rw_roundtrip 0xb05, 0x53
    rw_roundtrip 0xb06, 0x64
    la t0, supervisor
    csrw mepc, t0
    li t0, 0x1800
    csrc mstatus, t0
    li t0, 0x800
    csrs mstatus, t0
    mret

supervisor:
    /* Direct mode must preserve the base, including bit 2 and sign bits. */
    rw_roundtrip stvec, 0x80000104
    rw_roundtrip stvec, 0xffffffc000000104
    rw_roundtrip VSTVEC, 0x80000204
    csrr t0, stvec
    check t0, 0xffffffc000000104
    rw_roundtrip VSTVEC, 0xffffffc000000204

    csrr t0, 0xc03
    check t0, 0x31
    csrr t0, 0xc04
    check t0, 0x42
    csrr t0, 0xc05
    check t0, 0x53
    csrr t0, 0xc06
    check t0, 0x64

    /* Walk complementary patterns to check each enable bit and bank. */
    li t0, 8
    li t4, (1 << 7)
    li t5, COUNTERS
1:
    xor t2, t5, t0
    csrw scounteren, t0
    csrw HCOUNTEREN, t2
    csrr t1, scounteren
    bne t0, t1, fail
    csrr t1, HCOUNTEREN
    bne t2, t1, fail
    csrs HCOUNTEREN, t0
    csrr t1, HCOUNTEREN
    bne t5, t1, fail
    csrc HCOUNTEREN, t2
    csrs scounteren, t2
    csrr t1, scounteren
    bne t5, t1, fail
    csrc scounteren, t0
    csrr t1, scounteren
    bne t2, t1, fail
    csrr t1, HCOUNTEREN
    bne t0, t1, fail
    slli t0, t0, 1
    bne t0, t4, 1b
    rw_roundtrip scounteren, 0
    rw_roundtrip HCOUNTEREN, 0

    /* For this implementation the matching supported modes are Bare and Sv39/x4. */
    rw_roundtrip VSATP, 0x8000000000080000
    rw_roundtrip HGATP, 0x8000000000080004
    csrr t0, VSATP
    check t0, 0x8000000000080000
    rw_roundtrip VSATP, 0
    csrr t0, HGATP
    check t0, 0x8000000000080004
    rw_roundtrip HGATP, 0

    csrr t0, sstatus
    srli t0, t0, 32
    andi t0, t0, 3
    check t0, 2

    la t0, supervisor_trap
    csrw stvec, t0
    la t0, user_ecall
    csrw sepc, t0
    li t0, 0x100
    csrc sstatus, t0
    sret

user_ecall:
    ecall
    j fail

.balign 4
supervisor_trap:
    csrr t0, scause
    check t0, 8
    csrr t0, stval
    check t0, 0
    csrr t0, sepc
    la t1, user_ecall
    bne t0, t1, fail
    li s0, 1
supervisor_ecall:
    ecall
    j fail

.balign 4
machine_trap:
    check s0, 1
    csrr t0, mcause
    check t0, 9
    csrr t0, mtval
    check t0, 0
    csrr t0, mepc
    la t1, supervisor_ecall
    bne t0, t1, fail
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
