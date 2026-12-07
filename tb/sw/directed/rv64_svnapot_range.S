/* Exercise all sixteen 4 KiB slices of a 64 KiB Svnapot region.
 * TEST_STAGE: HS Sv39 (0), VS Sv39 with G-stage active (1),
 * or G-stage Sv39x4 with VS stage Bare (2).
 */
#if !defined(TEST_STAGE) || TEST_STAGE < 0 || TEST_STAGE > 2
#error Invalid Svnapot stage
#endif
.option norvc
.option norelax
.equ VA, 0x40010000
.equ OLD, 0x80400000
.equ NEW, 0x80600000
.equ STEP, 0x1000
.equ PAGES, 16
.equ OLD_TAG, 0x100
.equ NEW_TAG, 0x200
.equ FLAGS, 0xcf              /* V/R/W/X/A/D, supervisor page. */
.equ N, 1 << 63
#if TEST_STAGE == 2
.equ REGION_FLAGS, FLAGS | 16   /* G-stage checks permissions as U. */
#else
.equ REGION_FLAGS, FLAGS
#endif

.macro nonleaf parent, offset, child
    la t0, \child
    srli t0, t0, 12
    slli t0, t0, 10
    ori t0, t0, 1
    la t1, \parent
    sd t0, \offset(t1)
.endm

.macro fill_aliases value
    la t0, l0
    addi t0, t0, 8 * ((VA >> 12) & 511)
    li t1, \value
    li t2, PAGES
1:
    sd t1, 0(t0)
    addi t0, t0, 8
    addi t2, t2, -1
    bnez t2, 1b
.endm

.macro invalidate_aliases
#if TEST_PER_ADDRESS
#if TEST_STAGE == 2
    li t0, VA >> 2
    li t2, STEP >> 2
#else
    li t0, VA
    li t2, STEP
#endif
    li t1, PAGES
1:
#if TEST_STAGE == 2
    hfence.gvma t0, zero
#else
    sfence.vma t0, zero
#endif
    add t0, t0, t2
    addi t1, t1, -1
    bnez t1, 1b
#elif TEST_STAGE == 2
    hfence.gvma zero, zero
#else
    sfence.vma zero, zero
#endif
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_check
    csrw mtvec, t0
    csrw medeleg, zero
    csrw mie, zero
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31

    li a1, OLD
    li a2, OLD_TAG
    jal seed_block
    li a1, NEW
    li a2, NEW_TAG
    jal seed_block

    nonleaf root, 8 * (VA >> 30), l1
    nonleaf l1, 8 * ((VA >> 21) & 511), l0
    la t1, root
    li t0, ((0x80000000 >> 2) | REGION_FLAGS)
    sd t0, 16(t1)            /* Identity map for code and page-table writes. */
    fill_aliases (N | ((OLD + 8 * STEP) >> 2) | REGION_FLAGS)

    fence rw, rw
    fence.i
    la t0, root
    srli t0, t0, 12
    li t1, 1 << 63
    or t0, t0, t1
#if TEST_STAGE == 2
    csrw satp, zero
    csrw vsatp, zero
    csrw hgatp, t0
    hfence.gvma zero, zero
    li t0, (1 << 39) | (1 << 11)
#elif TEST_STAGE == 1
    csrw satp, zero
    csrw vsatp, t0
    la t0, g_root
    li t1, ((0x80000000 >> 2) | 0xdf)
    sd t1, 16(t0)            /* G-stage identity 1 GiB leaf, U=1. */
    fence rw, rw
    srli t0, t0, 12
    li t1, 1 << 63
    or t0, t0, t1
    csrw hgatp, t0
    hfence.gvma zero, zero
    hfence.vvma zero, zero
    li t0, (1 << 39) | (1 << 11)
#else
    csrw satp, t0
    sfence.vma zero, zero
    li t0, 1 << 11
#endif
    csrw mstatus, t0
    la t0, paged
    csrw mepc, t0
    li s10, 0
    mret

/* Seed distinct data at both ends of each page and a small function
 * returning the same page-specific tag. */
seed_block:
    li t2, PAGES
    li t3, STEP
    li t4, STEP - 8
1:
    sd a2, 0(a1)
    xori t0, a2, 0x55
    add t1, a1, t4
    sd t0, 0(t1)
    slli t0, a2, 20
    ori t0, t0, 0x513       /* addi a0,zero,tag */
    sw t0, 64(a1)
    li t0, 0x8067           /* Return to the same virtual caller. */
    sw t0, 68(a1)
    sd zero, 32(a1)
    add a1, a1, t3
    addi a2, a2, 1
    addi t2, t2, -1
    bnez t2, 1b
    ret

paged:
    li s0, VA
    li s1, OLD_TAG
    li s2, STEP
    li s3, 1
    jal s7, check_block

#if TEST_STAGE == 2
    /* The guest cannot update the host's G-stage page table. */
    li s10, 2
request_remap:
    ecall
    j fail
#else
    jal s7, remap
#endif
after_remap:
    li s0, VA + (PAGES - 1) * STEP
    li s1, NEW_TAG + PAGES - 1
    li s2, -STEP
    li s3, -1
    jal s7, check_block
    fence rw, rw
    li s10, 1
paged_done:
    ecall
fail:
    li s10, 0
    ecall
1:  j 1b

remap:
    /* Break before make, covering the entire contiguous range. Do not
     * assume an implementation caches only the page it accessed. */
    fill_aliases 0
    invalidate_aliases
    fill_aliases (N | ((NEW + 8 * STEP) >> 2) | REGION_FLAGS)
    invalidate_aliases
    jr s7

check_block:
    li s4, PAGES
    li s5, STEP - 8
1:
    ld t0, 0(s0)
    bne t0, s1, fail
    add t1, s0, s5
    ld t0, 0(t1)
    xori t1, s1, 0x55
    bne t0, t1, fail
    jalr ra, 64(s0)
    bne a0, s1, fail
    ld t0, 32(s0)
    bnez t0, fail
    xori t0, s1, 0x400
    sd t0, 32(s0)
    add s0, s0, s2
    add s1, s1, s3
    addi s4, s4, -1
    bnez s4, 1b
    jr s7

.balign 4
machine_check:
    li a0, 3
    beqz s10, report
#if TEST_STAGE == 2
    li t0, 2
    beq s10, t0, machine_remap
#endif
    csrr t0, mepc
    la t1, paged_done
    bne t0, t1, report
    csrr t0, mcause
#if TEST_STAGE == 0
    li t1, 9
#else
    li t1, 10
#endif
    bne t0, t1, report
    /* Read the two physical blocks. This independently checks that the
     * virtual stores reached their distinct, intended physical slices. */
    li a1, OLD
    li a2, OLD_TAG
    jal check_stores
    li a1, NEW
    li a2, NEW_TAG
    jal check_stores
    li a0, 1
report:
    la t0, tohost
    sw a0, 0(t0)
halt:
    j halt

#if TEST_STAGE == 2
machine_remap:
    csrr t0, mcause
    li t1, 10
    bne t0, t1, report
    csrr t0, mepc
    la t1, request_remap
    bne t0, t1, report
    jal s7, remap
    li s10, 0
    la t0, after_remap
    csrw mepc, t0
    mret
#endif

check_stores:
    li t2, PAGES
    li t3, STEP
1:
    ld t0, 32(a1)
    xori t1, a2, 0x400
    bne t0, t1, report
    add a1, a1, t3
    addi a2, a2, 1
    addi t2, t2, -1
    bnez t2, 1b
    ret

.section .bss,"aw",@nobits
#if TEST_STAGE == 2
.balign 16384
root: .zero 16384
#else
.balign 4096
root: .zero 4096
#endif
l1: .zero 4096
l0: .zero 4096
#if TEST_STAGE == 1
.balign 16384
g_root: .zero 16384
#endif

.section .tohost,"aw",@progbits
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
