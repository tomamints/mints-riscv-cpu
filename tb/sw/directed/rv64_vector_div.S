/* Vector integer division/remainder, including RVV's nontrapping edge cases. */
.option norvc
.option norelax

.macro check reg, value
    li t6, \value
    bne \reg, t6, fail
.endm

.macro at base, off, expected
    ld t0, \off(\base)
    check t0, \expected
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
    li t0, 0x200
    csrs mstatus, t0

    la a1, left8
    la a2, right8
    la a3, result
    vsetivli zero, 8, e8, m1, tu, mu
    vle8.v v8, (a1)
    vle8.v v16, (a2)
    vdiv.vv v24, v8, v16
    vse8.v v24, (a3)
    fence rw, rw
    at a3, 0, 0xffd6ff00fffefe80
    vrem.vv v24, v8, v16
    vse8.v v24, (a3)
    fence rw, rw
    at a3, 0, 0x03fe02fff901ff00
    vdivu.vv v24, v8, v16
    vse8.v v24, (a3)
    fence rw, rw
    at a3, 0, 0x002aff7fff005300
    vremu.vv v24, v8, v16
    vse8.v v24, (a3)
    fence rw, rw
    at a3, 0, 0x07020201f9070080

    li t0, 0x41
    vmv.s.x v0, t0
    vmv.v.i v24, -1
    vdivu.vv v24, v8, v16, v0.t
    vse8.v v24, (a3)
    fence rw, rw
    at a3, 0, 0xff2affffffffff00

    /* Scalar divisor from the immediately preceding load. */
    la a1, left16
    la a2, scalar_divisor
    vsetivli zero, 4, e16, m2, tu, mu
    vle16.v v4, (a1)
    ld a4, 0(a2)
    vremu.vx v8, v4, a4
    vse16.v v8, (a3)
    fence rw, rw
    at a3, 0, 0x0003000800810000

    la a1, left32
    vsetivli zero, 2, e32, m1, tu, mu
    vle32.v v4, (a1)
    li a4, -3
    vdiv.vx v8, v4, a4
    vse32.v v8, (a3)
    fence rw, rw
    at a3, 0, 0xfffffffe00000002
    vrem.vx v8, v4, a4
    vse32.v v8, (a3)
    fence rw, rw
    at a3, 0, 0x00000001ffffffff

    la a1, left64
    vsetivli zero, 4, e64, m2, tu, mu
    vle64.v v4, (a1)
    li a4, -1
    vdiv.vx v8, v4, a4
    vse64.v v8, (a3)
    fence rw, rw
    at a3, 0, 0x8000000000000000
    at a3, 8, 5
    at a3, 16, -7
    at a3, 24, 0
    vrem.vx v8, v4, a4
    vse64.v v8, (a3)
    fence rw, rw
    at a3, 0, 0
    at a3, 8, 0
    at a3, 16, 0
    at a3, 24, 0
    vdivu.vx v8, v4, zero
    vse64.v v8, (a3)
    fence rw, rw
    at a3, 0, -1
    at a3, 24, -1
    vremu.vx v8, v4, zero
    vse64.v v8, (a3)
    fence rw, rw
    at a3, 0, 0x8000000000000000
    at a3, 8, -5
    at a3, 16, 7
    at a3, 24, 0
    j pass

.balign 4
fail:
    li a0, 3
    j report
pass:
    li a0, 1
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.section .data,"aw"
.balign 16
left8: .byte -128, -7, 7, -7, -1, 2, -128, 7
right8: .byte -1, 3, -3, 0, 2, 0, 3, -4
left16: .half 0xffff, 0x8000, 0x109, 3
left32: .word -7, 7
left64: .dword 0x8000000000000000, -5, 7, 0
scalar_divisor: .dword 0x101
result: .space 32

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
.globl fromhost
fromhost: .dword 0
