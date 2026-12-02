/* The hypervisor's CBO bits grant VS access, without weakening M-mode policy. */
.option norvc
.option norelax
.section .text.init,"ax"
.globl _start
_start:
    la t0, fail
    csrw mtvec, t0
    li t0, -1
    csrw pmpaddr0, t0
    csrwi pmpcfg0, 31
#if EXPECT_STATEEN
    li t0, 1 << 62
    csrw 0x30c, t0
#endif
    li t0, 0xf0
    csrw menvcfg, t0
    li t0, (1 << 22) | (1 << 10)
    csrw medeleg, t0
    li t0, 1 << 11
    csrw mstatus, t0
    la t0, host
    csrw mepc, t0
    mret

.balign 4
host:
    la t0, host_trap
    csrw stvec, t0
    csrw henvcfg, zero
    li t0, 0x180
    csrw hstatus, t0
    li t0, 0x100
    csrs sstatus, t0
    li s0, 0
    la a1, block
    la t0, guest_zero
    csrw sepc, t0
    sret

.balign 4
host_trap:
    csrr t0, scause
    li t1, 22
    beq t0, t1, denied
    li t1, 10
    bne t0, t1, fail
    li t1, 2
    bne s0, t1, fail
    ld t0, 0(a1)
    bnez t0, fail
    li a0, 1
    j report

denied:
    csrr t0, sepc
    bnez s0, check_clean
    la t1, guest_zero
    bne t0, t1, fail
    ld t0, 0(a1)
    li t1, 0x1234
    bne t0, t1, fail        /* The rejected operation must not write RAM. */
    li t0, 0x80
    csrw henvcfg, t0
    addi s0, s0, 1
    sret
check_clean:
    li t1, 1
    bne s0, t1, fail
    la t1, guest_clean
    bne t0, t1, fail
    li t0, 0xf0
    csrw henvcfg, t0
    addi s0, s0, 1
    sret

guest_zero:
    cbo.zero 0(a1)
guest_clean:
    cbo.clean 0(a1)
    cbo.inval 0(a1)
    ecall
    j fail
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
.balign CACHE_BLOCK_BYTES
block: .dword 0x1234
.zero CACHE_BLOCK_BYTES - 8
