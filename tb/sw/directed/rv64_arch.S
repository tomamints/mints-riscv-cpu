/* Bare-metal architectural regressions. Select one case with -DTEST_<case>. */
.option norvc
.option norelax
.section .text.init,"ax"
/* s4 is the operand address and the expected trap value. */
.macro expect_data_fault cause, op:vararg
    la s0, .Lfault\@
    li s1, \cause
    mv s2, s4
    la s3, .Lresume\@
.Lfault\@:
    \op
    j fail
.Lresume\@:
.endm

.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    csrw medeleg, zero

#if defined(TEST_mconfigptr)
    csrr t0, 0xf15
    bnez t0, fail
    la s0, readonly_write
    li s1, 2
readonly_write:
    csrw 0xf15, zero
    j fail

#elif defined(TEST_priv_xlen)
    /* Fixed RV64 MXL, SXL and UXL. Unchanged by an unsupported write. */
    csrr s4, misa
    srli t0, s4, 62
    li t1, 2
    bne t0, t1, fail
    li t0, 3 << 62
    csrc misa, t0
    csrr t0, misa
    bne t0, s4, fail
    li t0, 0xf << 32
    csrc mstatus, t0
    csrr t0, mstatus
    srli t0, t0, 32
    andi t0, t0, 0xf
    li t1, 0xa
    bne t0, t1, fail
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    li t0, 1 << 11
    csrw mstatus, t0
    la t0, check_sxl
    csrw mepc, t0
    mret
check_sxl:
    li t0, 1 << 32
    csrw sstatus, t0
    csrr t0, sstatus
    srli t0, t0, 32
    andi t0, t0, 0xf
    li t1, 2
    bne t0, t1, fail
    j pass

#elif defined(TEST_hpm_s) || defined(TEST_hpm_u)
    /* An unimplemented slot has a zero M-mode view and no enable bits. */
#if EXPECT_SSCOFPMF
#define DISABLED_HPM 0xc07
    li t1, 128
#else
#define DISABLED_HPM 0xc03
    li t1, 8
#endif
    csrr t0, DISABLED_HPM
    bnez t0, fail
    csrs mcounteren, t1
    csrr t0, mcounteren
    bnez t0, fail
    csrs scounteren, t1
    csrr t0, scounteren
    bnez t0, fail

    /* Permit the lower privilege mode to fetch the test from RAM. */
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 15
    csrw pmpcfg0, t0
    li t0, 0x1800
    csrc mstatus, t0
#ifdef TEST_hpm_s
    li t0, 0x800
    csrs mstatus, t0
#endif
    la s0, hpm_read
    li s1, 2
    csrw mepc, s0
    mret
hpm_read:
    csrr t0, DISABLED_HPM
    j fail

#elif defined(TEST_csr_views)
    li t0, -1
    csrw medeleg, t0
    csrr t1, medeleg
    li t0, 0xb3ff | (EXPECT_H_BARE * 0x00400400) | (EXPECT_H_G_SV39X4 * 0x00b00000)
    bne t0, t1, fail

    li t0, 0x22
    csrw mideleg, t0
    csrw mip, zero
    csrs sip, t0
    csrr t1, mip
    and t1, t1, t0
    li t2, 2
    bne t1, t2, fail
    csrw mip, t0
    csrc sip, t0
    csrr t1, sip
    and t1, t1, t0
    li t2, 0x20
    bne t1, t2, fail

    li t0, 0x21800
    csrs mstatus, t0
    csrr t1, sstatus
    li t0, 0x20000
    and t1, t1, t0
    bnez t1, fail
    csrw sstatus, zero
    csrr t1, mstatus
    and t1, t1, t0
    beqz t1, fail

    li t0, -1
    csrw 0x30a, t0 /* Check exactly the CSR fields enabled in this build. */
    csrr t1, 0x30a
    li t2, (1 | (EXPECT_ZICBOM * 0x70) | (EXPECT_ZICBOZ * 0x80) | (EXPECT_SSTC << 63) | (EXPECT_SVPBMT << 62))
    bne t1, t2, fail
    csrr t1, 0x10a /* senvcfg is a separate register. */
    bnez t1, fail
    csrw 0x10a, t0
    li t2, (1 | (EXPECT_ZICBOM * 0x70) | (EXPECT_ZICBOZ * 0x80) | (EXPECT_SSNPM * (3 << 32)))
    csrw 0x30a, zero
    csrr t1, 0x30a
    bnez t1, fail
    csrr t1, 0x10a
    bne t1, t2, fail
    j pass

#elif defined(TEST_scounterenw)
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 0x1f
    csrw pmpcfg0, t0
    csrwi mcounteren, 7
    la t0, scounteren_supervisor
    csrw mepc, t0
    li t0, 0x1800
    csrc mstatus, t0
    li t0, 0x800
    csrs mstatus, t0
    mret

scounteren_supervisor:
    li t0, -1
    csrw scounteren, t0
    csrr t1, scounteren
    li t0, (7 | (EXPECT_SSCOFPMF * 0x78))
    bne t0, t1, fail
    csrwi scounteren, 5
    csrr t1, scounteren
    li t0, 5
    bne t0, t1, fail
    rdtime t0                   /* S-mode access does not consult scounteren. */
    la t0, scounteren_user
    csrw sepc, t0
    li t0, 0x100
    csrc sstatus, t0
    la s0, scounteren_denied
    li s1, 2
    sret

scounteren_user:
    rdcycle t0
    rdinstret t1
scounteren_denied:
    rdtime t0                   /* U-mode access does consult scounteren.TM. */
    j fail

#elif defined(TEST_minstret_forward)
    li t0, 100
    csrw minstret, t0
    csrr s0, minstret
    addi zero, zero, 0
    csrr s1, instret
    sub s2, s1, s0
    li t1, 2
    bne s2, t1, fail
    bne s0, t0, fail

    li t0, 0x40
    li t1, 0x80
    csrw minstret, t1
    addi zero, zero, 0
    csrrs s0, minstret, t0
    csrr s1, minstret
    li t1, 0x81
    bne s0, t1, fail
    li t1, 0xc1
    bne s1, t1, fail
    j pass

#elif defined(TEST_sie_alias)
    li t0, 0x202
    csrw mideleg, t0
    li t1, 0xaaa
    csrw mie, t1
    csrr t2, sie
    bne t0, t2, fail
    csrw sie, zero
    csrr t2, mie
    li t3, 0x8a8
    bne t2, t3, fail
    csrw sie, t0
    csrr t2, mie
    bne t1, t2, fail
    csrci mideleg, 2
    csrr t2, sie
    li t3, 0x200
    bne t2, t3, fail
    csrr t2, mie
    bne t1, t2, fail
    csrsi mideleg, 2
    csrr t2, sie
    bne t0, t2, fail

    /* Enable a delegated SSIP through MIE only and take it from U mode. */
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 0x0f
    csrw pmpcfg0, t0
    la t0, supervisor_irq
    csrw stvec, t0
    li t0, 2
    csrw mideleg, t0
    csrw mie, t0
    csrw mip, t0
    li t0, 0x1800
    csrc mstatus, t0
    la t0, irq_user
    csrw mepc, t0
    mret
irq_user:
    j fail
supervisor_irq:
    csrr t0, scause
    li t1, 0x8000000000000001
    bne t0, t1, fail
    csrr t0, sepc
    la t1, irq_user
    bne t0, t1, fail
    csrr t0, sstatus
    andi t0, t0, 0x100
    bnez t0, fail
    csrci sip, 2
    csrw sie, zero
    la t0, pass
    csrw sepc, t0
    sret

#elif defined(TEST_xret_mprv)
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 0x0f
    csrw pmpcfg0, t0
    li s4, 0x20000
    li t0, 0x21800
    csrs mstatus, t0
    la t0, xret_same_mode
    csrw mepc, t0
    mret
xret_same_mode:
    csrr t0, mstatus
    and t0, t0, s4
    beqz t0, fail             /* MRET to M preserves MPRV. */
    li t0, 0x1800
    csrc mstatus, t0
    li s1, 8
    la t0, xret_u_ecall
    csrw mepc, t0
    mret                      /* MRET to U clears MPRV. */
xret_u_ecall:
    ecall
    j fail
xret_s_ecall:
    ecall
    j fail

#elif defined(TEST_mip_seip)
    /* The S view can observe but cannot write the external-pending bit. */
    csrw mie, zero
    csrw mip, zero
    li s4, 0x200
    csrs mideleg, s4
    csrs sip, s4
    csrr t0, mip
    and t0, t0, s4
    bnez t0, fail
    csrrs t0, mip, s4
    and t0, t0, s4
    bnez t0, fail
    csrr t0, sip
    and t0, t0, s4
    beqz t0, fail
    csrrc t0, mip, s4
    and t0, t0, s4
    beqz t0, fail

    /* Assert the real UART THRE interrupt through PLIC context S. */
    li t0, 0x0c000028
    li t1, 1
    sw t1, 0(t0)
    li s5, 0x0c002080
    li s6, 0x400
    sw s6, 0(s5)
    li t0, 0x10000000
    li t1, 2
    sb t1, 1(t0)
    li t2, 256
seip_wait:
    csrr t0, mip
    and t0, t0, s4
    bnez t0, seip_external
    addi t2, t2, -1
    bnez t2, seip_wait
    j fail
seip_external:
    /* Read must include the external line for each CSR form. */
    csrrw t0, mip, zero
    and t0, t0, s4
    beqz t0, fail
    csrsi mip, 2
    csrrci t0, mip, 2
    and t0, t0, s4
    beqz t0, fail
    /* Mask the external line. The unrelated CSR set/clear must not stick. */
    sw zero, 0(s5)
    fence iorw, iorw
    csrr t0, mip
    and t0, t0, s4
    bnez t0, fail

    /* A deliberate software pending bit survives masking the physical line. */
    sw s6, 0(s5)
    fence iorw, iorw
    csrw mip, s4
    sw zero, 0(s5)
    fence iorw, iorw
    csrrc t0, mip, s4
    and t0, t0, s4
    beqz t0, fail
    csrr t0, mip
    and t0, t0, s4
    bnez t0, fail
    j pass

#elif defined(TEST_minstret)
    li t0, 123
    csrw minstret, t0
    fence.i
    csrr s0, minstret
    li t0, 124
    bne s0, t0, fail
    fence.i
    csrr t2, minstret
    csrrci t2, minstret, 0
    fence.i
    csrr s1, minstret
    sub t0, s1, s0
    /* Count the first read through the second fence, inclusive. */
    li t1, 7
    bne t0, t1, fail
    j pass

#elif defined(TEST_remw_zero)
    /* Upper input bits do not contribute to the signed 32-bit result. */
    li t0, 0xa3f2d7cb9a8076a2
    li t1, 0x1234567800000000
    li t2, -0x657f895e
    remw t3, t0, t1
    bne t3, t2, fail
    remuw t3, t0, t1
    bne t3, t2, fail
    rem t3, t0, zero
    bne t3, t0, fail
    li t0, 0x123456787fffffff
    li t2, 0x7fffffff
    remw t3, t0, zero
    bne t3, t2, fail
    j pass

#elif defined(TEST_zicond)
    li t0, 0x8000000000000123
    li t1, 0x100000000      /* Nonzero only in the high word. */
    /* Use .insn so the baseline assembler flags need no new extension. */
    .insn r 0x33, 5, 0x07, t2, t0, zero  /* czero.eqz */
    bnez t2, fail
    .insn r 0x33, 7, 0x07, t2, t0, zero  /* czero.nez */
    bne t2, t0, fail
    .insn r 0x33, 5, 0x07, t2, t0, t1
    bne t2, t0, fail
    .insn r 0x33, 7, 0x07, t2, t0, t1
    bnez t2, fail

    /* Forward a condition and then a result without an intervening bubble
       in the instruction stream. Overlap destination with the value source. */
    addi t1, zero, 1
    addi t0, t0, 1
    .insn r 0x33, 5, 0x07, t0, t0, t1
    .insn r 0x33, 7, 0x07, t2, t0, zero
    li t3, 0x8000000000000124
    bne t2, t3, fail
    .insn r 0x33, 7, 0x07, zero, t2, zero
    bnez zero, fail
    j pass

#elif defined(TEST_zicond_illegal)
    la s0, zicond_bad_word
    li s1, 2
zicond_bad_word:
    .insn r 0x3b, 5, 0x07, t0, t1, t2   /* No czero.eqz on OP-32. */
    j fail

#elif defined(TEST_pmp_upper_bank)
    li t0, -1
    .irp csr, pmpcfg2, pmpaddr8, pmpaddr9, pmpaddr10, pmpaddr11, pmpaddr12, pmpaddr13, pmpaddr14, pmpaddr15
    csrrw t1, \csr, t0
    bnez t1, fail
    csrr t1, \csr
    bnez t1, fail
    .endr
    j pass

#elif defined(TEST_pmp_lock_csrs)
    /* Entry 4 is locked TOR. Entry 7 is locked even with A=OFF. */
    li t0, 0x80000
    csrw pmpaddr3, t0
    li t1, 0x80100
    csrw pmpaddr4, t1
    li t2, 0x80200
    csrw pmpaddr7, t2
    li t3, 0x8000008900000000
    csrw pmpcfg0, t3

    csrw pmpaddr3, zero
    csrw pmpaddr4, zero
    csrw pmpaddr7, zero
    csrr t4, pmpaddr3
    bne t4, t0, fail
    csrr t4, pmpaddr4
    bne t4, t1, fail
    csrr t4, pmpaddr7
    bne t4, t2, fail

    /* Neighbor config and the unrelated address remain writable. */
    li t0, 0x01000000
    csrw pmpcfg0, t0
    or t0, t0, t3
    csrr t4, pmpcfg0
    bne t4, t0, fail
    csrw pmpaddr2, t1
    csrr t4, pmpaddr2
    bne t4, t1, fail
    j pass

#elif defined(TEST_pmp_lock_access)
    la s4, pmp_payload
    srli t0, s4, 2
    ori t0, t0, 1 /* 16-byte NAPOT. */
    csrw pmpaddr0, t0
    addi t0, s4, 16
    srli t0, t0, 2
    ori t0, t0, 1
    csrw pmpaddr1, t0
    li t0, 0x19 /* Unlocked read only still allows a machine store. */
    csrw pmpcfg0, t0
    li s5, 0x1234
    sd s5, 0(s4)
    ld t0, 0(s4)
    bne t0, s5, fail
    li t0, 0x9899 /* Entry 1 locked deny-all, entry 0 locked read-only. */
    csrw pmpcfg0, t0
    sfence.vma
    ld t0, 0(s4)
    bne t0, s5, fail

    la s0, pmp_store
    li s1, 7
    mv s2, s4
    la s3, after_pmp_store
pmp_store:
    sd zero, 0(s4)
    j fail
after_pmp_store:
    ld t0, 0(s4)
    bne t0, s5, fail

    la s0, pmp_load
    li s1, 5
    addi s2, s4, 16
    la s3, after_pmp_load
pmp_load:
    ld t0, 0(s2)
    j fail
after_pmp_load:
    addi s0, s4, 8
    li s1, 1
    mv s2, s0
    la s3, after_pmp_exec
    jalr zero, 0(s0)
after_pmp_exec:
    /* A permitted compressed instruction shares its fetch word with a
       non-executable TOR entry. The fetch word is not the PMP access. */
    la t0, pmp_tor_code
    srli t1, t0, 2
    csrw pmpaddr2, t1
    addi t1, t1, 1
    csrw pmpaddr3, t1
    addi t1, t1, 1
    csrw pmpaddr4, t1
    li t1, 0x888c000000
    csrs pmpcfg0, t1
    sfence.vma
    jalr ra, 2(t0)
    j pass
.balign 8
pmp_tor_code:
    .option push
    .option rvc
    c.nop
    c.jr ra
    .option pop
    .word 0
.balign 16
pmp_payload:
    .dword 0
    j fail /* Reaching this instruction means the execute check failed. */
    nop
    .dword 0, 0

#elif defined(TEST_fetch_pma_bare)
    li s0, 0x18000002 /* Unmapped physical address. */
    li s1, 1
    mv s2, s0
    la s3, after_unmapped
    jalr zero, 0(s0)
after_unmapped:
    li s0, 0x02000002 /* ACLINT is mapped but not executable. */
    mv s2, s0
    la s3, pass
    jalr zero, 0(s0)

#elif defined(TEST_data_pma_bare)
    li s4, 0x18000000
    expect_data_fault 5, lb t0, 0(s4)
    expect_data_fault 7, sd zero, 0(s4)
    expect_data_fault 5, lr.w t0, (s4)
    expect_data_fault 7, sc.w t0, zero, (s4)
    expect_data_fault 7, amoadd.w t0, zero, (s4)
    addi s4, s4, 1
    expect_data_fault 5, lh t0, 0(s4)
    expect_data_fault 7, sh zero, 0(s4)
    li s4, 0x80000001
    expect_data_fault 4, lr.w t0, (s4)
    expect_data_fault 6, sc.w t0, zero, (s4)
    j pass

#elif defined(TEST_fetch_pma_sv39) || defined(TEST_data_pma_sv39)
    /* Allow S-mode RAM and the page-table walk; the fault is not from PMP. */
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 15
    csrw pmpcfg0, t0

    la t0, fetch_pt_root
    la t1, fetch_pt_l1
    srli t2, t1, 12
    slli t2, t2, 10
    ori t2, t2, 1
    sd t2, 8(t0) /* VA 0x40000000. */
    li t2, 0x200000cf
    sd t2, 16(t0) /* Identity map test code and data on trap return. */
    la t3, fetch_pt_l0
    srli t2, t3, 12
    slli t2, t2, 10
    ori t2, t2, 1
    sd t2, 0(t1)

    la t2, fetch_payload_page
    srli t2, t2, 12
    slli t2, t2, 10
    ori t2, t2, 0x4b /* V, R, X, A. */
    sd t2, 0(t3)
    li t2, 0x060000cf /* Next virtual page maps to PA 0x18000000, RWX. */
    sd t2, 8(t3)

    srli t0, t0, 12
    li t1, 0x8000000000000000
    or t0, t0, t1
    csrw satp, t0
    sfence.vma
    li t0, 0x1800
    csrc mstatus, t0
    li t0, 0x800
    csrs mstatus, t0
#ifdef TEST_fetch_pma_sv39
    li s0, 0x40000ffe /* First parcel is executable RAM. */
    li s1, 1
    li s2, 0x40001000 /* Fault address is the second parcel's VA. */
    la s3, pass
    csrw mepc, s0
    mret
#else
    la t0, supervisor_data
    csrw mepc, t0
    mret
supervisor_data:
    li s4, 0x40001000
    expect_data_fault 5, ld t0, 0(s4)
    expect_data_fault 7, sw zero, 0(s4)
    addi s4, s4, 1
    expect_data_fault 5, lh t0, 0(s4)
    expect_data_fault 7, sh zero, 0(s4)
    j pass
#endif

#elif defined(TEST_ptw_pma)
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 15
    csrw pmpcfg0, t0
    li t0, 0x8000000000018000 /* Sv39 root at unmapped PA 0x18000000. */
    csrw satp, t0
    sfence.vma
    li s4, 0x40000000
    li t0, 0x1800
    csrc mstatus, t0
    li t0, 0x20800 /* MPRV=1, MPP=S. */
    csrs mstatus, t0
    expect_data_fault 5, ld t0, 0(s4)
    li t0, 0x20800
    csrs mstatus, t0
    expect_data_fault 7, sd zero, 0(s4)
    li t0, 0x1800
    csrc mstatus, t0
    li t0, 0x800
    csrs mstatus, t0
    mv s0, s4
    li s1, 1
    mv s2, s0
    la s3, pass
    csrw mepc, s0
    mret

#elif defined(TEST_compressed_mtval)
    la s0, compressed_illegal
    li s1, 2
compressed_illegal:
    .2byte 0x2000 /* C.FLD encoding with D absent. */
    .2byte 0x1235 /* Make a 32-bit fetch distinguishable from the exception value. */
    j fail

#elif defined(TEST_fence_i)
    la t0, patched
    jalr ra, 0(t0)
    bnez a0, fail
    li t1, 0x00100513 /* addi a0, zero, 1 */
    sw t1, 0(t0)
    .word 0xfff7978f /* FENCE.I with nonzero imm, rs1, and rd. */
    jalr ra, 0(t0)
    li t1, 1
    bne a0, t1, fail
    j pass
.balign 4
patched:
    addi a0, zero, 0
    ret

#elif defined(TEST_stvec)
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 15
    csrw pmpcfg0, t0
    csrsi medeleg, 8 /* Delegate breakpoint to S-mode. */
    la t0, fail
    csrw stvec, t0
    li t0, 0x1800
    csrc mstatus, t0
    li t0, 0x800
    csrs mstatus, t0
    la t0, supervisor_entry
    csrw mepc, t0
    mret
supervisor_entry:
    la t0, supervisor_trap
    csrw stvec, t0
breakpoint:
    ebreak
    j fail
.balign 4
supervisor_trap:
    csrr t0, scause
    li t1, 3
    bne t0, t1, fail
    csrr t0, sepc
    la t1, breakpoint
    bne t0, t1, fail
    csrr t0, stval
    bne t0, t1, fail
    j pass
#else
#error Select an architectural regression
#endif

.balign 4
trap:
#if defined(TEST_xret_mprv)
    csrr t0, mcause
    bne t0, s1, fail
    csrr t0, mstatus
    and t0, t0, s4
    bnez t0, fail
    li t1, 9
    beq s1, t1, pass
    mv s1, t1
    li t0, 0x100
    csrs sstatus, t0
    csrs mstatus, s4
    la t0, xret_s_ecall
    csrw sepc, t0
    sret                      /* SRET from M to S also clears MPRV. */
#elif defined(TEST_pmp_lock_access) || defined(TEST_fetch_pma_bare) || defined(TEST_fetch_pma_sv39) || \
    defined(TEST_data_pma_bare) || defined(TEST_data_pma_sv39) || defined(TEST_ptw_pma)
    csrr t0, mepc
    bne t0, s0, fail
    csrr t0, mcause
    bne t0, s1, fail
    csrr t0, mtval
    bne t0, s2, fail
#ifdef TEST_ptw_pma
    li t1, 1
    bne s1, t1, 1f
    csrw satp, zero  /* Let the final S-mode return fetch in bare mode. */
    sfence.vma
1:
#endif
    csrw mepc, s3
    mret
#elif defined(TEST_mconfigptr) || defined(TEST_hpm_s) || defined(TEST_hpm_u) || defined(TEST_scounterenw) || defined(TEST_compressed_mtval) || defined(TEST_zicond_illegal)
    csrr t0, mepc
    bne t0, s0, fail
    csrr t0, mcause
    bne t0, s1, fail
#ifdef TEST_compressed_mtval
    csrr t0, mtval
    li t1, 0x2000
    bne t0, t1, fail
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
.globl tohost
tohost: .dword 0

#if defined(TEST_fetch_pma_sv39) || defined(TEST_data_pma_sv39)
/* Writable in physical RAM in the test image, initially zero-filled. */
.section .data,"aw"
.balign 4096
fetch_pt_root: .zero 4096
fetch_pt_l1: .zero 4096
fetch_pt_l0: .zero 4096
fetch_payload_page:
    .zero 4094
    .2byte 0x0013 /* First parcel of a 32-bit NOP. */
#endif
