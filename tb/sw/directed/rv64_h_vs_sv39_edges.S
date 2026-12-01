/* VS-stage paging with G-stage Bare. See TEST_mprv, TEST_fault, TEST_fences. */
.option norvc
.option norelax

.macro expect reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro expect_pc reg, label
    la t6, \label
    bne \reg, t6, fail
.endm

.macro pte_ptr target, table, offset
    la t0, \target
    srli t0, t0, 2
    ori t0, t0, 1
    la t1, \table
    sd t0, \offset(t1)
.endm

.macro map_leaf target
    la t0, \target
    srli t0, t0, 2
    ori t0, t0, 0xc7           /* Read/write, A/D preset. */
    la t1, vs_leaf
    sd t0, 0(t1)
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    csrw hgatp, zero
    csrw satp, zero

    pte_ptr vs_middle, vs_root, 8
    li t0, 0x200000cf           /* Identity-map the harness and tables. */
    sd t0, 16(t1)
    pte_ptr vs_leaf, vs_middle, 0
    map_leaf page_a
    fence rw, rw
    la t0, vs_root
    srli t0, t0, 12
    li t1, 1 << 63
    or t0, t0, t1
    csrw vsatp, t0
    csrr t1, vsatp
    bne t0, t1, fail
    li a1, 0x40000000

#if defined(TEST_mprv)
    /* M-mode keeps fetching untranslated instructions, but data accesses
       use the guest context when MPRV=MPV=1 and MPP=S. */
    li t0, (1 << 39) | (1 << 17) | (1 << 11)
    csrw mstatus, t0
    ld t2, 0(a1)
    expect t2, 0x1111
    map_leaf page_b
    hfence.vvma a1, zero
    ld t2, 0(a1)
    expect t2, 0x2222
    map_leaf page_c
    hfence.gvma zero, zero
    /* GVMA alone need not invalidate a VS-only entry. */
    hfence.vvma a1, zero
    ld t2, 0(a1)
    expect t2, 0x3333
    csrw mstatus, zero
    j pass
#else
#if defined(TEST_fault)
    li t0, (1 << 13) | (1 << 10)
    csrw medeleg, t0
    li t0, 1 << 13
    csrw hedeleg, t0
    la t0, guest_trap
    csrw vstvec, t0
    li t0, 1 << 11
#else
    li t0, (1 << 22) | (1 << 10) | (1 << 2)
    csrw medeleg, t0
    csrw hedeleg, zero
    li t0, (1 << 20) | (1 << 11) /* Host TVM only restricts GVMA. */
#endif
    csrw mstatus, t0
    la t0, host
    csrw mepc, t0
    li s0, 0
    mret

.balign 4
host:
    la t0, host_trap
    csrw stvec, t0
#if defined(TEST_fences)
    hfence.vvma zero, zero
host_gvma:
    hfence.gvma zero, zero
    expect s0, 1
#endif
    li t0, 0x180
    csrs hstatus, t0
    li t0, 0x100
    csrs sstatus, t0
    la t0, guest
    csrw sepc, t0
    sret

guest:
#if defined(TEST_fault)
    ld t2, 0(a1)
    expect t2, 0x1111
    la t0, vs_leaf
    sd zero, 0(t0)
    sfence.vma a1, zero
guest_missing:
    ld t2, 0(a1)
    expect t2, 0x2222
    expect s0, 1
#else
guest_vvma:
    hfence.vvma zero, zero
guest_gvma:
    hfence.gvma zero, zero
    expect s0, 3
#endif
    ecall
    j fail

#if defined(TEST_fault)
.balign 4
guest_trap:
    expect s0, 0
    csrr t2, scause
    expect t2, 13
    csrr t2, stval
    bne t2, a1, fail
    csrr t2, sepc
    expect_pc t2, guest_missing
    map_leaf page_b
    sfence.vma a1, zero
    addi s0, s0, 1
    sret
#endif

.balign 4
host_trap:
    csrr t2, scause
#if defined(TEST_fault)
    expect t2, 10
    expect s0, 1
    j pass
#else
    beqz s0, check_host
    li t1, 1
    beq s0, t1, check_vvma
    li t1, 2
    beq s0, t1, check_gvma
    expect t2, 10
    expect s0, 3
    j pass

check_host:
    expect t2, 2
    csrr t0, sepc
    expect_pc t0, host_gvma
    j resume
check_vvma:
    expect t2, 22
    csrr t0, sepc
    expect_pc t0, guest_vvma
    j resume
check_gvma:
    expect t2, 22
    csrr t0, sepc
    expect_pc t0, guest_gvma
resume:
    addi t0, t0, 4
    csrw sepc, t0
    addi s0, s0, 1
    sret
#endif
#endif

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
vs_root:   .zero 4096
vs_middle: .zero 4096
vs_leaf:   .zero 4096
.balign 4096
page_a:    .dword 0x1111
.balign 4096
page_b:    .dword 0x2222
.balign 4096
page_c:    .dword 0x3333
