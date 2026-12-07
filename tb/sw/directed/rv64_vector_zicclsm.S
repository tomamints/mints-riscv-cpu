/* Ordinary misaligned RVV loads/stores in discovery RAM. Each test places
 * its first element across a 2 MiB boundary, with guard bytes before and
 * after the vector destination. M/Bare, HS/Sv39 and VS/Sv39+Sv39x4 run
 * the same exchange. The guest uses a virtual alias of the data pages.
 */
.option norvc
.option norelax

.equ BASE, 0x80000000
.equ VROOT, 0x80002000
.equ VLEVEL1, 0x80003000
.equ GROOT, 0x80004000
.equ GLEVEL1, 0x80008000
.equ VA_DELTA, 0x40000000
.equ SZ, TEST_SEW / 8
#if TEST_SEW == 16
.equ OFFSET, 1
#else
.equ OFFSET, 3
#endif
.equ STRIDE, 2 * SZ + 1

.macro equal left, right
    bne \left, \right, fail
.endm

.macro vconfig e
    vsetivli t0, 2, \e, m1, tu, mu
    li t1, 2
    equal t0, t1
.endm

.macro fill_guard
    li t0, -1
    li t1, 4 * SZ + 2
    li t2, 0xa5
1:  add t3, s1, t0
    sb t2, 0(t3)
    addi t0, t0, 1
    blt t0, t1, 1b
.endm

.macro check_range start, len
    li t0, \start
    li t1, \start + \len
1:  add t2, s0, t0
    lbu t2, 0(t2)
    add t3, s1, t0
    lbu t3, 0(t3)
    equal t2, t3
    addi t0, t0, 1
    blt t0, t1, 1b
.endm

.macro guard off
    lbu t0, \off(s1)
    li t1, 0xa5
    equal t0, t1
.endm

.macro configure_v
#if TEST_SEW == 16
    vconfig e16
#elif TEST_SEW == 32
    vconfig e32
#elif TEST_SEW == 64
    vconfig e64
#else
#error Invalid TEST_SEW
#endif
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    csrw mie, zero
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    li s0, 0x80200000 - OFFSET
    li s1, 0x80400000 - OFFSET
    li t0, 0
    li t1, 4 * SZ + 2
1:  add t2, s0, t0
    addi t3, t0, 17
    sb t3, 0(t2)
    addi t0, t0, 1
    bltu t0, t1, 1b

#if TEST_MODE != 0
    li t0, VROOT
    li t1, GLEVEL1 + 4096
1:  sd zero, 0(t0)
    addi t0, t0, 8
    bltu t0, t1, 1b
    li t0, VROOT
    li t1, ((VLEVEL1 >> 12) << 10) | 1
    sd t1, 16(t0)
#if TEST_MODE == 2
    sd t1, 8(t0)
#endif
    li t0, VLEVEL1
    li t1, ((BASE >> 12) << 10) | 0xcf
    li t2, (0x200000 >> 12) << 10
    li t3, 4
1:  sd t1, 0(t0)
    addi t0, t0, 8
    add t1, t1, t2
    addi t3, t3, -1
    bnez t3, 1b
    li t0, (8 << 60) | (VROOT >> 12)
#if TEST_MODE == 2
    csrw vsatp, t0
    li t0, GROOT
    li t1, ((GLEVEL1 >> 12) << 10) | 1
    sd t1, 16(t0)
    li t0, GLEVEL1
    li t1, ((BASE >> 12) << 10) | 0xdf
    li t3, 4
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
    li t0, (1 << 39) | (1 << 11) | (1 << 9)
    csrw mstatus, t0
    li t0, 1 << 9
    csrw vsstatus, t0
    li t0, VA_DELTA
    sub s0, s0, t0
    sub s1, s1, t0
#else
    csrw satp, t0
    sfence.vma
    li t0, (1 << 11) | (1 << 9)
    csrw mstatus, t0
#endif
    la t0, run
    csrw mepc, t0
    mret
#else
    li t0, 1 << 9
    csrs mstatus, t0
#endif

run:
    configure_v
    fill_guard
#if TEST_SEW == 16
    vle16.v v8, (s0)
    vse16.v v8, (s1)
#elif TEST_SEW == 32
    vle32.v v8, (s0)
    vse32.v v8, (s1)
#else
    vle64.v v8, (s0)
    vse64.v v8, (s1)
#endif
    fence rw, rw
    check_range 0, 2 * SZ
    guard -1
    guard 2 * SZ

    fill_guard
    li a0, STRIDE
#if TEST_SEW == 16
    vlse16.v v8, (s0), a0
    vsse16.v v8, (s1), a0
#elif TEST_SEW == 32
    vlse32.v v8, (s0), a0
    vsse32.v v8, (s1), a0
#else
    vlse64.v v8, (s0), a0
    vsse64.v v8, (s1), a0
#endif
    fence rw, rw
    check_range 0, SZ
    check_range STRIDE, SZ
    guard -1
    guard SZ
    guard STRIDE + SZ

    fill_guard
    vid.v v12
    vmul.vx v12, v12, a0
#if TEST_SEW == 16
    vloxei16.v v8, (s0), v12
    vsoxei16.v v8, (s1), v12
#elif TEST_SEW == 32
    vloxei32.v v8, (s0), v12
    vsoxei32.v v8, (s1), v12
#else
    vloxei64.v v8, (s0), v12
    vsoxei64.v v8, (s1), v12
#endif
    fence rw, rw
    check_range 0, SZ
    check_range STRIDE, SZ
    guard SZ
    guard STRIDE + SZ

    fill_guard
#if TEST_SEW == 16
    vlseg2e16.v v8, (s0)
    vsseg2e16.v v8, (s1)
#elif TEST_SEW == 32
    vlseg2e32.v v8, (s0)
    vsseg2e32.v v8, (s1)
#else
    vlseg2e64.v v8, (s0)
    vsseg2e64.v v8, (s1)
#endif
    fence rw, rw
    check_range 0, 4 * SZ
    guard -1
    guard 4 * SZ

    fill_guard
#if TEST_SEW == 16
    vle16ff.v v8, (s0)
    vse16.v v8, (s1)
#elif TEST_SEW == 32
    vle32ff.v v8, (s0)
    vse32.v v8, (s1)
#else
    vle64ff.v v8, (s0)
    vse64.v v8, (s1)
#endif
    csrr t0, vl
    li t1, 2
    equal t0, t1
    csrr t0, vstart
    equal t0, zero
    fence rw, rw
    check_range 0, 2 * SZ
    guard -1
    guard 2 * SZ

    li a0, 1
#if TEST_MODE != 0
pass_ecall:
    ecall
#endif
    j report

fail:
    li a0, 3
    j report
.balign 4
trap:
#if TEST_MODE != 0
    csrr t0, mcause
    li t1, 8 + TEST_MODE
    equal t0, t1
    csrr t0, mepc
    la t1, pass_ecall
    equal t0, t1
    j report
#else
    j fail
#endif
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
