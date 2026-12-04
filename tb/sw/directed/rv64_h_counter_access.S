/* Sscounterenw/Shcounterenw and the actual read permission for HPM 3–6. */
.option norvc
.option norelax

.equ HPM_MASK, 0x78
.equ COUNTER_VALUE, 0xa300
.equ UNWRITTEN, 0x345
.equ ROW_SIZE, 6*8
#if defined(TEST_vs) || defined(TEST_vu)
#define VIRTUALIZED 1
#endif
#if defined(TEST_u) || defined(TEST_vu)
#define USER 1
#endif
#if defined(TEST_s)
.equ RETURN_MODE, 1 << 11
.equ ECALL_CAUSE, 9
#elif defined(TEST_u)
.equ RETURN_MODE, 0
.equ ECALL_CAUSE, 8
#elif defined(TEST_vs)
.equ RETURN_MODE, (1 << 39) | (1 << 11)
.equ ECALL_CAUSE, 10
#elif defined(TEST_vu)
.equ RETURN_MODE, 1 << 39
.equ ECALL_CAUSE, 8
#else
#error Select S, U, VS or VU
#endif

.macro expect reg, imm
    li t6, \imm
    bne \reg, t6, fail
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_trap
    csrw mtvec, t0
    csrw medeleg, zero
    csrw vsatp, zero
    csrw hgatp, zero
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    li t0, HPM_MASK
    csrw mcountinhibit, t0
    .irp index,3,4,5,6
    csrw mhpmevent\index, zero
    li t1, COUNTER_VALUE + \index
    csrw mhpmcounter\index, t1
    csrr t2, mhpmcounter\index
    bne t1, t2, fail
    .endr

    /* Check writeability from real S/HS, not just M-mode. */
    la t0, setup_hs
    csrw mepc, t0
    li t0, 1 << 11
    csrw mstatus, t0
    li s1, 0
    mret

setup_hs:
    /* Individually set and clear each implemented bit. */
    .irp index,3,4,5,6
    li t0, 1 << \index
    csrs scounteren, t0
    csrr t1, scounteren
    bne t0, t1, fail
    csrc scounteren, t0
    csrr t1, scounteren
    bnez t1, fail
    csrs hcounteren, t0
    csrr t1, hcounteren
    bne t0, t1, fail
    csrc hcounteren, t0
    csrr t1, hcounteren
    bnez t1, fail
    .endr
setup_done:
    ecall
    j fail

.balign 4
machine_trap:
    csrr t0, mcause
    csrr t1, mepc
    bnez s1, check_case
    expect t0, 9
    la t2, setup_done
    bne t1, t2, fail
    li s1, 1
    la s0, cases
    li s2, 0
    j launch

check_case:
    /* Confirm which privilege and virtualization state issued the read. */
    csrr t4, mstatus
    li t5, (1 << 39) | (3 << 11)
    and t4, t4, t5
    expect t4, RETURN_MODE
    ld t2, 0(s0)
    ld t3, 32(s0)
    beqz t3, allowed
    bne t0, t3, fail
    bne t1, t2, fail
    expect a0, UNWRITTEN
    j next
allowed:
    expect t0, ECALL_CAUSE
    addi t2, t2, 4
    bne t1, t2, fail
    ld t3, 40(s0)
    bne a0, t3, fail

next:
    addi s2, s2, 1
    addi s0, s0, ROW_SIZE
launch:
    ld t0, 0(s0)
    beqz t0, finish
    csrw mepc, t0
    ld t0, 8(s0)
    csrw mcounteren, t0
    ld t0, 16(s0)
    csrw hcounteren, t0
    ld t0, 24(s0)
    csrw scounteren, t0
    li t0, RETURN_MODE
    csrw mstatus, t0
    li a0, UNWRITTEN
    mret

    .irp index,3,4,5,6
read_\index:
    csrr a0, hpmcounter\index
    ecall
    j fail
    .endr

finish:
    expect s2, 32
    li a0, 1
    j report
fail:
    li a0, 3
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.macro row index, m, h, s
    .dword read_\index
    .dword \m << \index, \h << \index, \s << \index
    .if !\m
        .dword 2
#if defined(VIRTUALIZED) && defined(USER)
    .elseif !\h || !\s
        .dword 22
#elif defined(VIRTUALIZED)
    .elseif !\h
        .dword 22
#elif defined(USER)
    .elseif !\s
        .dword 2
#endif
    .else
        .dword 0
    .endif
    .dword COUNTER_VALUE + \index
.endm

.section .rodata,"a"
.balign 8
cases:
    .irp index,3,4,5,6
    row \index, 0, 0, 0
    row \index, 0, 0, 1
    row \index, 0, 1, 0
    row \index, 0, 1, 1
    row \index, 1, 0, 0
    row \index, 1, 0, 1
    row \index, 1, 1, 0
    row \index, 1, 1, 1
    .endr
    .dword 0

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
