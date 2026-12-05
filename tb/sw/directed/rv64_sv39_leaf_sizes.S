/* Exercise ordinary HS fetch and load through all three Sv39 leaf sizes.
 * Remap a warmed 4 KiB and 2 MiB leaf with the defined maintenance ops.
 */
.option norvc
.option norelax
.equ OLD, 0x80412000
.equ NEW4K, 0x80634000
.equ NEW2M, 0x80612000
.equ VA4K, 0x10234000
.equ VA2M, 0x20812000
.equ VA1G, 0x40412000
.equ FLAGS, 0xcf                    /* V/R/W/X/A/D, supervisor page. */

.macro table parent, slot, child
    la t0, \child
    srli t0, t0, 12
    slli t0, t0, 10
    ori t0, t0, 1
    la t1, \parent
    li t2, 8 * \slot
    add t1, t1, t2
    sd t0, 0(t1)
.endm

.macro leaf parent, slot, pa
    la t1, \parent
    li t2, 8 * \slot
    add t1, t1, t2
    li t0, (\pa >> 2) | FLAGS
    sd t0, 0(t1)
.endm

.macro seed pa, value
    li t0, \pa
    li t1, \value
    sd t1, 0(t0)
    li t1, (\value << 20) | 0x513   /* addi a0,zero,value */
    sw t1, 64(t0)
    li t1, 0x8067                  /* ret */
    sw t1, 68(t0)
.endm

.macro check address, value
    ld t1, 0(\address)
    li t2, \value
    bne t1, t2, fail
    jalr ra, 64(\address)
    li t2, \value
    bne a0, t2, fail
.endm

.section .text.init,"ax"
.globl _start
_start:
    la t0, machine_report
    csrw mtvec, t0
    csrw medeleg, zero
    csrw mie, zero
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
    seed OLD, 11
    seed NEW4K, 22
    seed NEW2M, 33
    table root, 0, middle4k
    table middle4k, ((VA4K >> 21) & 511), bottom
    leaf bottom, ((VA4K >> 12) & 511), OLD
    leaf middle4k, ((VA2M >> 21) & 511), 0x80400000
    leaf root, 1, 0x80000000
    leaf root, 2, 0x80000000       /* identity for the HS program and tables */
    fence rw, rw
    fence.i
    la t0, root
    srli t0, t0, 12
    li t1, 1 << 63
    or t0, t0, t1
    csrw satp, t0
    sfence.vma zero, zero
    la t0, supervisor
    csrw mepc, t0
    li t0, 1 << 11
    csrw mstatus, t0
    li s0, 0
    mret

supervisor:
    li s1, VA1G
    li s2, VA2M
    li s3, VA4K
    check s1, 11
    check s2, 11
    check s3, 11
    check s1, 11
    check s2, 11
    check s3, 11

    leaf bottom, ((VA4K >> 12) & 511), NEW4K
    sfence.vma s3, zero
    check s3, 22
    check s2, 11
    check s1, 11

    leaf middle4k, ((VA2M >> 21) & 511), 0x80600000
    /* Encode Svinval directly for assemblers without the extension flag. */
    .word 0x18000073               /* sfence.w.inval */
    .insn r 0x73, 0, 0x0b, zero, s2, zero /* sinval.vma s2, zero */
    .word 0x18100073               /* sfence.inval.ir */
    check s2, 33
    check s3, 22
    check s1, 11
    li s0, 1
done:
    ecall
fail:
    li s0, 0
    ecall
1:  j 1b

.balign 4
machine_report:
    li a0, 3
    beqz s0, report
    csrr t0, mcause
    li t1, 9
    bne t0, t1, report
    csrr t0, mepc
    la t1, done
    bne t0, t1, report
    li a0, 1
report:
    la t0, tohost
    sw a0, 0(t0)
1:  j 1b

.section .bss,"aw",@nobits
.balign 4096
root: .zero 4096
middle4k: .zero 4096
bottom: .zero 4096

.section .tohost,"aw"
.balign 8
.globl tohost
tohost: .dword 0
.globl fromhost
fromhost: .dword 0
