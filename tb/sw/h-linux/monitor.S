/* Single-hart simulation monitor for the VS Linux boot fixture.
 * The guest owns its VS page tables. The monitor owns G-stage and ACLINT.
 */
    .equ KERNEL_ADDR,    0x80200000
    .equ DTB_ADDR,       0x83f00000
    .equ UART_BASE,      0x10000000
    .equ MTIMECMP,       0x02004000
    .equ SBI_TIME,      0x54494d45
    .equ VSTIP,         0x40

    .section .text.init,"ax"
    .globl _start
_start:
    la sp, trap_stack_top
    csrw mscratch, sp
    la t0, machine_trap
    csrw mtvec, t0

    li t0, -1
    csrw pmpaddr0, t0
    li t0, 0x1f
    csrw pmpcfg0, t0
    li t0, 7
    csrw mcounteren, t0
    csrw hcounteren, t0
    /* Keep VS ECALL (10) in M; delegate ordinary guest traps to VS. */
    li t0, 0xb1ff
    csrw medeleg, t0
    csrw hedeleg, t0
    li t0, VSTIP
    csrw hideleg, t0
    li t0, 0x80
    csrw mie, t0

    /* RAM G-stage. The monitor's first 2 MiB is not mapped to the guest. */
    la t0, g_root
    la t1, g_ram_l1
    srli t2, t1, 2
    ori t2, t2, 1
    sd t2, 16(t0)
    addi t1, t1, 8
    li t2, (KERNEL_ADDR >> 2) | 0xdf /* V R W X U A D */
    li t3, 31
    li t4, 0x80000
1:  sd t2, 0(t1)
    addi t1, t1, 8
    add t2, t2, t4
    addi t3, t3, -1
    bnez t3, 1b

    /* The console is the only G-stage MMIO mapping. No execute permission. */
    la t1, g_io_l1
    srli t2, t1, 2
    ori t2, t2, 1
    sd t2, 0(t0)
    la t2, g_io_l0
    srli t3, t2, 2
    ori t3, t3, 1
    sd t3, 1024(t1)
    li t3, (UART_BASE >> 2) | 0xd7 /* V R W U A D */
    sd t3, 0(t2)

    srli t0, t0, 12
    li t1, 8
    slli t1, t1, 60
    or t0, t0, t1
    csrw hgatp, t0
    csrr t1, hgatp
    bne t0, t1, init_failed
    hfence.gvma
    csrw vsatp, zero
    la a0, start_msg
    jal ra, puts

    li t0, KERNEL_ADDR
    csrw mepc, t0
    li t0, (1 << 39) | (1 << 11) /* MPV=1, MPP=S */
    csrs mstatus, t0
    li a0, 0
    li a1, DTB_ADDR
    mret

init_failed:
    la a0, fail_msg
    jal ra, puts
    j halt

    .balign 4
machine_trap:
    /* Save every register touched below except a0/a1, whose caller values
     * are saved too and only replaced for a completed VS ECALL. */
    csrrw sp, mscratch, sp
    addi sp, sp, -96
    sd ra, 0(sp)
    sd t0, 8(sp)
    sd t1, 16(sp)
    sd t2, 24(sp)
    sd t3, 32(sp)
    sd t4, 40(sp)
    sd a0, 48(sp)
    sd a1, 56(sp)
    sd a2, 64(sp)

    csrr t0, mcause
    li t1, 0x8000000000000007
    beq t0, t1, machine_timer
    li t1, 10
    bne t0, t1, unexpected

    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0

    li t0, SBI_TIME
    beq a7, t0, sbi_time
    li t0, 0x10
    beq a7, t0, sbi_base
    li t0, 1
    beq a7, t0, sbi_legacy_putchar
    j sbi_unsupported

sbi_time:
    bnez a6, sbi_unsupported
    li t0, MTIMECMP
    sd a0, 0(t0)
    li t0, VSTIP
    csrc hvip, t0
    j sbi_zero

sbi_legacy_putchar:
    jal ra, putchar
    sd zero, 48(sp)
    j restore

sbi_base:
    beqz a6, sbi_version
    li t0, 3
    beq a6, t0, sbi_probe
    li t0, 6
    bleu a6, t0, sbi_zero
    j sbi_unsupported
sbi_version:
    li a1, 0x1000000 /* SBI 1.0 */
    j sbi_success
sbi_probe:
    li t0, SBI_TIME
    beq a0, t0, sbi_available
    li t0, 0x10
    beq a0, t0, sbi_available
    j sbi_zero
sbi_available:
    li a1, 1
    j sbi_success
sbi_zero:
    li a1, 0
sbi_success:
    li a0, 0
    j sbi_return
sbi_unsupported:
    li a0, -2
    li a1, 0
sbi_return:
    sd a0, 48(sp)
    sd a1, 56(sp)
    j restore

machine_timer:
    li t0, MTIMECMP
    li t1, -1
    sd t1, 0(t0)
    li t0, VSTIP
    csrs hvip, t0
    la t0, timer_seen
    ld t1, 0(t0)
    bnez t1, restore
    li t1, 1
    sd t1, 0(t0)
    /* The simulator may interleave this with kernel UART output. */
    la a0, timer_msg
    jal ra, puts
restore:
    ld ra, 0(sp)
    ld t0, 8(sp)
    ld t1, 16(sp)
    ld t2, 24(sp)
    ld t3, 32(sp)
    ld t4, 40(sp)
    ld a0, 48(sp)
    ld a1, 56(sp)
    ld a2, 64(sp)
    addi sp, sp, 96
    csrrw sp, mscratch, sp
    mret

unexpected:
    la a0, fail_msg
    jal ra, puts
    csrr a2, mcause
    jal ra, puthex
    csrr a2, mepc
    jal ra, puthex
    csrr a2, mtval
    jal ra, puthex
    csrr a2, mtval2
    jal ra, puthex
halt:
    j halt

puthex:
    mv t4, ra
    li t2, 60
    la t3, hex_digits
1:  srl a0, a2, t2
    andi a0, a0, 15
    add a0, a0, t3
    lbu a0, 0(a0)
    jal ra, putchar
    addi t2, t2, -4
    bgez t2, 1b
    li a0, 10
    jal ra, putchar
    jr t4

puts:
    mv t3, ra
    mv t2, a0
1:  lbu a0, 0(t2)
    beqz a0, 2f
    jal ra, putchar
    addi t2, t2, 1
    j 1b
2:  jr t3

putchar:
    li t0, UART_BASE
1:  lbu t1, 5(t0)
    andi t1, t1, 0x20
    beqz t1, 1b
    sb a0, 0(t0)
    ret

    .section .rodata
start_msg: .asciz "MINTS-H-LINUX: VS entry, G-stage Sv39x4\n"
timer_msg: .asciz "\nMINTS-H-LINUX: virtual timer injected\n"
fail_msg:  .asciz "\nMINTS-H-LINUX-FAIL: mcause/mepc/mtval/mtval2\n"
hex_digits: .ascii "0123456789abcdef"

    /* RAM-image generation zeroes the memory including this region. */
    .section .bss
    .balign 8
timer_seen: .zero 8
    .balign 16
trap_stack: .zero 4096
trap_stack_top:
    .balign 16384
g_root: .zero 16384
g_ram_l1: .zero 4096
g_io_l1: .zero 4096
g_io_l0: .zero 4096
