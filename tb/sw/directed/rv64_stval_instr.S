/* Sstvala instruction-value checks on delegated illegal-instruction traps. */
.option norvc
.option norelax
.section .text.init,"ax"

.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
    la t0, supervisor_trap
    csrw stvec, t0
    csrwi medeleg, 4
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
#if defined(TEST_s)
    li t0, 1 << 11
#elif defined(TEST_u)
    li t0, 0
#else
#error Select a privilege mode
#endif
    csrw mstatus, t0                /* FS remains Off in the F/D build. */
    li s3, 0
    la s0, csr_denied
    lwu s1, 0(s0)
    la s2, after_csr
    csrw mepc, s0
    mret

csr_denied:
    csrr t0, mstatus                /* M-only CSR is not accessible in S/U. */
    j fail
after_csr:
    li t0, 1
    bne s3, t0, fail
    la s0, compressed_denied
    li s1, 0x2000
    la s2, after_compressed
compressed_denied:
    .2byte 0x2000                   /* C.FLD with D absent or FS Off. */
    .2byte 0x1235                   /* Distinguish a wrong 32-bit report. */
    j fail
after_compressed:
    li t0, 2
    bne s3, t0, fail
    li a0, 1
    j report

.balign 4
supervisor_trap:
    csrr t0, scause
    li t1, 2
    bne t0, t1, fail
    csrr t0, sepc
    bne t0, s0, fail
    csrr t0, stval
    bne t0, s1, fail
    csrr t0, sstatus
    andi t0, t0, 0x100
#if defined(TEST_s)
    beqz t0, fail
#else
    bnez t0, fail
#endif
    csrw sepc, s2
    addi s3, s3, 1
    sret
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
