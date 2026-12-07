/* Functional, repeated Bare transitions with unchanged tables.
 * TEST_MODE: 0=HS satp, 1=VS satp (G Bare), 2=HGATP (VS Bare),
 *            3=VS satp (G translation active).
 */
.option norvc
.option norelax
#if !defined(TEST_MODE) || TEST_MODE < 0 || TEST_MODE > 3
#error Invalid translation fixture mode
#endif

.equ ADDRESS, 0x80400000
.equ VS_BACKING, 0x80600000
.equ G_BACKING, 0x80800000
.equ NESTED_BACKING, 0x80a00000
.equ BARE_VALUE, 0x31
.equ VS_VALUE, 0x42
.equ G_VALUE, 0x53
.equ NESTED_VALUE, 0x64
.equ VS_FLAGS, 0xcf
.equ G_FLAGS, 0xdf

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro seed addr, value
    li t0, \addr
    li t1, \value
    sd t1, 24(t0)
    li t1, ((\value << 20) | 0x513)  /* addi a0,zero,value */
    sw t1, 64(t0)
    li t1, 0x8067                   /* ret */
    sw t1, 68(t0)
.endm

.macro pte_table target, table
    la t0, \target
    srli t0, t0, 12
    slli t0, t0, 10
    ori t0, t0, 1
    la t1, \table
    sd t0, 16(t1)                  /* The 0x80000000 region, root index 2. */
.endm

.macro pte_leaf addr, flags, offset
    li t0, ((\addr >> 2) | \flags)
    sd t0, \offset(t1)
.endm

/* satp.MODE=15 is reserved on RV64. Neither MODE nor the changed
 * PPN may take effect. Check the entire CSR, then exercise that mapping. */
.macro keep_satp expected
    li t2, 0xf000000000080123
    csrw satp, t2
    csrr t2, satp
    bne t2, \expected, fail
.endm

.macro root_value reg, root
    la \reg, \root
    srli \reg, \reg, 12
    li t0, 1 << 63
    or \reg, \reg, t0
.endm

.macro probe expected
    ld t0, 24(s2)
    bne t0, \expected, fail
    jalr ra, 64(s2)
    bne a0, \expected, fail
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_trap
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    csrw mie, zero
    csrw satp, zero
    csrw vsatp, zero
    csrw hgatp, zero
    csrw hedeleg, zero
#if TEST_MODE == 2
    li t0, 1 << 10
    csrw medeleg, t0
#else
    csrw medeleg, zero
#endif

    seed ADDRESS, BARE_VALUE
    seed VS_BACKING, VS_VALUE
    seed G_BACKING, G_VALUE
    seed NESTED_BACKING, NESTED_VALUE
    pte_table s_middle, s_root
    la t1, s_middle
    pte_leaf 0x80000000, VS_FLAGS, 0
    pte_leaf VS_BACKING, VS_FLAGS, 16
    pte_table g_middle, g_root
    la t1, g_middle
    pte_leaf 0x80000000, G_FLAGS, 0
    pte_leaf G_BACKING, G_FLAGS, 16
    pte_leaf NESTED_BACKING, G_FLAGS, 24
    fence rw, rw
    fence.i
    sfence.vma zero, zero
    hfence.vvma zero, zero
    hfence.gvma zero, zero
    root_value s1, s_root
    root_value s8, g_root
    li s2, ADDRESS
    li s3, 0

#if TEST_MODE == 2
    la t0, hs_entry
    csrw mepc, t0
    li t0, 1 << 11
#else
#if TEST_MODE == 3
    csrw hgatp, s8
    hfence.gvma zero, zero
    li s4, G_VALUE
    li s5, NESTED_VALUE
#else
    li s4, BARE_VALUE
    li s5, VS_VALUE
#endif
    la t0, mode_switches
    csrw mepc, t0
#if TEST_MODE == 0
    li t0, 1 << 11
#else
    li t0, (1 << 39) | (1 << 11)
#endif
#endif
    csrw mstatus, t0
    mret

#if TEST_MODE == 2
hs_entry:
    la t0, guest_trap
    csrw stvec, t0
    li t0, 0x180
    csrs hstatus, t0
    li t0, 1 << 8
    csrs sstatus, t0
next_guest_probe:
    andi t0, s3, 1
    beqz t0, g_bare
    /* Sv39x4 consumes a 16 KiB root. Bits 1:0 of its PPN are
     * read-only zero, including when software writes both as one. */
    ori t0, s8, 3
    csrw hgatp, t0
    csrr t1, hgatp
    bne t1, s8, fail
    li s4, G_VALUE
    j enter_guest
g_bare:
    csrw hgatp, zero
    csrr t1, hgatp
    check t1, 0
    li s4, BARE_VALUE
enter_guest:
    /* Use the architecturally defined G-stage maintenance operation. */
    hfence.gvma zero, zero
    la t0, guest_probe
    csrw sepc, t0
    sret
guest_probe:
    probe s4
guest_ecall:
    ecall
    j fail
.balign 4
guest_trap:
    csrr t0, scause
    check t0, 10
    csrr t0, sepc
    la t1, guest_ecall
    bne t0, t1, fail
    addi s3, s3, 1
    li t0, 5
    bne t0, s3, next_guest_probe
    j pass
#else
mode_switches:
    /* The same instructions and data are accessed at the same virtual
     * addresses before and after each mode change. No table writes or
     * translation fences occur between satp.MODE changes. */
    keep_satp zero
    probe s4
    li s6, 2
1:
    csrw satp, s1
    csrr t0, satp
    bne t0, s1, fail
    probe s5
    keep_satp s1
    probe s5
    csrw satp, zero
    csrr t0, satp
    check t0, 0
    probe s4
    addi s6, s6, -1
    bnez s6, 1b
    li s3, 5
mode_done:
    ecall
    j fail
#endif

.balign 4
machine_trap:
#if TEST_MODE != 2
    check s3, 5
    csrr t0, mepc
    la t1, mode_done
    bne t0, t1, fail
    csrr t0, mcause
#if TEST_MODE == 0
    check t0, 9
#else
    check t0, 10
#endif
    j pass
#endif
fail:
    li a0, 3
    j report
pass:
    li a0, 1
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
.balign 16384
g_root:   .zero 16384
g_middle: .zero 4096
s_root:   .zero 4096
s_middle: .zero 4096
