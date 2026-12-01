/* VS-stage only. The host and guest use the same VA and ASID. G-stage is Bare. */
.option norvc
.option norelax

.macro expect reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro table_ptr target, table, offset
    la t0, \target
    srli t0, t0, 2
    ori t0, t0, 1
    la t1, \table
    sd t0, \offset(t1)
.endm

.macro satp_from csr, root
    la t0, \root
    srli t0, t0, 12
    li t1, 1 << 63
    or t0, t0, t1
    csrw \csr, t0
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    li t0, 1 << 10
    csrw medeleg, t0
    csrw hedeleg, zero
    csrw hgatp, zero

    table_ptr hs_mid, hs_root, 8
    li t0, (0x80000000 >> 2) | 0xcf
    sd t0, 16(t1)              /* HS identity map for the harness. */
    la t1, hs_mid
    li t0, (0x80400000 >> 2) | 0xcf
    sd t0, 0(t1)
    table_ptr vs_mid, vs_root, 8
    la t1, vs_mid
    li t0, (0x80200000 >> 2) | 0xcf
    sd t0, 0(t1)

    la t0, hs_payload
    ld t1, 0(t0)
    li t2, 0x80400000
    sd t1, 0(t2)
    li t1, 0x1111
    sd t1, 8(t2)
    la t0, vs_payload
    ld t1, 0(t0)
    li t2, 0x80200000
    sd t1, 0(t2)
    li t1, 0x2222
    sd t1, 8(t2)
    fence.i
    satp_from satp, hs_root
    satp_from vsatp, vs_root
    sfence.vma

    la t0, hs_exit
    csrw stvec, t0
    li t0, 1 << 11
    csrw mstatus, t0
    la t0, hs
    csrw mepc, t0
    li s0, 0
    mret

hs:
    li a1, 0x40000000
    jalr t0, 0(a1)             /* Warm HS instruction and data translation. */
    expect a0, 0x1111
    li t0, 0x180
    csrs hstatus, t0
    li t0, 0x100
    csrs sstatus, t0
    csrw sepc, a1
    sret

.balign 4
hs_exit:
    csrr t0, scause
    expect t0, 10
    csrr t0, sepc
    expect t0, 0x40000004
    expect a0, 0x2222
    jalr t0, 0(a1)
    expect a0, 0x1111
    addi s0, s0, 1
    li t0, 2
    blt s0, t0, hs
    j pass

.balign 8
hs_payload:
    ld a0, 8(a1)
    jr t0
vs_payload:
    ld a0, 8(a1)
    ecall

pass:
    li a0, 1
    j report
.balign 4
fail:
    li a0, 3
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0

.section .data,"aw"
.balign 4096
hs_root: .zero 4096
hs_mid:  .zero 4096
vs_root: .zero 4096
vs_mid:  .zero 4096
