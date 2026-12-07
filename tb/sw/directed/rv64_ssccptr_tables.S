/* Rotate the three Sv39 page-table levels among low, middle and last
 * pages of the discovery RAM window. Exercise PTE slot 511 at each level.
 */
.option norvc
.option norelax
.equ LOW, 0x80008000
.equ MID, 0x84000000
.equ HIGH, 0x87fff000
.equ TARGET, 0x80201000
.equ VA, -4096
.equ FLAGS, 0xcf
#if TEST_TABLE_ROTATION == 0
.equ ROOT, LOW
.equ MIDDLE, MID
.equ LEAF, HIGH
#elif TEST_TABLE_ROTATION == 1
.equ ROOT, MID
.equ MIDDLE, HIGH
.equ LEAF, LOW
#elif TEST_TABLE_ROTATION == 2
.equ ROOT, HIGH
.equ MIDDLE, LOW
.equ LEAF, MID
#else
#error Invalid page-table rotation
#endif

.macro last_pte table, pte
    li t0, \table + 4088
    li t1, \pte
    sd t1, 0(t0)
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_trap
    csrw mtvec, t0
    csrw medeleg, zero
    csrw mie, zero
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    last_pte ROOT,   ((MIDDLE >> 2) | 1)
    last_pte MIDDLE, ((LEAF >> 2) | 1)
    last_pte LEAF,   ((TARGET >> 2) | FLAGS)
    li t0, ROOT
    li t1, ((0x80000000 >> 2) | FLAGS)
    sd t1, 16(t0)                  /* Identity map for the fixture. */

    li t0, TARGET
    li t1, 0x12812381deadbeef
    sd t1, 0(t0)
    li t1, 0x4a500513              /* addi a0,zero,0x4a5 */
    sw t1, 64(t0)
    li t1, 0x8067                  /* ret */
    sw t1, 68(t0)
    fence rw, rw
    fence.i
    li t0, ((8 << 60) | (ROOT >> 12))
    csrw satp, t0
    sfence.vma zero, zero
    la t0, walk
    csrw mepc, t0
    li t0, 1 << 11
    csrw mstatus, t0
    li s0, 0
    mret

walk:
    li s1, VA
    ld t0, 0(s1)
    li t1, 0x12812381deadbeef
    bne t0, t1, bad
    jalr ra, 64(s1)
    li t1, 0x4a5
    bne a0, t1, bad
    li t0, 0x087f8afecab13ded
    sd t0, 32(s1)
    fence rw, rw
    li s0, 1
done:
    ecall
bad:
    li s0, 0
    ecall
1:  j 1b

.balign 4
machine_trap:
    li a0, 3
    beqz s0, report
    csrr t0, mcause
    li t1, 9
    bne t0, t1, report
    csrr t0, mepc
    la t1, done
    bne t0, t1, report
    li t0, TARGET
    ld t0, 32(t0)
    li t1, 0x087f8afecab13ded
    bne t0, t1, report
    li a0, 1
report:
    la t0, tohost
    sw a0, 0(t0)
halt:
    j halt

.section .tohost,"aw",@progbits
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
