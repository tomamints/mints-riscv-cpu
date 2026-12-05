/* Software-maintained cache visibility to the simulator DMA engine.
 * TEST_MODE: 0=M, 1=HS, 2=VS (both address translation stages Bare).
 */
.option norvc
.option norelax

.equ BLOCK, 64
.equ GUARD, 0x72d4
.equ FIRST, 0x310
.equ SECOND, 0x490
.equ DMA_BASE, 0x30000000

.macro check reg, expected
    li t6, \expected
    bne \reg, t6, fail
.endm

.macro patterns start
    la t0, src
    li t1, \start
    li t2, 8
.Lfill\@:
    sd t1, 0(t0)
    addi t0, t0, 8
    addi t1, t1, 1
    addi t2, t2, -1
    bnez t2, .Lfill\@
.endm

.macro require_block name, start, stride
    la t0, \name
    li t2, \start
    li t3, 8
.Lscan\@:
    ld t1, 0(t0)
    bne t1, t2, fail
    addi t0, t0, 8
    addi t2, t2, \stride
    addi t3, t3, -1
    bnez t3, .Lscan\@
.endm

.macro require_guards
    la t0, dst
    ld t1, -8(t0)
    check t1, GUARD
    ld t1, 64(t0)
    check t1, GUARD
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_trap
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    csrw medeleg, zero
    csrw mie, zero
    csrw satp, zero
    csrw vsatp, zero
    csrw hgatp, zero
    li t0, 0xf0
    csrw menvcfg, t0
    csrw henvcfg, t0
#if TEST_MODE != 0
    la t0, fixture
    csrw mepc, t0
#if TEST_MODE == 1
    li t0, 1 << 11
#else
    li t0, (1 << 39) | (1 << 11)
#endif
    csrw mstatus, t0
    mret
#endif

fixture:
    /* Warm the destination and its two neighbors first. There is no
     * assumption that DMA snoops the CPU cache. */
    require_guards
    require_block dst, 0, 0
    patterns FIRST
    la a0, src
    addi t4, a0, 19
    cbo.clean 0(t4)
    la a1, dst
    jal ra, copy_block
    addi t4, a1, 41
    cbo.inval 0(t4)
    require_block dst, FIRST, 1
    require_guards

    patterns SECOND
    la a0, src
    addi t4, a0, 43
    cbo.flush 0(t4)
    la a1, dst
    jal ra, copy_block
    addi t4, a1, 23
    cbo.flush 0(t4)
    require_block dst, SECOND, 1
    require_guards

    addi t4, a1, 27
    cbo.zero 0(t4)
    require_block dst, 0, 0
    require_guards
    /* A different agent must see all of the zero writes. */
    mv a0, a1
    addi t4, a0, 9
    cbo.clean 0(t4)
    la a1, output
    jal ra, copy_block
    addi t4, a1, 7
    cbo.inval 0(t4)
    require_block output, 0, 0
    require_guards
#if TEST_MODE != 0
guest_or_host_done:
    ecall
    j fail
#else
    j pass
#endif

copy_block:
    li t0, DMA_BASE
    fence iorw, iorw
    sd a0, 0x10(t0)
    sd a1, 0x18(t0)
    li t1, BLOCK
    sd t1, 0x20(t0)
    li t1, 3
    sd t1, 0(t0)
    li t2, 65536
1:
    ld t1, 8(t0)
    andi t3, t1, 4
    bnez t3, fail
    andi t3, t1, 2
    bnez t3, 2f
    addi t2, t2, -1
    bnez t2, 1b
    j fail
2:
    fence iorw, iorw
    ret

.balign 4
machine_trap:
#if TEST_MODE != 0
    csrr t0, mepc
    la t1, guest_or_host_done
    bne t0, t1, fail
    csrr t0, mcause
#if TEST_MODE == 1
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
1:  j 1b

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0

.section .data,"aw"
.balign BLOCK
src: .zero BLOCK
.zero BLOCK - 8
.dword GUARD
dst: .zero BLOCK
.dword GUARD
.balign BLOCK
output: .fill 8,8,0x12345678
