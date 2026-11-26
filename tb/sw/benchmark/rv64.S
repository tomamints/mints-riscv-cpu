/* Minimal single-hart port for the upstream riscv-tests integer benchmarks. */
.file "rv64.S"
.option norelax
.section .text.init, "ax"
.globl _start, setStats, bench_start, bench_end, tohost
_start:
    la sp, __stack_top
    la t0, trap
    csrw mtvec, t0
    li a0, 0
    li a1, 0
    call main
report:
    slli a0, a0, 1
    ori a0, a0, 1
    la t0, tohost
    sd a0, 0(t0)
1:  j 1b
.balign 4
trap:
    li a0, 1
    j report

/* The upstream C workload calls setStats around its measured region. */
setStats:
    beqz a0, bench_end
bench_start:
    nop
    ret
bench_end:
    nop
    ret

.section .tohost, "aw"
.balign 8
tohost: .dword 0
