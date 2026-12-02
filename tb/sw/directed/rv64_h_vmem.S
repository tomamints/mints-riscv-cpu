/* HLV/HLVX/HSV exercise an explicit guest context without entering it. */
.option norvc
.option norelax

.equ GPA,        0x8000000000
.equ VS_CODE,    0x40000000
.equ VS_DATA,    VS_CODE + 4096
.equ PATTERN,    0x88776655fffefc80
.equ TAG7,       0xaa00000000000000
.equ TAG16,      0xbeef000000000000

.macro expect reg, val
    li t6, \val
    bne \reg, t6, fail
.endm
.macro expect_pc reg, label
    la t6, \label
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
.macro map_gpa offset, flags, table, index
    li t0, ((GPA + \offset) >> 2) | \flags
    la t1, \table
    sd t0, \index(t1)
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
#if defined(TEST_henvcfg) && EXPECT_STATEEN
    li t0, 1 << 62
    csrw mstateen0, t0
#endif
#if defined(TEST_exec_pmp)
    la t0, page_data
    srli t0, t0, 2
    ori t0, t0, 0x1ff
    csrw pmpaddr0, t0
    li t0, -1
    csrw pmpaddr1, t0
    li t0, 0x1f1c             /* Data target execute-only in PMP. */
    csrw pmpcfg0, t0
#else
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
#endif
    csrw satp, zero
    csrw hedeleg, zero
    map_phys g_mid, 1, g_root, 4096
    map_phys g_leaf, 1, g_mid, 0
    map_phys guest_code, 0xdb, g_leaf, 0
#if defined(TEST_exec) || defined(TEST_exec_sum) || defined(TEST_exec_pmp) || defined(TEST_vs_noexec) || defined(TEST_ssnpm_hlvx)
    map_phys page_data, 0x59, g_leaf, 8 /* G X-only. */
#else
    map_phys page_data, 0xd7, g_leaf, 8
#endif
    map_phys vs_root, 0xd3, g_leaf, 16
    map_phys vs_mid, 0xd3, g_leaf, 24
    map_phys vs_leaf, 0xd3, g_leaf, 32
    map_gpa 0x3000, 1, vs_root, 8
    map_gpa 0x4000, 1, vs_mid, 0
#if defined(TEST_ssnpm_vu)
    map_gpa 0, 0x5b, vs_leaf, 0
#else
    map_gpa 0, 0x4b, vs_leaf, 0
#endif
#if defined(TEST_exec_sum)
    map_gpa 0x1000, 0x59, vs_leaf, 8 /* VS X-only and U=1. */
#elif defined(TEST_exec) || defined(TEST_g_noexec) || defined(TEST_exec_pmp) || defined(TEST_ssnpm_hlvx)
    map_gpa 0x1000, 0x49, vs_leaf, 8 /* VS X-only and U=0. */
#elif defined(TEST_user) || defined(TEST_ssnpm_vu) || defined(TEST_ssnpm_hu)
    map_gpa 0x1000, 0xd7, vs_leaf, 8
#else
    map_gpa 0x1000, 0xc7, vs_leaf, 8
#endif
    fence rw, rw
    li t0, (1 << 63) | ((GPA + 0x2000) >> 12)
    csrw vsatp, t0
    la t0, g_root
    srli t0, t0, 12
    li t1, 1 << 63
    or t0, t0, t1
    csrw hgatp, t0
    hfence.gvma zero, zero
    hfence.vvma zero, zero

#if defined(TEST_ssnpm_vs) || defined(TEST_ssnpm_hlvx)
    li t0, 2 << 32
    csrw henvcfg, t0
    li t1, 1 << 32          /* Reserved PMM must not select a fourth mode. */
    csrw henvcfg, t1
    csrr t1, henvcfg
    srli t1, t1, 32
    andi t1, t1, 3
    li t2, 1
    beq t1, t2, fail
    csrw henvcfg, t0        /* WARL may choose any legal readback. */
    csrr t1, henvcfg
    expect t1, (2 << 32)
#elif defined(TEST_ssnpm_vu)
    li t0, 3 << 32
    csrw senvcfg, t0
#endif

#if defined(TEST_mmode)
    li a1, VS_DATA
    li t0, 1 << 8
    csrw hstatus, t0
    li t0, 1 << 17           /* MPRV=1 while MPP=U, MPV=0. */
    csrw mstatus, t0
    hlv.d s2, (a1)           /* Explicit guest access uses SPVP, not MPP. */
    csrw mstatus, zero
    expect s2, PATTERN
    j pass
#endif

    li t0, (1 << 22) | (1 << 21) | (1 << 13) | (1 << 10) | (1 << 8) | (1 << 5) | (1 << 2)
    csrw medeleg, t0
    li t0, 1 << 11
    csrw mstatus, t0
    la t0, host
    csrw mepc, t0
    li s0, 0
    mret

.balign 4
host:
    la t0, host_trap
    csrw stvec, t0
    li a1, VS_DATA
    li t0, 1 << 8
    csrw hstatus, t0          /* SPVP=VS by default. */
#if defined(TEST_henvcfg)
    li t0, 1
    csrw henvcfg, t0
    csrr t0, henvcfg
    andi t0, t0, 1
    expect t0, 1
    csrw henvcfg, zero
    csrr t0, henvcfg
    expect t0, 0
    j pass
#elif defined(TEST_widths)
    hlv.b t0, (a1)
    expect t0, -128
    hlv.bu t0, (a1)
    expect t0, 0x80
    hlv.h t0, (a1)
    expect t0, -896
    hlv.hu t0, (a1)
    expect t0, 0xfc80
    hlv.w t0, (a1)
    expect t0, 0xfffffffffffefc80
    hlv.wu t0, (a1)
    expect t0, 0xfffefc80
    hlv.d s2, (a1)
    expect s2, PATTERN

    li t0, 0xaa
    addi t1, a1, 8
    hsv.b t0, (t1)
    li t0, 0xbbcc
    addi t1, a1, 10
    hsv.h t0, (t1)
    li t0, 0xddeeff12
    addi t1, a1, 12
    hsv.w t0, (t1)
    li t0, 0xabcdeffedcba1234
    addi t1, a1, 16
    hsv.d t0, (t1)
    fence rw, rw
    la t0, page_data
    ld t1, 0(t0)
    expect t1, PATTERN
    ld t1, 8(t0)
    expect t1, 0xddeeff12bbcc77aa
    ld t1, 16(t0)
    expect t1, 0xabcdeffedcba1234
    j pass
#elif defined(TEST_exec) || defined(TEST_exec_sum)
#if defined(TEST_exec_sum)
    li t0, 1 << 18
    csrw vsstatus, t0
#endif
    hlvx.hu t0, (a1)
    expect t0, 0xfc80
    hlvx.wu t0, (a1)
    expect t0, 0xfffefc80
plain_denied:
    hlv.wu t0, (a1)           /* Same page has X but no R. */
    j fail
#elif defined(TEST_user)
    csrw hstatus, zero       /* HU=0, SPVP=VU. */
    csrw sstatus, zero
    la t0, user_denied
    csrw sepc, t0
    sret
user_denied:
    hlv.d s2, (a1)
    hlv.d s2, (a1)           /* Handler sets HU then returns here. */
    expect s2, PATTERN
    ecall
    j fail
#elif defined(TEST_ssnpm_vs)
    li a1, TAG7 | VS_DATA
    hlv.d s2, (a1)
    expect s2, PATTERN
    hsv.d s2, (a1)
    li t0, 0x180
    csrw hstatus, t0
    li t0, 0x100
    csrs sstatus, t0
    li t0, VS_CODE
    csrw sepc, t0
    sret
#elif defined(TEST_ssnpm_vu)
    li a1, TAG16 | VS_DATA
    csrwi hstatus, 0        /* HS HLV uses senvcfg for effective VU. */
    hlv.d s2, (a1)
    expect s2, PATTERN
    li t0, 0x80
    csrw hstatus, t0
    csrw sstatus, zero
    li t0, VS_CODE
    csrw sepc, t0
    sret
#elif defined(TEST_ssnpm_hu)
    li t0, (2 << 48) | (1 << 9)
    csrw hstatus, t0
    li t1, (1 << 48) | (1 << 9)
    csrw hstatus, t1
    csrr t1, hstatus
    srli t1, t1, 48
    andi t1, t1, 3
    li t2, 1
    beq t1, t2, fail
    csrw hstatus, t0
    csrr t1, hstatus
    srli t1, t1, 48
    expect t1, 2
    li a1, TAG7 | VS_DATA
    csrw sstatus, zero
    la t0, user_hupmm
    csrw sepc, t0
    sret
user_hupmm:
    hlv.d s2, (a1)
    expect s2, PATTERN
    ecall
    j fail
#elif defined(TEST_ssnpm_hlvx)
    hlvx.hu s2, (a1)
    expect s2, 0xfc80
    li a1, TAG7 | VS_DATA
    hlvx.hu s2, (a1)        /* A tag is not removed by HLVX. */
    j fail
#elif defined(TEST_guest)
    li t0, 0x180
    csrw hstatus, t0
    li t0, 0x100
    csrs sstatus, t0
    li t0, VS_CODE
    csrw sepc, t0
    sret
#else
exec_denied:
    hlvx.wu t0, (a1)
    j fail
#endif

.balign 4
host_trap:
    csrr t0, scause
#if defined(TEST_user)
    bnez s0, user_exit
    expect t0, 2
    csrr t0, sepc
    expect_pc t0, user_denied
    addi t0, t0, 4
    csrw sepc, t0
    li t0, 1 << 9
    csrs hstatus, t0
    li s0, 1
    sret
user_exit:
    expect t0, 8
    expect s0, 1
#elif defined(TEST_ssnpm_vs) || defined(TEST_ssnpm_vu) || defined(TEST_ssnpm_hu)
#if defined(TEST_ssnpm_vs)
    expect t0, 10
#else
    expect t0, 8
#endif
    expect s2, PATTERN
#elif defined(TEST_ssnpm_hlvx)
    expect t0, 13
    csrr t0, stval
    expect t0, (TAG7 | VS_DATA)
    csrr t0, htval
    expect t0, 0
#elif defined(TEST_guest)
    expect t0, 22
    csrr t0, sepc
    expect t0, VS_CODE
    csrr t0, htval
    expect t0, 0
#elif defined(TEST_exec) || defined(TEST_exec_sum) || defined(TEST_vs_noexec) || defined(TEST_g_noexec) || defined(TEST_exec_pmp)
#if defined(TEST_g_noexec)
    expect t0, 21
#elif defined(TEST_exec_pmp)
    expect t0, 5
#else
    expect t0, 13
#endif
    csrr t0, stval
    expect t0, VS_DATA
    csrr t0, htval
#if defined(TEST_g_noexec)
    expect t0, ((GPA + 0x1000) >> 2)
#else
    expect t0, 0
#endif
    csrr t0, hstatus
    andi t0, t0, 0xc0
    expect t0, 0x40           /* Guest address, but execution (SPV) was HS. */
#else
    j fail
#endif
    j pass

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
g_mid: .zero 4096
g_leaf: .zero 4096
vs_root: .zero 4096
vs_mid: .zero 4096
vs_leaf: .zero 4096
.balign 4096
guest_code:
#if defined(TEST_ssnpm_vs) || defined(TEST_ssnpm_vu)
    ld s2, 0(a1)
    ecall
#else
    hlv.d s2, (a1)
#endif
1:  j 1b
.balign 4096
page_data:
    .dword PATTERN
    .dword 0x1122334455667788
    .dword 0
