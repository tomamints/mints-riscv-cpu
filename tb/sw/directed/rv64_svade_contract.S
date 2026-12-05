/* Svade on the host, VS stage, G stage and a G-stage page-table read.
 * TEST_STAGE: 0=HS, 1=VS delegated, 2=G explicit, 3=G implicit.
 * TEST_OP:    0=fetch with A=0, 1=load with A=0, 2=store with D=0,
 *             3=store with A=0. The implicit case runs only with TEST_OP=1.
 */
.option norvc
.option norelax

.equ VA_CODE, 0x40000000
.equ VA_TEST, VA_CODE + 0x1000
.equ VA_LEAF, VA_CODE + 0x2000
.equ VA_ALIAS, VA_CODE + 0x3000
.equ GPA_CODE, 0x00400000
.equ GPA_TEST, GPA_CODE + 0x1000
.equ GPA_ROOT, GPA_CODE + 0x2000
.equ GPA_MID,  GPA_CODE + 0x3000
.equ GPA_LEAF, GPA_CODE + 0x4000
.equ SAMPLE, 0x123456
.equ UPDATED, 0x56789a
.equ DATA_OFF, 24
.equ LEAF, 0xcf
.equ GP_LEAF, LEAF | 0x10

#if TEST_OP == 0
.equ PF, 12
.equ ACCESS, VA_TEST + 4
.equ MEM_OFF, 4
#elif TEST_OP == 1
.equ PF, 13
.equ ACCESS, VA_TEST + DATA_OFF
.equ MEM_OFF, DATA_OFF
#else
.equ PF, 15
.equ ACCESS, VA_TEST + DATA_OFF
.equ MEM_OFF, DATA_OFF
#endif

#if TEST_OP == 2
.equ OLD, LEAF & ~0x80
#else
.equ OLD, LEAF & ~0x40
#endif

#if TEST_STAGE == 3
.equ HOST_CAUSE, 20
.equ HOST_VAL, VA_CODE
.equ HOST_GPA, GPA_ROOT + 8
#elif TEST_STAGE == 2
.equ HOST_CAUSE, PF + 8
.equ HOST_VAL, ACCESS
.equ HOST_GPA, GPA_TEST + MEM_OFF
#else
.equ HOST_CAUSE, PF
.equ HOST_VAL, ACCESS
.equ HOST_GPA, 0
#endif

.macro check reg, value, bad=fail
    li t6, \value
    bne \reg, t6, \bad
.endm

.macro map_phys target, flags, table, off
    la t0, \target
    srli t0, t0, 12
    slli t0, t0, 10
    ori t0, t0, \flags
    la t1, \table
    sd t0, \off(t1)
.endm

.macro map_gpa address, flags, table, off
    li t0, ((\address >> 2) | \flags)
    la t1, \table
    sd t0, \off(t1)
.endm

.macro page_mode csr, root
    la t0, \root
    srli t0, t0, 12
    li t1, 1 << 63
    or t0, t0, t1
    csrw \csr, t0
.endm

.macro payload_va dst, label
    la \dst, \label
    la t5, payload
    sub \dst, \dst, t5
    li t5, VA_CODE
    add \dst, \dst, t5
.endm

/* Require the original PTE word, not just its A/D flags. */
.macro inspect_and_repair bad=fail
    ld t0, 0(s1)
    bne t0, s2, \bad
    ori t0, t0, 0xc0
    sd t0, 0(s1)
    fence rw, rw
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    csrw mie, zero
    csrw hedeleg, zero
    li s0, 0
    li s3, 0

    map_phys s_mid, 1, s_root, 8
    map_phys s_leaf, 1, s_mid, 0
#if TEST_STAGE == 0
    li t0, 0x200000cf          /* 1 GiB identity map for HS code and tables. */
    la t1, s_root
    sd t0, 16(t1)
    map_phys tested_page, OLD, s_leaf, 8
    addi s1, t1, 8
    mv s2, t0
    fence rw, rw
    page_mode satp, s_root
    sfence.vma zero, zero
#else
    csrw satp, zero
    map_phys g_mid, 1, g_root, 0
    map_phys g_leaf, 1, g_mid, 16
    map_phys payload, GP_LEAF, g_leaf, 0
#if TEST_STAGE == 2
    map_phys tested_page, (OLD | 0x10), g_leaf, 8
    addi s1, t1, 8
    mv s2, t0
#else
    map_phys tested_page, GP_LEAF, g_leaf, 8
#endif
#if TEST_STAGE == 3
    map_phys s_root, (GP_LEAF & ~0x40), g_leaf, 16
    addi s1, t1, 16
    mv s2, t0
#else
    /* Implicit table reads need A, but do not require D. */
    map_phys s_root, (GP_LEAF & ~0x80), g_leaf, 16
#endif
    map_phys s_mid, GP_LEAF, g_leaf, 24
    map_phys s_leaf, GP_LEAF, g_leaf, 32
    map_gpa GPA_MID, 1, s_root, 8
    map_gpa GPA_LEAF, 1, s_mid, 0
    map_gpa GPA_CODE, LEAF, s_leaf, 0
#if TEST_STAGE == 1
    map_gpa GPA_TEST, OLD, s_leaf, 8
    li s1, VA_LEAF + 8
    mv s2, t0
    map_gpa GPA_LEAF, LEAF, s_leaf, 16
    map_gpa GPA_TEST, LEAF, s_leaf, 24
    payload_va t0, vs_trap
    csrw vstvec, t0
    csrr t1, vstvec
    bne t0, t1, fail
    li t0, 1 << PF
    csrw hedeleg, t0
#else
    map_gpa GPA_TEST, LEAF, s_leaf, 8
#endif
    li t0, (8 << 60) | (GPA_ROOT >> 12)
    csrw vsatp, t0
    fence rw, rw
    page_mode hgatp, g_root
    hfence.gvma zero, zero
    hfence.vvma zero, zero
#endif
    li t0, (1 << HOST_CAUSE) | (1 << 10)
    csrw medeleg, t0
    la t0, hs_entry
    csrw mepc, t0
    li t0, 1 << 11
    csrw mstatus, t0
    mret

hs_entry:
    la t0, hs_trap
    csrw stvec, t0
    csrr t1, stvec
    bne t0, t1, fail
#if TEST_STAGE == 0
    j payload
#else
    li t0, 0x180
    csrs hstatus, t0
    li t0, 0x100
    csrs sstatus, t0
    li t0, VA_CODE
    csrw sepc, t0
    sret
#endif

/* Direct vectors must accept bit 2 of the base, not round to 8 bytes. */
.balign 64
.skip 4
hs_trap:
    csrr t0, scause
    li t1, 10
    beq t0, t1, guest_done
#if TEST_STAGE != 1
    check s0, 0
    check t0, HOST_CAUSE
    csrr t0, stval
    check t0, HOST_VAL
    csrr t0, htval
    check t0, (HOST_GPA >> 2)
    csrr t0, sepc
#if TEST_STAGE == 3
    check t0, VA_CODE
    csrr t0, htinst
    check t0, 0x3000
#elif TEST_OP == 0
    check t0, ACCESS
#elif TEST_STAGE == 0
    la t1, tested_instruction
    bne t0, t1, fail
#else
    payload_va t1, tested_instruction
    bne t0, t1, fail
#endif
    la t0, tested_page
    ld t0, DATA_OFF(t0)
    check t0, SAMPLE
    inspect_and_repair
    li s0, 1
#if TEST_STAGE == 0
    sfence.vma zero, zero
#else
    hfence.gvma zero, zero
    hfence.vvma zero, zero
#endif
    sret
#else
    j fail
#endif

guest_done:
#if TEST_STAGE == 0
    j fail
#else
    check s0, 1
#if TEST_STAGE == 1
    csrr t0, vstval
    check t0, ACCESS
#endif
#if TEST_STAGE != 3
    la t0, s_root
    srli t0, t0, 12
    slli t0, t0, 10
    ori t0, t0, (GP_LEAF & ~0x80)
    la t1, g_leaf
    ld t1, 16(t1)
    bne t0, t1, fail
#endif
    la t0, tested_page
    ld t0, DATA_OFF(t0)
#if TEST_OP >= 2
    check t0, UPDATED
#else
    check t0, SAMPLE
#endif
    j pass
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
1:  j 1b

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0

.section .data,"aw"
.balign 16384
g_root: .zero 16384
g_mid:  .zero 4096
g_leaf: .zero 4096
s_root: .zero 4096
s_mid:  .zero 4096
s_leaf: .zero 4096

.balign 4096
payload:
    li a1, ACCESS
#if TEST_OP == 0
    jalr ra, 0(a1)
    check s3, 0x41, payload_fail
#elif TEST_OP == 1
tested_instruction:
    ld a2, 0(a1)
    check a2, SAMPLE, payload_fail
#else
#if TEST_OP == 2
    /* D=0 does not prevent reading. Fill the translation before the
     * store so the fault is not confined to the first access to a page. */
    ld a2, 0(a1)
    check a2, SAMPLE, payload_fail
#endif
    li a2, UPDATED
tested_instruction:
    sd a2, 0(a1)
    ld a2, 0(a1)
    check a2, UPDATED, payload_fail
#endif
    check s0, 1, payload_fail
#if TEST_STAGE == 0
    j pass
#else
    ecall
1:  j 1b
#endif

#if TEST_STAGE == 1
.balign 64
.skip 4
vs_trap:
    check s0, 0, payload_fail
    csrr t0, scause
    check t0, PF, payload_fail
    csrr t0, stval
    check t0, ACCESS, payload_fail
    csrr t0, sepc
#if TEST_OP == 0
    check t0, ACCESS, payload_fail
#else
    payload_va t1, tested_instruction
    bne t0, t1, payload_fail
#endif
    li t0, VA_ALIAS + DATA_OFF
    ld t0, 0(t0)
    check t0, SAMPLE, payload_fail
    inspect_and_repair payload_fail
    li s0, 1
    sfence.vma zero, zero
    sret
#endif

payload_fail:
#if TEST_STAGE == 0
    j fail
#else
    li s0, 2
    ecall
1:  j 1b
#endif

.balign 4096
tested_page:
    nop
    addi s3, zero, 0x41
    ret
    .org tested_page + DATA_OFF
    .dword SAMPLE
