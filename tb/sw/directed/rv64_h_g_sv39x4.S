/* Guest physical pages in root slot 512, backed by unrelated system pages. */
.option norvc
.option norelax

#ifdef TEST_lrsc_long
#define TEST_lrsc_posted
#endif
#ifdef TEST_lrsc_posted
#define TEST_lrsc_d
#endif
#if defined(TEST_lrsc_wlo) || defined(TEST_lrsc_whi) || defined(TEST_lrsc_d)
#define TEST_lrsc
.equ LRSC_INITIAL, 0x8000000080001234
#if defined(TEST_lrsc_whi)
.equ LRSC_FINAL, 0x8000000180001234
#else
.equ LRSC_FINAL, 0x8000000080001235
#endif
#endif

/* Reuse the repair-and-retry case to verify HINVAL with its ordering pair. */
#if defined(TEST_retry_hinval)
#define TEST_retry
.macro invalidate_guest
    .word 0x18000073        /* sfence.w.inval */
    .word 0x26000073        /* hinval.vvma zero, zero */
    .word 0x66000073        /* hinval.gvma zero, zero */
    .word 0x18100073        /* sfence.inval.ir */
.endm
#else
.macro invalidate_guest
    hfence.gvma zero, zero
.endm
#endif

.equ GPA_BASE,  0x8000000000
.equ GPA_CODE,  GPA_BASE + 0x0000
.equ GPA_DATA,  GPA_BASE + 0x1000
.equ GPA_ROOT,  GPA_BASE + 0x2000
.equ GPA_MID,   GPA_BASE + 0x3000
.equ GPA_LEAF,  GPA_BASE + 0x4000
.equ GPA_ALT,   GPA_BASE + 0x5000
.equ VS_CODE,   0x40000000
.equ VS_DATA,   0x40001000
.equ VS_PTES,   0x40002000

.macro expect reg, val
    li t6, \val
    bne \reg, t6, fail
.endm

.macro map_phys name, flags, table, offset
    la t0, \name
    srli t0, t0, 2
    ori t0, t0, \flags
    la t1, \table
    li t2, \offset
    add t1, t1, t2
    sd t0, 0(t1)
.endm

.macro map_gpa gpa, flags, table, offset
    li t0, (\gpa >> 2) | \flags
    la t1, \table
    sd t0, \offset(t1)
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_trap
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    csrw satp, zero
    csrw hedeleg, zero

    map_phys g_mid, 1, g_root, 4096 /* 11-bit top index 512. */
    map_phys g_leaf, 1, g_mid, 0
#if defined(TEST_fetch_fault)
    map_phys guest_payload, 0xd3, g_leaf, 0  /* G read-only. */
#else
    map_phys guest_payload, 0xdf, g_leaf, 0
#endif
#if defined(TEST_load_fault) || defined(TEST_retry)
    map_phys page_data, 0xc7, g_leaf, 8      /* G U=0, never guest-accessible. */
#elif defined(TEST_store_fault)
    map_phys page_data, 0xd3, g_leaf, 8
#else
    map_phys page_data, 0xd7, g_leaf, 8
#endif
#if !defined(TEST_implicit_fault)
    map_phys vs_root, 0xd3, g_leaf, 16
#endif
    map_phys vs_mid, 0xd3, g_leaf, 24
#if defined(TEST_cached_vs_remap)
    map_phys vs_leaf, 0xd7, g_leaf, 32
    map_phys page_alt, 0xd7, g_leaf, 40
#else
    map_phys vs_leaf, 0xd3, g_leaf, 32
#ifdef TEST_lrsc_posted
    map_phys page_alt, 0xd7, g_leaf, 40
#endif
#endif

#if !defined(TEST_g_only)
    map_gpa GPA_MID, 1, vs_root, 8
    map_gpa GPA_LEAF, 1, vs_mid, 0
    map_gpa GPA_CODE, 0xcb, vs_leaf, 0
#if defined(TEST_split_fetch)
    map_gpa GPA_DATA, 0xcb, vs_leaf, 8
#elif !defined(TEST_vs_fault) && !defined(TEST_vstval)
    map_gpa GPA_DATA, 0xc7, vs_leaf, 8
#endif
#if defined(TEST_cached_vs_remap)
    map_gpa GPA_LEAF, 0xc7, vs_leaf, 16
#elif defined(TEST_lrsc_posted)
    map_gpa GPA_ALT, 0xc7, vs_leaf, 16
#endif
    li t0, (1 << 63) | (GPA_ROOT >> 12)
    csrw vsatp, t0
#else
    csrw vsatp, zero
#endif
    fence rw, rw
    la t0, g_root
    srli t0, t0, 12
    li t1, 1 << 63
    or t0, t0, t1
    csrw hgatp, t0
    csrr t1, hgatp
    bne t0, t1, fail
    hfence.gvma zero, zero

#if defined(TEST_mprv)
    li t0, (1 << 39) | (1 << 17) | (1 << 11)
    csrw mstatus, t0
    li a1, VS_DATA
    ld t0, 0(a1)
    expect t0, 0x1234
    li t0, 0x4567
    sd t0, 0(a1)
    fence rw, rw
    csrw mstatus, zero
    la t0, page_data
    ld t0, 0(t0)
    expect t0, 0x4567
    j pass
#endif

#if defined(TEST_pmp_fault)
    /* M can set the tables up, but an implicit system-physical read
       of the 16 KiB G root must be denied by PMP before reaching RAM. */
    la t0, g_root
    srli t0, t0, 2
    li t1, 0x7ff
    or t0, t0, t1
    csrw pmpaddr0, t0
    li t0, -1
    csrw pmpaddr1, t0
    li t0, 0x1f18
    csrw pmpcfg0, t0
#elif defined(TEST_cached_pmp)
    /* The first word is accessible. A distinct offset in the same cached
       page is not. A guest TLB hit must still go through physical PMP. */
    la t0, page_data
    addi t0, t0, 8
    srli t0, t0, 2
    csrw pmpaddr0, t0
    li t0, -1
    csrw pmpaddr1, t0
    li t0, 0x1f10
    csrw pmpcfg0, t0
#endif

    li t0, (1 << 23) | (1 << 21) | (1 << 20) | (1 << 13) | (1 << 10) | (1 << 1)
#if defined(TEST_implicit_fault)
    li t0, 0                   /* Test the M trap bank for an implicit fault. */
#endif
#if defined(TEST_cached_vs_remap)
    /* Delegate the guest store page fault to HS. */
    li t1, 1 << 15
    or t0, t0, t1
#elif defined(TEST_cached_pmp)
    ori t0, t0, 1 << 5
#endif
#if defined(TEST_vstval)
    li t1, 1 << 13
    csrw hedeleg, t1
#endif
    csrw medeleg, t0
    li t0, 1 << 11
    csrw mstatus, t0
    li s0, 0
    la t0, host
    csrw mepc, t0
    mret

.balign 4
host:
    la t0, host_trap
    csrw stvec, t0
    li t0, 0x180
    csrs hstatus, t0
    li t0, 0x100
    csrs sstatus, t0
#if defined(TEST_g_only)
    li a1, GPA_DATA
    li t0, GPA_CODE
#else
    li a1, VS_DATA
    li t0, VS_CODE
#endif
#if defined(TEST_fetch_fault)
    addi t0, t0, 4             /* Trap value must not be the 8-byte chunk base. */
#elif defined(TEST_split_fetch)
    li t0, VS_CODE + 4094
#endif
#if defined(TEST_lrsc_whi)
    addi a1, a1, 4
#endif
#if defined(TEST_vs_fault)
    csrwi htval, 7              /* An ordinary VS-stage fault clears this. */
#endif
#if defined(TEST_vstval)
    csrwi htval, 7              /* The delegated VS trap must not touch HS state. */
    la t2, guest_trap
    la t1, guest_payload
    sub t2, t2, t1
    li t1, VS_CODE
    add t2, t2, t1
    csrw vstvec, t2
    csrr t1, vstvec
    bne t1, t2, fail
    csrwi vstval, 7
#endif
    csrw sepc, t0
    li a2, 0x4567
    sret

.balign 4
host_trap:
    csrr t0, scause
#if defined(TEST_retry)
    bnez s0, after_retry
    expect t0, 21
    csrr t0, htval
    expect t0, (GPA_DATA >> 2)
    map_phys page_data, 0xd7, g_leaf, 8
    invalidate_guest
    li s0, 1
    sret
after_retry:
#endif
#if defined(TEST_vstval)
    expect t0, 10              /* Only the guest handler's ECALL reaches HS. */
    expect s2, 0x57
    csrr t0, vstval
    expect t0, VS_DATA
    csrr t0, htval
    expect t0, 0
#elif defined(TEST_lrsc)
    expect t0, 10
    csrr t0, sepc
    la t1, lrsc_done_ecall
    la t2, guest_payload
    sub t1, t1, t2
    li t2, VS_CODE
    add t1, t1, t2
    bne t0, t1, fail
    la t0, page_data
    ld t1, 0(t0)
    expect t1, LRSC_FINAL
#ifdef TEST_lrsc_posted
    la t0, page_alt
    li t2, 8
1:  ld t1, 0(t0)
    expect t1, 0x65
    addi t0, t0, 8
    addi t2, t2, -1
    bnez t2, 1b
#endif
#elif defined(TEST_nested) || defined(TEST_g_only) || defined(TEST_retry)
    expect t0, 10
    expect s2, 0x1234
    la t0, page_data
    ld t1, 0(t0)
    expect t1, 0x4567
#elif defined(TEST_cached_pmp)
    expect t0, 5
    csrr t0, stval
    expect t0, VS_DATA + 8
    csrr t0, htval
    expect t0, 0
#elif defined(TEST_cached_vs_remap)
    expect t0, 15
    csrr t0, stval
    expect t0, VS_DATA
    csrr t0, htval
    expect t0, 0
    la t0, page_data
    ld t1, 0(t0)
    expect t1, 0x1234
    la t0, page_alt
    ld t1, 0(t0)
    expect t1, 0x6478
#elif defined(TEST_load_fault) || defined(TEST_store_fault) || defined(TEST_vs_fault)
#if defined(TEST_load_fault)
    expect t0, 21
#elif defined(TEST_store_fault)
    expect t0, 23
#else
    expect t0, 13
#endif
    csrr t0, stval
    expect t0, VS_DATA
    csrr t0, htval
#if defined(TEST_vs_fault)
    expect t0, 0
    csrr t0, htinst
    beqz t0, vs_inst_ok
    expect t0, 0x3903          /* Optional transformed LD s2 for this trap. */
vs_inst_ok:
#else
    expect t0, (GPA_DATA >> 2)
#endif
    csrr t0, hstatus
    andi t0, t0, 0x1c0
    expect t0, 0x1c0
    la t0, page_data
    ld t1, 0(t0)
    expect t1, 0x1234          /* A denied write cannot reach system memory. */
#elif defined(TEST_fetch_fault)
    expect t0, 20
    csrr t0, sepc
    expect t0, VS_CODE + 4
    csrr t0, stval
    expect t0, VS_CODE + 4
    csrr t0, htval
    expect t0, ((GPA_CODE + 4) >> 2)
#elif defined(TEST_split_fetch)
    expect t0, 20
    csrr t0, sepc
    expect t0, VS_CODE + 4094
    csrr t0, stval
    expect t0, VS_DATA
    csrr t0, htval
    expect t0, (GPA_DATA >> 2)
#elif defined(TEST_pmp_fault)
    expect t0, 1
    csrr t0, stval
    expect t0, VS_CODE
    csrr t0, htval
    expect t0, 0
    csrr t0, htinst
    expect t0, 0
#else
    j fail
#endif
    j pass

.balign 4
machine_trap:
#if defined(TEST_implicit_fault)
    csrr t0, mcause
    expect t0, 20
    csrr t0, mtval
    expect t0, VS_CODE
    csrr t0, mtval2
    expect t0, ((GPA_ROOT + 8) >> 2)
    csrr t0, mtinst
    expect t0, 0x3000
    csrr t0, mstatus
    srli t0, t0, 38
    andi t0, t0, 3
    expect t0, 3              /* Both MPV and GVA. */
    j pass
#else
    j fail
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
.balign 16384
g_root: .zero 16384
.balign 4096
g_mid:  .zero 4096
g_leaf: .zero 4096
vs_root: .zero 4096
vs_mid:  .zero 4096
vs_leaf: .zero 4096

.balign 4096
guest_payload:
#if defined(TEST_split_fetch)
    .space 4094
    .half 0x0013              /* Low half of a 32-bit NOP. */
#else
#if defined(TEST_vstval)
    ld s2, 0(a1)
    j .
.balign 4
guest_trap:
    csrr t0, scause
    li t1, 13
    bne t0, t1, .
    csrr t0, stval
    bne t0, a1, .
    csrr t0, sepc
    li t1, VS_CODE
    bne t0, t1, .
    li s2, 0x57
    ecall
    j .
#elif defined(TEST_cached_vs_remap)
    ld t0, 0(a1)
    expect t0, 0x1234
    ld t0, 0(a1)             /* Reuse the successful read translation. */
    expect t0, 0x1234
    li t1, VS_PTES
    li t0, (GPA_ALT >> 2) | 0x43 /* New leaf is readable, not writable. */
    sd t0, 8(t1)
    sfence.vma a1, zero
    ld t0, 0(a1)
    expect t0, 0x6478
    sd a2, 0(a1)             /* The cached read must not authorize a store. */
#elif defined(TEST_cached_pmp)
    ld t0, 0(a1)
    expect t0, 0x1234
    lw t0, 8(a1)             /* Same translation, denied physical offset. */
    j fail
#elif defined(TEST_store_fault)
    sd a2, 0(a1)
#elif defined(TEST_lrsc)
#ifdef TEST_lrsc_posted
    /* Warm only the unrelated scratch mapping, then leave posted stores
       ahead of the first LR to the still-cold data mapping. */
    li a4, VS_PTES
    sd zero, 64(a4)
    fence rw, rw
    li a3, 32
    li t0, 0x65
    sd t0, 0(a4)
    sd t0, 8(a4)
    sd t0, 16(a4)
    sd t0, 24(a4)
    sd t0, 32(a4)
    sd t0, 40(a4)
    sd t0, 48(a4)
posted_tail:
    sd t0, 56(a4)
#else
    /* LR is the first guest data access and both stages use 4 KiB leaves. */
    li a3, 32
#endif
    .option push
    .option rvc
lrsc_first:
#if defined(TEST_lrsc_d)
    lr.d.aq t0, (a1)
#else
    lr.w.aq t0, (a1)
#endif
    c.addi t0, 1
#ifdef TEST_lrsc_long
    /* Eleven intervening instructions. LR, SC and the three retry
       instructions bring the complete retry loop to exactly sixteen. */
    .option push
    .option norvc
    .rept 5
    addi t0, t0, 0
    .endr
    .option pop
    .rept 5
    c.nop
    .endr
    .if (. - lrsc_first) != 36
    .error "unexpected maximum-length LR/SC sequence encoding"
    .endif
#endif
sc_first:
#if defined(TEST_lrsc_d)
    sc.d.rl a5, t0, (a1)
#else
    sc.w.rl a5, t0, (a1)
#endif
    c.beqz a5, lrsc_done_ecall
    c.addi a3, -1
    c.bnez a3, lrsc_first
    .option pop
lrsc_exhausted:
    ecall                     /* The HS handler rejects this PC. */
    j lrsc_exhausted
lrsc_done_ecall:
#else
    ld s2, 0(a1)
    sd a2, 0(a1)
    fence rw, rw
#endif
    ecall
1:  j 1b
#endif

.balign 4096
#if defined(TEST_lrsc)
page_data: .dword LRSC_INITIAL
#else
page_data: .dword 0x1234
#endif
#if defined(TEST_cached_vs_remap) || defined(TEST_lrsc_posted)
.balign 4096
page_alt: .dword 0x6478
#endif
