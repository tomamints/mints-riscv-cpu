.option norvc
.option norelax
.section .text.init,"ax"
.globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    li t0, 0x2200             /* Set VS and FS to Initial. */
    csrs mstatus, t0
    csrwi fcsr, 0
    la sp, stack_top
    call vector_c_main
    j report
.balign 4
trap:
    li a0, 9
report:
    la t0, tohost
    sw a0, 0(t0)
    j report

.section .bss,"aw",@nobits
.balign 16
.space 4096
stack_top:

.section .tohost,"aw"
.balign 8
.globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0
