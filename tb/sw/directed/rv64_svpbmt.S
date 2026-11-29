/* Exercise page attributes with a warm I/D-cache and a non-coherent DMA. */
.option norvc
.option norelax

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro fault_at here, next, cause, addr
    la s0, \here
    la s1, \next
    li s2, \cause
    mv s3, \addr
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    li t0, 0x1f
    csrw pmpcfg0, t0

    /* For the 1 GiB aliases, put physical base 0x80000000 in the PPN. */
    la t0, root
    li t1, 0xcf
    sd t1, 0(t0)                    /* Also map the physical DMA MMIO. */
    li t1, 0x200000cf
    sd t1, 16(t0)                   /* 0x80000000, physical attributes */
    li t2, (1 << 61)
    or t3, t1, t2
    sd t3, 24(t0)                   /* 0xc0000000, NC */
    li t2, (2 << 61)
    or t3, t1, t2
    sd t3, 32(t0)                   /* 0x100000000, I/O */
    li t2, (3 << 61)
    or t3, t1, t2
    sd t3, 40(t0)                   /* 0x140000000, reserved */
    li t2, ((1 << 61) | 0x100000cf)
    sd t2, 48(t0)                   /* NC pointing at physical 0x40000000, vacant */
    fence iorw, iorw
    srli t0, t0, 12
    li t1, (8 << 60)
    or t0, t0, t1
    csrw satp, t0
    sfence.vma

    la t0, supervisor
    csrw mepc, t0
    li t0, 0x1800
    csrc mstatus, t0
    li t0, 0x800
    csrs mstatus, t0
    mret

supervisor:
    la s4, test_data
    li s7, 0x40000000
    li s8, 0x80000000
    add s5, s4, s7                 /* NC alias */
    add s6, s4, s8                 /* I/O alias */
    fault_at disabled_nc, enable_nc, 13, s5
disabled_nc:
    ld t0, 0(s5)
    j fail
enable_nc:
    la s1, enabled
    li s2, 9
    ecall
enabled:
    sfence.vma

    ld t0, 0(s4)                    /* Prime the cacheable alias. */
    check t0, 111
    li a2, 0x30000000
    la a3, dma_src
    sd a3, 0x10(a2)
    sd s4, 0x18(a2)
    li t0, 8
    sd t0, 0x20(a2)
    jal ra, dma_copy
    ld t0, 0(s5)                    /* A real bypass sees the DMA result. */
    check t0, 222
    li t0, 333
    sd t0, 0(a3)
    fence iorw, iorw
    jal ra, dma_copy
    ld t0, 0(s5)                    /* Same uncached behavior on a DTLB hit. */
    check t0, 333
    ld t0, 0(s6)
    check t0, 333
    li t0, 444
    sd t0, 0(s6)                    /* An I/O store must reach RAM before the next load. */
    ld t0, 0(s5)
    check t0, 444

    li t0, 0xc0000000
    add t0, t0, s4
    fault_at reserved_leaf, after_reserved, 13, t0
reserved_leaf:
    ld t0, 0(t0)
    j fail
after_reserved:
    li t0, 0x180000000
    fault_at vacant_nc, after_vacant, 5, t0
vacant_nc:
    ld t0, 0(t0)
    j fail
after_vacant:
    addi t0, s6, 3
    fault_at misaligned_io, after_misaligned, 5, t0
misaligned_io:
    ld t0, 0(t0)
    j fail
after_misaligned:

    la s9, svpbmt_fetch_payload
    jalr ra, 0(s9)                  /* Warm the physical instruction line. */
    check a0, 91
    add s10, s9, s7
    jalr ra, 0(s10)
    check a0, 91
    jalr ra, 0(s10)                 /* NC still bypasses a hot I-cache on ITLB hit. */
    check a0, 91
    add s10, s9, s8
    jalr ra, 0(s10)                 /* The first instruction crosses a bus beat. */
    check a0, 91
    jalr ra, 0(s10)                 /* IO still bypasses on an ITLB hit. */
    check a0, 91
    j pass

dma_copy:
    li t0, 3
    sd t0, 0(a2)
1:  ld t0, 8(a2)
    andi t1, t0, 1
    bnez t1, 1b
    check t0, 2
    ret

.balign 4
trap:
    csrr t0, mcause
    bne t0, s2, fail
    li t1, 9
    beq t0, t1, set_pbmte
    csrr t0, mepc
    bne t0, s0, fail
    csrr t0, mtval
    bne t0, s3, fail
    j trap_return
set_pbmte:
    li t0, (1 << 62)
    csrs 0x30a, t0
    csrr t1, 0x30a
    bne t0, t1, fail
trap_return:
    csrw mepc, s1
    mret

pass:
    li a0, 1
    j report
fail:
    li a0, 3
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.balign 64
    .space 6
.globl svpbmt_fetch_payload
svpbmt_fetch_payload:
    addi a0, zero, 91
    ret
    .space 8

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0

.section .data,"aw"
.balign 4096
root: .space 4096
.balign 64
test_data: .dword 111
.balign 64
dma_src: .dword 222
