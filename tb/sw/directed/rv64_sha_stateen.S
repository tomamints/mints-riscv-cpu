/* Exercise state-enable read masks and the two distinct denial levels. */
.option norvc
.option norelax
.equ SE,  1 << 63
.equ ENV, 1 << 62

.macro check reg, val
    li t6, \val
    bne \reg, t6, fail
.endm
.macro check_csr csr, val
    csrr t0, \csr
    check t0, \val
.endm
.macro check_pc label
    csrr t0, sepc
    la t6, \label
    bne t0, t6, fail
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    check_csr mstateen0, 0
    check_csr mstateen1, 0
    check_csr mstateen2, 0
    check_csr mstateen3, 0
    li t0, (SE | ENV | (1 << 10))
    csrw mstateen0, t0
    li t0, -1
    csrw mstateen2, t0
    csrw mstateen3, t0
    check_csr mstateen0, (SE | ENV)
    check_csr mstateen2, SE
    check_csr mstateen3, SE

    li t0, -1
    csrw hstateen1, t0       /* A disabled M bit masks the matching H bit. */
    csrw hstateen2, t0
    csrw hstateen3, t0
    check_csr hstateen1, 0
    check_csr hstateen2, SE
    check_csr hstateen3, SE
    csrw hstateen0, zero

    li t0, (1 << 22) | (1 << 10) | (1 << 2)
    csrw medeleg, t0
    li t0, 1 << 11
    csrw mstatus, t0
    la t0, host
    csrw mepc, t0
    mret

host:
    la t0, trap
    csrw stvec, t0
    check_csr hstateen0, 0
    li t0, -1
    csrw sstateen2, t0       /* No implemented state controlled by sstateen. */
    check_csr sstateen2, 0
    check_csr sstateen3, 0
    li s0, 0
host_denied:
    csrr t1, hstateen1      /* M denied even though privilege is otherwise HS. */
    check s0, 1

    li t0, 0x180
    csrs hstatus, t0
    li t0, 0x100
    csrs sstatus, t0
    la t0, guest
    csrw sepc, t0
    sret

guest:
guest_denied_env:
    csrr t1, senvcfg        /* ENVCFG gate is independent of SE0. */
    check t1, 0
    check s0, 2
guest_denied_h:
    csrr t1, sstateen0      /* M allowed, H denied: virtual instruction. */
    check t1, 0
    check s0, 3
guest_denied_m:
    csrr t1, sstateen1      /* M denied: illegal, not virtual. */
    check s0, 4
    check_csr sstateen2, 0
    check_csr sstateen3, 0
    ecall
    j fail

.balign 4
trap:
    csrr t0, scause
    beqz s0, host_denied_trap
    li t1, 1
    beq s0, t1, guest_env_trap
    li t1, 2
    beq s0, t1, guest_h_trap
    li t1, 3
    beq s0, t1, guest_m_trap
    check s0, 4
    check t0, 10
    j pass
host_denied_trap:
    check t0, 2
    check_pc host_denied
    li s0, 1
    j advance
guest_env_trap:
    check t0, 22
    check_pc guest_denied_env
    li t0, ENV
    csrw hstateen0, t0
    check_csr hstateen0, ENV
    li s0, 2
    sret
guest_h_trap:
    check t0, 22
    check_pc guest_denied_h
    li t0, (SE | ENV | (1 << 10))
    csrw hstateen0, t0
    check_csr hstateen0, (SE | ENV)
    li s0, 3
    sret                    /* Retry now that the H gate allows access. */
guest_m_trap:
    check t0, 2
    check_pc guest_denied_m
    li s0, 4
advance:
    csrr t0, sepc
    addi t0, t0, 4
    csrw sepc, t0
    sret

pass:
    li a0, 1
    j report
fail:
    li a0, 3
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.section .tohost,"aw",@progbits
.balign 8
.globl tohost, fromhost
tohost:   .dword 0
fromhost: .dword 0
