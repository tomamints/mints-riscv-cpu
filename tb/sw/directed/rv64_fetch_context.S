/* The same executable VA may contain different instructions after a remap.
 * A prediction from the old mapping must not skip the new fallthrough.
 */
.option norvc
.option norelax
.equ TEST_VA, 0x40000000
.equ SV39, 8 << 60
.equ PTE_RXAD, 0xcb

.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    la t0, middle
    srli t0, t0, 2
    ori t0, t0, 1
    la t1, root
    sd t0, 8(t1)
    la t0, leaf
    srli t0, t0, 2
    ori t0, t0, 1
    la t1, middle
    sd t0, 0(t1)
    li s0, 0
    li s1, 0
    li s2, 0
    li s3, 0
    la t0, training_code

enter_supervisor:
    srli t0, t0, 2
    ori t0, t0, PTE_RXAD
    la t1, leaf
    sd t0, 0(t1)
    la t0, root
    srli t0, t0, 12
    li t1, SV39
    or t0, t0, t1
    csrw satp, t0
    sfence.vma
    li t0, TEST_VA
    csrw mepc, t0
    li t0, 1 << 11
    csrw mstatus, t0
    mret

.balign 4
trap:
    csrr t0, mcause
    li t1, 9
    bne t0, t1, fail
    csrr t0, mepc
    bnez s3, check
    li t1, TEST_VA + 32
    bne t0, t1, fail
    li s3, 1
    la t0, tested_code
    j enter_supervisor

check:
    la t1, expected_end
    la t2, tested_code
    sub t1, t1, t2
    li t2, TEST_VA
    add t1, t1, t2
    bne t0, t1, fail
    li t0, 1
    bne s0, t0, fail
    li t0, 2
    bne s1, t0, fail
    li t0, 4
    bne s2, t0, fail
    li a0, 1
    j report
fail:
    li a0, 3
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.balign 4096
training_code:
#ifdef TEST_fetch_context_interior
    .2byte 0x0001             /* C.NOP, followed by a branch at offset 2. */
#elif defined(TEST_fetch_context_split)
    .rept 4
    .2byte 0x0001
    .endr
#endif
    beq zero, zero, trained_end
    .org training_code + 32, 0
trained_end:
    ecall

.balign 4096
tested_code:
#ifdef TEST_fetch_context_split
    .rept 3
    .2byte 0x0001
    .endr
#endif
    addi s0, s0, 1
#ifdef TEST_fetch_context_split
    .2byte 0x0001
#endif
    addi s1, s1, 2
    addi s2, s2, 4
expected_end:
    ecall
    .org tested_code + 32, 0
    ecall

.balign 4096
root:   .zero 4096
middle: .zero 4096
leaf:   .zero 4096

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost:   .dword 0
fromhost: .dword 0
