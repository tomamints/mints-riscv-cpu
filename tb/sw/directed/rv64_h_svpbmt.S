/* Guest fetch, loads and stores through Sv39 and Sv39x4 with PBMT. */
.option norvc
.option norelax
.equ PBMTE, 1 << 62
.equ NC, 1 << 61
.equ IO, 2 << 61
.equ RESERVED, 3 << 61
.equ GPA_CODE, 0x8000000000
.equ GPA_DATA, GPA_CODE + 0x1000
.equ GPA_ROOT, GPA_CODE + 0x2000
.equ GPA_MID,  GPA_CODE + 0x3000
.equ GPA_LEAF, GPA_CODE + 0x4000
.equ VS_CODE,  0x40000000
.equ VS_DATA,  VS_CODE + 0x1000
.equ VS_PTES,  VS_CODE + 0x2000

#if defined(TEST_menvcfg_sync)
#define PBMT_SYNC 1
#define SYNC_CFG menvcfg
#define SYNC_CAUSE mcause
#define SYNC_EPC mepc
#define SYNC_TVAL mtval
#define SYNC_GPA mtval2
#define SYNC_RET mret
#elif defined(TEST_henvcfg_sync)
#define PBMT_SYNC 1
#define SYNC_CFG henvcfg
#define SYNC_CAUSE scause
#define SYNC_EPC sepc
#define SYNC_TVAL stval
#define SYNC_GPA htval
#define SYNC_RET sret
#endif

.macro expect reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro map table, offset, target, flags, attr=0, physical=1
    .if \physical
        la t0, \target
    .else
        li t0, \target
    .endif
    srli t0, t0, 2
    li t1, \attr | \flags
    or t0, t0, t1
    la t1, \table
    li t2, \offset
    add t1, t1, t2
    sd t0, 0(t1)
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
#if defined(TEST_henvcfg_sync)
    la t0, sync_handler
    csrw stvec, t0
    li t0, (1 << 10) | (1 << 13)  /* VS ECALL and VS load page fault to HS. */
    csrw medeleg, t0
#if EXPECT_STATEEN
    li t0, 1 << 62              /* Permit HS access to henvcfg. */
    csrs mstateen0, t0
#endif
#endif
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    li t0, PBMTE
    csrw henvcfg, t0              /* Read-only zero while menvcfg.PBMTE is zero. */
    csrr t1, henvcfg
    and t1, t1, t0
    bnez t1, fail
#if !defined(TEST_g_disabled) && !defined(TEST_implicit_disabled)
    csrs menvcfg, t0
#if !defined(TEST_vs_disabled) && !defined(TEST_g_only)
    csrs henvcfg, t0
    csrr t1, henvcfg
    and t1, t1, t0
    bne t1, t0, fail
#endif
#endif

#if !defined(TEST_vs_only)
    map g_root, 4096, g_mid, 1
    map g_mid, 0, g_leaf, 1
#if defined(TEST_inherit) || defined(TEST_override) || defined(TEST_g_only) || defined(TEST_retag) || defined(TEST_vs_retag)
    map g_leaf, 0, guest_code, 0xdb, NC
#else
    map g_leaf, 0, guest_code, 0xdb
#endif
#if defined(TEST_override)
    map g_leaf, 8, guest_data, 0xd7, IO
    map g_leaf, 16, vs_root, 0xd3, NC
    map g_leaf, 32, vs_leaf, 0xd3, IO
#else
    map g_leaf, 8, guest_data, 0xd7, NC
#if defined(TEST_implicit_disabled)
    map g_leaf, 16, vs_root, 0xd3, NC
#else
    map g_leaf, 16, vs_root, 0xd3
#endif
#if defined(TEST_vs_retag)
    map g_leaf, 32, vs_leaf, 0xd7
#else
    map g_leaf, 32, vs_leaf, 0xd3
#endif
#endif
    map g_leaf, 24, vs_mid, 0xd3

    la t0, g_root
    srli t0, t0, 12
    li t1, 1 << 63
    or t0, t0, t1
    csrw hgatp, t0
#endif

#if defined(TEST_g_only)
    li t0, GPA_CODE
    li a1, GPA_DATA
#else
#if defined(TEST_vs_only)
    map vs_root, 8, vs_mid, 1
    map vs_mid, 0, vs_leaf, 1
    map vs_leaf, 0, guest_code, 0xcb, NC
    map vs_leaf, 8, guest_data, 0xc7, NC
    la t0, vs_root
    srli t0, t0, 12
#else
    map vs_root, 8, GPA_MID, 1, 0, 0
    map vs_mid, 0, GPA_LEAF, 1, 0, 0
#if defined(TEST_override)
    map vs_leaf, 0, GPA_CODE, 0xcb, IO, 0
#else
    map vs_leaf, 0, GPA_CODE, 0xcb, 0, 0
#endif
#if defined(TEST_override) || defined(TEST_vs_disabled) || defined(TEST_henvcfg_sync)
    map vs_leaf, 8, GPA_DATA, 0xc7, NC, 0
#elif defined(TEST_vs_reserved)
    map vs_leaf, 8, GPA_DATA, 0xc7, RESERVED, 0
#else
    map vs_leaf, 8, GPA_DATA, 0xc7, 0, 0
#endif
#if defined(TEST_vs_retag)
    map vs_leaf, 16, GPA_LEAF, 0xc7, 0, 0
#endif
    li t0, GPA_ROOT >> 12
#endif
    li t1, 1 << 63
    or t0, t0, t1
    csrw vsatp, t0
    li t0, VS_CODE
    li a1, VS_DATA
#endif
    fence rw, rw
    hfence.gvma zero, zero
    csrw mepc, t0
    li t0, (1 << 39) | (1 << 11)   /* MPV=1, MPP=S. */
    csrw mstatus, t0
    li a2, 0x5678
    li a3, 0x6789
    li s4, 0
    mret

.balign 4
trap:
#if defined(TEST_menvcfg_sync)
    j sync_handler
#elif defined(TEST_henvcfg_sync)
    j fail
#else
    csrr t0, mcause
#if defined(TEST_g_disabled) || defined(TEST_implicit_disabled) || defined(TEST_vs_disabled) || defined(TEST_vs_reserved)
#if defined(TEST_g_disabled)
    expect t0, 21
    csrr t0, mtval
    expect t0, VS_DATA
    csrr t0, mtval2
    expect t0, GPA_DATA >> 2
#elif defined(TEST_implicit_disabled)
    expect t0, 20
    csrr t0, mtval
    expect t0, VS_CODE
    csrr t0, mtval2
    expect t0, (GPA_ROOT + 8) >> 2
#else
    expect t0, 13
    csrr t0, mtval
    expect t0, VS_DATA
    csrr t0, mtval2
    expect t0, 0
#endif
    la t0, guest_data
    ld t0, 0(t0)
    expect t0, 0x1234
#else
    expect t0, 10
#if defined(TEST_retag)
    bnez s4, retagged
#endif
    expect s2, 0x1234
    expect s3, 0x2345
#if defined(TEST_vs_retag)
    expect s6, 0x5678
    expect s7, 0x6789
#endif
#if defined(TEST_retag)
    /* A changed G-stage attribute must take effect after HFENCE.GVMA. */
    map g_leaf, 8, guest_data, 0xd7, IO
    fence rw, rw
    hfence.gvma zero, zero
    li s4, 1
    li t0, VS_CODE
    csrw mepc, t0
    mret
retagged:
    expect s2, 0x5678
    expect s3, 0x6789
#endif
    la t1, guest_data
    ld t0, 0(t1)
    expect t0, 0x5678
    ld t0, 8(t1)
    expect t0, 0x6789
#endif
    li a0, 1
    j report
#endif

#ifdef PBMT_SYNC
/* Touch the same cached translation before disabling PBMTE and again after
 * re-enabling it. Neither transition edits the page tables. */
.macro pbmt_sync_fences
#if defined(TEST_menvcfg_sync)
    sfence.vma zero, zero
    hfence.gvma zero, zero
#else
    hfence.vvma zero, zero
#endif
.endm

.macro sync_guest_pc label
    la t0, \label
    la t1, guest_code
    sub t0, t0, t1
    li t1, VS_CODE
    add t0, t0, t1
    bne t3, t0, fail
.endm

.balign 4
sync_handler:
    csrr t2, SYNC_CAUSE
    csrr t3, SYNC_EPC
    beqz s4, sync_disable
    li t0, 1
    beq s4, t0, sync_fault
    expect s4, 2
    expect t2, 10
    sync_guest_pc sync_done
    expect s2, 0x5678
    expect s3, 0x6789
    li a0, 1
    j report

sync_disable:
    expect t2, 10
    sync_guest_pc sync_start
    expect s2, 0x1234
    expect s3, 0x2345
    li t4, PBMTE
    csrc SYNC_CFG, t4
    pbmt_sync_fences
    csrr t0, henvcfg
    and t0, t0, t4
    bnez t0, fail
    li s4, 1
    addi t3, t3, 4
    csrw SYNC_EPC, t3
    SYNC_RET

sync_fault:
#if defined(TEST_menvcfg_sync)
    expect t2, 21
    csrr t0, SYNC_GPA
    expect t0, GPA_DATA >> 2
#else
    expect t2, 13
    csrr t0, SYNC_GPA
    expect t0, 0
#endif
    sync_guest_pc sync_load
    csrr t0, SYNC_TVAL
    expect t0, VS_DATA
    li t4, PBMTE
    csrs SYNC_CFG, t4
    pbmt_sync_fences
    li s4, 2
    SYNC_RET
#endif

fail:
    li a0, 3
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.balign 4096
.globl guest_code
guest_code:
    ld s2, 0(a1)
    ld s3, 8(a1)
    sd a2, 0(a1)
    sd a3, 8(a1)
#if defined(TEST_vs_retag)
    /* Change the cached VS mapping without leaving guest mode. */
    li t0, VS_PTES
    ld t1, 8(t0)
    li t2, IO
    or t1, t1, t2
    sd t1, 8(t0)
    sfence.vma zero, zero
    ld s6, 0(a1)
    ld s7, 8(a1)
    sd a2, 0(a1)
    sd a3, 8(a1)
#endif
#ifdef PBMT_SYNC
sync_start:
    ecall
sync_load:
    ld s2, 0(a1)
    ld s3, 8(a1)
sync_done:
#endif
    ecall

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0

.section .data,"aw"
.balign 16384
g_root:  .zero 16384
.balign 4096
g_mid:   .zero 4096
g_leaf:  .zero 4096
vs_root: .zero 4096
vs_mid:  .zero 4096
vs_leaf: .zero 4096
.globl guest_data
guest_data: .dword 0x1234, 0x2345
