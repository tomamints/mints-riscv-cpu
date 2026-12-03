/* Sscofpmf and the H privilege/interrupt paths together. */
.option norvc
.option norelax
.equ HPM3, 1 << 3
.equ LCOFI, 1 << 13
.equ VSINH, 1 << 59
.equ VUINH, 1 << 58
.equ MINH, 1 << 62
.equ VS_RETURN, (1 << 39) | (1 << 11)
.equ VU_RETURN, 1 << 39

.macro expect reg, val
    li t6, \val
    bne \reg, t6, fail
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_trap
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    li s0, 0
#if defined(TEST_filters) || defined(TEST_cycles)
#if defined(TEST_cycles)
    li t0, MINH | VSINH | 2
    csrw mhpmevent3, t0
    li t0, MINH | VUINH | 2
    csrw mhpmevent4, t0
#else
    li t0, VSINH | 1
    csrw mhpmevent3, t0
    csrr t1, mhpmevent3
    expect t1, VSINH | 1
    li t0, VUINH | 1
    csrw mhpmevent4, t0
    csrr t1, mhpmevent4
    expect t1, VUINH | 1
#endif
    /* The same retirement in each guest privilege mode has different masks. */
    la t0, filtered_guest
    csrw mepc, t0
#elif defined(TEST_visibility)
    li t0, -1
    csrw mhpmcounter3, t0
    csrwi mhpmevent3, 1
    fence rw, rw
    csrr t0, 0xda0
    expect t0, HPM3
    csrwi mcounteren, HPM3
    csrw hcounteren, zero
    la t0, visibility_guest
    csrw mepc, t0
#elif defined(TEST_irq_priority)
    la t0, host_irq
    csrw stvec, t0
    la t0, guest_irq
    csrw vstvec, t0
    li t0, LCOFI
    csrs mideleg, t0
    ori t0, t0, 4           /* Enable LCOFI and VSSI together. */
    csrw mie, t0
    csrwi hideleg, 4
    csrwi hvip, 4
    csrwi vsstatus, 2
    li t0, -1
    csrw mhpmcounter3, t0
    csrwi mhpmevent3, 1
    fence rw, rw
    la t0, priority_guest
    csrw mepc, t0
#endif
    li t0, VS_RETURN
    csrw mstatus, t0
    mret

.balign 4
machine_trap:
    csrr t0, mcause
#if defined(TEST_filters) || defined(TEST_cycles)
    bnez s0, from_vu
    expect t0, 10
    csrr t1, mhpmcounter3
    expect t1, 0
    csrr t1, mhpmcounter4
#if defined(TEST_cycles)
    beqz t1, fail
    mv s1, t1
#else
    expect t1, 1
#endif
    li s0, 1
    li t0, VU_RETURN
    csrw mstatus, t0
    la t0, filtered_guest
    csrw mepc, t0
    mret
from_vu:
    expect t0, 8
    csrr t1, mhpmcounter3
#if defined(TEST_cycles)
    beqz t1, fail
    csrr t1, mhpmcounter4
    bne t1, s1, fail
#else
    expect t1, 1
    csrr t1, mhpmcounter4
    expect t1, 1
#endif
#elif defined(TEST_visibility)
    bnez s0, after_counter
    expect t0, 22
    csrr t0, mepc
    la t1, hv_denied
    bne t0, t1, fail
    csrwi hcounteren, HPM3
    li s0, 1
    mret
after_counter:
    expect t0, 10
    expect s0, 1
#elif defined(TEST_irq_priority)
    expect t0, 10
    expect s0, 2
#endif
    j pass

#if defined(TEST_filters) || defined(TEST_cycles)
filtered_guest:
    fence rw, rw
    ecall
#elif defined(TEST_visibility)
visibility_guest:
    csrr t0, 0xda0
    expect t0, 0             /* hcounteren hides the overflow bit in VS. */
hv_denied:
    csrr t0, hpmcounter3
    expect t0, 0             /* The retried read sees the wrapped counter. */
    csrr t0, 0xda0
    expect t0, HPM3
    ecall
#elif defined(TEST_irq_priority)
priority_guest:
    expect s0, 2
    ecall
host_irq:
    csrr t0, scause
    expect t0, (1 << 63) | 13
    csrr t0, hstatus
    andi t0, t0, 128
    expect t0, 128
    expect s0, 0
    li t0, LCOFI
    csrc sip, t0
    li s0, 1
    sret
guest_irq:
    csrr t0, scause
    expect t0, (1 << 63) | 1
    expect s0, 1
    csrci sip, 2
    li s0, 2
    sret
#endif

pass:
    li a0, 1
    j report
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
