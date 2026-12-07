/* One sample per 4 KiB page and each intervening page boundary.
 * The first 16 KiB contain the fixture, mailbox and Sv39 tables.
 * The same samples run in M/Bare, HS identity or VS alias mappings.
 * The nested variant reserves 36 KiB and uses 2 MiB leaves in both stages.
 */
.option norvc
.option norelax

.equ RAM_BASE, 0x80000000
.equ RAM_END,  0x88000000
.equ FIRST,    0x80004000
.equ ROOT,     0x80002000
.equ LEVEL1,   0x80003000
.equ PAGE,     4096
.equ GROOT,    0x80004000
.equ GLEVEL1,  0x80008000
.equ VA_ALIAS, 0x40000000
#ifndef PMA_GUEST
#define PMA_GUEST 0
#endif
#if PMA_GUEST && (!PMA_SV39 || PMA_TEST_FIRST < 0x80009000)
#error Guest aperture shards require Sv39 and space for the G-stage tables
#endif

#ifndef PMA_TEST_FIRST
#define PMA_TEST_FIRST 0x80004000
#endif
#ifndef PMA_TEST_END
#define PMA_TEST_END 0x88000000
#endif
#if PMA_TEST_FIRST < 0x80004000 || PMA_TEST_END > 0x88000000 || PMA_TEST_FIRST >= PMA_TEST_END
#error PMA shard must lie within scratch RAM
#endif
#if (PMA_TEST_FIRST & 4095) != 0 || (PMA_TEST_END & 4095) != 0
#error PMA shard must be page-aligned
#endif

.macro equal left, right
    bne \left, \right, fail
.endm

.macro lrsc width
    li a3, 32
.Lpair\@:
    lr.\width\().aq t0, (s4)
    addi t0, t0, 1
    sc.\width\().rl t1, t0, (s4)
    beqz t1, .Lsuccess\@
    addi a3, a3, -1
    bnez a3, .Lpair\@
    j fail
.Lsuccess\@:
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_trap
    csrw mtvec, t0
    csrw mie, zero
    li s0, PMA_TEST_FIRST
    li s1, PMA_TEST_END
    li s8, RAM_END
    li s9, RAM_BASE
#if PMA_GUEST
    li t0, VA_ALIAS
    sub s0, s0, t0
    sub s1, s1, t0
    sub s8, s8, t0
    sub s9, s9, t0
#endif
    li s2, PAGE
    li s3, 0
    li s5, 0x123456789abcdef0
    li s6, 91
#if PMA_SV39
    li t0, ROOT
#if PMA_GUEST
    li t1, GLEVEL1 + PAGE
#else
    li t1, FIRST
#endif
1:  sd zero, 0(t0)
    addi t0, t0, 8
    bltu t0, t1, 1b
    li t0, ROOT
    li t1, ((LEVEL1 >> 12) << 10) | 1
    sd t1, 16(t0)
#if PMA_GUEST
    sd t1, 8(t0)                 /* Alias data, preserve identity for fixture. */
#endif
    li t0, LEVEL1
    li t1, ((RAM_BASE >> 12) << 10) | 0xcf
    li t2, ((1 << 21) >> 12) << 10
    li t3, 64
1:  sd t1, 0(t0)
    addi t0, t0, 8
    add t1, t1, t2
    addi t3, t3, -1
    bnez t3, 1b
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    li t0, (8 << 60) | (ROOT >> 12)
#if PMA_GUEST
    csrw vsatp, t0
    li t0, GROOT
    li t1, ((GLEVEL1 >> 12) << 10) | 1
    sd t1, 16(t0)
    li t0, GLEVEL1
    li t1, ((RAM_BASE >> 12) << 10) | 0xdf
    li t3, 64
1:  sd t1, 0(t0)
    addi t0, t0, 8
    add t1, t1, t2
    addi t3, t3, -1
    bnez t3, 1b
    fence rw, rw
    li t0, (8 << 60) | (GROOT >> 12)
    csrw hgatp, t0
    hfence.gvma
    hfence.vvma
    li t1, (1 << 39) | (1 << 11)
#else
    csrw satp, t0
    sfence.vma
    li t1, 1 << 11
#endif
    la t0, page_loop
    csrw mepc, t0
    csrw mstatus, t1
    mret
#endif

page_loop:
    /* The two target words use both naturally aligned positions in a beat.
     * Include the page number in the code so stale lines cannot pass.
     */
    sub s7, s0, s9
    ori t0, s7, 0x537              /* lui a0,page index */
    sw t0, 0x380(s0)
    li t0, 0x00008067              /* ret */
    sw t0, 0x384(s0)
    fence.i
    addi t0, s0, 0x380
    jalr ra, 0(t0)
    equal a0, s7

    /* AMO and constrained LR/SC at both word lanes and doubleword width. */
    addi s4, s0, 0x300
    sd zero, 0(s4)
    amoadd.w t0, s6, (s4)
    equal t0, zero
    lrsc w
    addi s4, s4, 4
    amoadd.w t0, s6, (s4)
    equal t0, zero
    lrsc w
    addi s4, s4, -4
    ld t0, 0(s4)
    li t1, 0x0000005c0000005c
    equal t0, t1
    amoadd.d t0, s6, (s4)
    equal t0, t1
    lrsc d
    ld t0, 0(s4)
    li t1, 0x0000005c000000b8
    equal t0, t1

    add s0, s0, s2
    addi s3, s3, 1
    beq s0, s8, finish
    /* A doubleword spans adjacent 4 KiB pages and, at 63 points in
     * RAM, distinct 2 MiB leaves. Verify both adjacent guard bytes.
     */
    sb s6, -4(s0)
    sb s6, 5(s0)
    sd s5, -3(s0)
    ld t0, -3(s0)
    equal t0, s5
    lbu t0, -4(s0)
    equal t0, s6
    lbu t0, 5(s0)
    equal t0, s6
    /* The preceding shard owns the access across a shard boundary. */
    bltu s0, s1, page_loop

finish:
    li t1, (PMA_TEST_END - PMA_TEST_FIRST) / PAGE
    equal s3, t1
    li a0, 1
#if PMA_SV39
passed_ecall:
    ecall
#endif
    j report

fail:
    li a0, 3
    j report

.balign 4
machine_trap:
#if PMA_SV39
    csrr t0, mcause
    li t1, (9 + PMA_GUEST)
    bne t0, t1, fail
    csrr t0, mepc
    la t1, passed_ecall
    bne t0, t1, fail
    j report
#else
    j fail
#endif

report:
    la t0, tohost
    sw a0, 0(t0)
1:  j 1b

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
