/* Sstvala/Shvstvala checks on delegated illegal-instruction traps. */
.option norvc
.option norelax
#if defined(TEST_vs) || defined(TEST_vu)
#define GUEST_CASE 1
#endif
.section .text.init,"ax"

.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
    la t0, supervisor_trap
    csrw stvec, t0
    csrwi medeleg, 4
#ifdef GUEST_CASE
    /* The trap must land in VS, leaving the HS trap registers untouched. */
    csrw vstvec, t0
    la t0, fail
    csrw stvec, t0
    la t0, check_guest_banks
    csrw mtvec, t0
    csrwi hedeleg, 4
    csrw vsatp, zero
    csrw hgatp, zero
    la t0, csr_denied
    csrw stval, t0
    srli t0, t0, 2
    csrw htval, t0
    csrr s4, stval
    csrr s5, htval
    beqz s4, fail
    beqz s5, fail
#endif
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
#if defined(TEST_s)
    li t0, 1 << 11
#elif defined(TEST_u)
    li t0, 0
#elif defined(TEST_vs)
    li t0, (1 << 39) | (1 << 11)
#elif defined(TEST_vu)
    li t0, 1 << 39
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
#ifdef GUEST_CASE
guest_done:
    ecall
    j fail
.balign 4
check_guest_banks:
    csrr t0, mepc
    la t1, guest_done
    bne t0, t1, fail
    csrr t0, mcause
#if defined(TEST_vs)
    li t1, 10
#else
    li t1, 8
#endif
    bne t0, t1, fail
    csrr t0, vstval
    bne t0, s1, fail
    csrr t0, stval
    bne t0, s4, fail
    csrr t0, htval
    bne t0, s5, fail
#endif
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
#if defined(TEST_s) || defined(TEST_vs)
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
