/* Ordinary RAM only. Test one 256-byte scratch window selected by the fixture. */
.option norvc
.option norelax

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

/* All AMOs return the old value; every word case also checks the other lane. */
.macro amo_case op, width, updated
    .ifc \width,w
        li t0, 0xdeadc0de80000015
    .else
        li t0, 0x8000000000000015
    .endif
    sd t0, 0(a1)
    li t0, 0x26
    amo\op\().\width t1, t0, (a1)
    .ifc \width,w
        check t1, 0xffffffff80000015
        ld t1, 0(a1)
        check t1, (0xdeadc0de00000000 | \updated)
    .else
        check t1, 0x8000000000000015
        ld t1, 0(a1)
        check t1, \updated
    .endif
.endm

.macro all_amos
    amo_case add,  w, 0x8000003b
    amo_case swap, w, 0x26
    amo_case xor,  w, 0x80000033
    amo_case and,  w, 0x04
    amo_case or,   w, 0x80000037
    amo_case min,  w, 0x80000015
    amo_case max,  w, 0x26
    amo_case minu, w, 0x26
    amo_case maxu, w, 0x80000015
    amo_case add,  d, 0x800000000000003b
    amo_case swap, d, 0x26
    amo_case xor,  d, 0x8000000000000033
    amo_case and,  d, 0x04
    amo_case or,   d, 0x8000000000000037
    amo_case min,  d, 0x8000000000000015
    amo_case max,  d, 0x26
    amo_case minu, d, 0x26
    amo_case maxu, d, 0x8000000000000015
.endm

.macro lrsc_inc width
    li a2, 32
.Lretry\@:
    lr.\width t0, (a1)
    addi t0, t0, 1
    sc.\width t1, t0, (a1)
    beqz t1, .Ldone\@
    addi a2, a2, -1
    bnez a2, .Lretry\@
    j fail
.Ldone\@:
.endm


/* Keep LR at byte 60 in a 64-byte instruction block. The code between LR
 * and SC belongs to the next block, whether or not it hits. Only the
 * forward entry jump skips padding; neither retry nor the pair executes it. */
.macro lrsc_line_cross width
    li a2, 32
    j .Lcross_retry\@
    .balign 64
    .skip 60
.Lcross_retry\@:
    lr.\width\().aq t0, (a1)
    addi t0, t0, 1
    sc.\width\().rl t1, t0, (a1)
    beqz t1, .Lcross_done\@
    addi a2, a2, -1
    bnez a2, .Lcross_retry\@
    j fail
.Lcross_done\@:
.endm

/* Keep a legal instruction from C inside a constrained LR/SC loop.
 * Padding is skipped, and the retry path has six instructions. */
.macro lrsc_cross_compressed width, start
    li a2, 32
    j .Lcompressed_retry\@
    .balign 64
    .skip \start
.Lcompressed_retry\@:
    .option push
    .option rvc
    lr.\width\().aq t0, (a3)
    c.addi t0, 1
    sc.\width\().rl a5, t0, (a3)
    c.beqz a5, .Lcompressed_done\@
    c.addi a2, -1
    c.bnez a2, .Lcompressed_retry\@
    .option pop
    j fail
.Lcompressed_done\@:
.endm

/* Test a prior ordinary write immediately followed by LR/SC, without a
 * fence that could drain the store buffer first. Verify both the LR value
 * (through the increment) and preservation of the non-selected word lane. */
.macro store_then_lrsc width, lane, initial, expected
    addi a3, a4, \lane
    li t0, \initial
    li a2, 32
    sd t0, 0(a4)
.Lposted_retry\@:
    lr.\width\().aq t0, (a3)
    addi t0, t0, 1
    sc.\width\().rl t1, t0, (a3)
    beqz t1, .Lposted_done\@
    addi a2, a2, -1
    bnez a2, .Lposted_retry\@
    j fail
.Lposted_done\@:
    ld t1, 0(a4)
    check t1, \expected
.endm

.section .text.init,"ax"
.globl _start
_start:
#ifdef PMA_GUEST
    la t0, guest_report
#else
    la t0, fail
#endif
    csrw mtvec, t0
    li s0, PMA_TEST_BASE

    /* Misaligned loads and stores across a 64-byte block boundary. */
    li t0, 0x5a
    sb t0, 60(s0)
    sb t0, 69(s0)
    li t0, 0x8234
    sh t0, 63(s0)
    lhu t1, 63(s0)
    check t1, 0x8234
    li t0, 0x89abcdef
    sw t0, 62(s0)
    lwu t1, 62(s0)
    check t1, 0x89abcdef
    li t0, 0x0123456789abcdef
    sd t0, 61(s0)
    ld t1, 61(s0)
    check t1, 0x0123456789abcdef
    lbu t1, 60(s0)
    check t1, 0x5a
    lbu t1, 69(s0)
    check t1, 0x5a

    /* All nine word and doubleword AMOs, both LR/SC widths. */
    addi a1, s0, 0xa0
    all_amos
    li t0, 0xdeadc0de00000013
    sd t0, 0(a1)
    lrsc_inc w
    ld t1, 0(a1)
    check t1, 0xdeadc0de00000014
    lrsc_inc d
    ld t1, 0(a1)
    check t1, 0xdeadc0de00000015

    /* The tested window must also supply naturally aligned instruction fetch. */
    addi t2, s0, 0x80
    li t0, 0x05b00513 /* addi a0,zero,91 */
    sw t0, 0(t2)
    li t0, 0x00008067 /* ret */
    sw t0, 4(t2)
    fence.i
    jalr ra, 0(t2)
    check a0, 91

    /* Verify that the page containing the sample can hold a hardware-read
     * root table. Both this fixture and the sample reside under VPN2=2. */
    la t0, fail
    csrw stvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 0x1f
    csrw pmpcfg0, t0
    srli t0, s0, 12
    slli t1, t0, 12
#ifdef PMA_GUEST
    mv s1, t1
#endif
    li t2, 0x200000cf
    sd t2, 16(t1)
    fence rw, rw
    li t1, (8 << 60)
    or t0, t0, t1
#ifdef PMA_GUEST
    /* The guest uses both the identity range and a virtual alias. The
     * alias selects a distinct GPA that the G stage maps to the same RAM. */
    li t1, 0x400000cf           /* VS root[1]: 1 GiB VA -> 4 GiB GPA. */
    sd t1, 8(s1)
    csrw vsatp, t0
    la t0, g_root
    li t2, 0x200000df
    sd t2, 16(t0)              /* G root[2]: identity for code and tables. */
    sd t2, 32(t0)              /* G root[4]: alternate GPA to the same RAM. */
    srli t0, t0, 12
    li t1, 8 << 60
    or t0, t0, t1
    fence rw, rw
    csrw hgatp, t0
    hfence.gvma zero, zero
    hfence.vvma zero, zero
#else
    csrw satp, t0
    sfence.vma
#endif
    la t0, supervisor
    csrw mepc, t0
    li t0, 0x1800
    csrc mstatus, t0
#ifdef PMA_GUEST
    li t0, (1 << 39) | (1 << 11)
#else
    li t0, 0x800
#endif
    csrs mstatus, t0
    mret

supervisor:
    ld t1, 0(a1)
    check t1, 0xdeadc0de00000015
#ifdef PMA_GUEST
    /* Change the guest virtual address, not the physical word. */
    li t0, 0x40000000
    sub a1, a1, t0
    ld t1, 0(a1)
    check t1, 0xdeadc0de00000015
    all_amos
    li t0, 0xdeadc0de00000015
    sd t0, 0(a1)
#endif

    /* The same main-memory window through Sv39, exercising both lanes
     * of word SC and a doubleword SC with an instruction-block crossing. */
    lrsc_line_cross w
    ld t1, 0(a1)
    check t1, 0xdeadc0de00000016
    addi a1, a1, 4
    lrsc_line_cross w
    addi a1, a1, -4
    ld t1, 0(a1)
    check t1, 0xdeadc0df00000016
    lrsc_line_cross d
    ld t1, 0(a1)
    check t1, 0xdeadc0df00000017

    /* Queue unrelated stores before the first pair. The same test body
     * runs through HS Sv39 and the VS-to-G-stage alias in separate ELFs. */
    addi a4, a1, 0x20
    li t0, 0x76543210fedcba98
    sd t0, 8(a4)
    sd t0, 16(a4)
    sd t0, 24(a4)
    sd t0, 32(a4)
    store_then_lrsc w, 0, 0x4a192bcd80000000, 0x4a192bcd80000001
    store_then_lrsc w, 4, 0x80000000b19d2f44, 0x80000001b19d2f44
    store_then_lrsc d, 0, 0x12345678ffffffff, 0x1234567900000000
    .irp offset, 8, 16, 24, 32
        ld t1, \offset(a4)
        check t1, 0x76543210fedcba98
    .endr

    /* At offset 62 LR.W straddles two instruction cache blocks. With
     * LR.D at offset 60, the following SC.D starts at offset 2. */
    addi a3, a1, 0x5c
    addi a4, a3, -4
    li t0, 0x80000000abcdef01
    sd t0, 0(a4)
    lrsc_cross_compressed w, 62
    ld t1, 0(a4)
    check t1, 0x80000001abcdef01
    mv a3, a4
    lrsc_cross_compressed d, 60
    ld t1, 0(a4)
    check t1, 0x80000001abcdef02
#ifdef PMA_GUEST
    li t0, 0x40000000
    add a1, a1, t0
    ld t1, 0(a1)
    check t1, 0xdeadc0df00000017
#endif
    li t1, 1
#ifdef PMA_GUEST
guest_done:
    ecall
    j fail
.balign 4
guest_report:
    csrr t0, mcause
    check t0, 10
    csrr t0, mepc
    la t2, guest_done
    bne t0, t2, fail
#endif
    j done
fail:
    li t1, 3
done:
    la t0, tohost
    sw t1, 0(t0)
1:  j 1b

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
.globl fromhost
fromhost: .dword 0

#ifdef PMA_GUEST
.section .data,"aw"
.balign 16384
g_root: .zero 16384
#endif
