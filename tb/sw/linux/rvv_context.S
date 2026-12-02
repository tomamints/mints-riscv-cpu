/* Exercise live vector state across normal Linux system calls. */
#include <asm/unistd.h>

.option norelax
.option push
.option arch, +v

/* RV64 Linux supplies the process stack, including argv, envp and auxv. */
#ifndef RVV_LIBRARY
.section .text.init,"ax"
.globl _start
_start:
    mv a0, sp
    call rvv_test_main
    li a7, __NR_exit
    ecall
1:  j 1b
#endif

.text
.balign 4

.macro restore_csrs state
    ld t0, 520(\state)
    ld t1, 528(\state)
    vsetvl zero, t0, t1
    ld t0, 536(\state)
    csrw vcsr, t0
    ld t0, 512(\state)
    csrw vstart, t0
.endm

.macro load_state state
    vsetvli t0, zero, e8, m8, ta, ma
    vl8re8.v v0, (\state)
    addi t0, \state, 128
    vl8re8.v v8, (t0)
    addi t0, \state, 256
    vl8re8.v v16, (t0)
    addi t0, \state, 384
    vl8re8.v v24, (t0)
    restore_csrs \state
.endm

.macro capture_state state
    /* Snapshot the live CSRs before vsetvli can change them. */
    csrr t0, vstart
    sd t0, 512(\state)
    csrr t0, vl
    sd t0, 520(\state)
    csrr t0, vtype
    sd t0, 528(\state)
    csrr t0, vcsr
    sd t0, 536(\state)
    vsetvli t0, zero, e8, m8, ta, ma
    vs8r.v v0, (\state)
    addi t0, \state, 128
    vs8r.v v8, (t0)
    addi t0, \state, 256
    vs8r.v v16, (t0)
    addi t0, \state, 384
    vs8r.v v24, (t0)
.endm

.globl rvv_vlenb
rvv_vlenb:
    csrr a0, vlenb
    ret

/* clone(CLONE_VM | SIGCHLD) with a separate child stack. */
.globl rvv_spawn
rvv_spawn:
    addi a1, a1, -16
    sd a0, 0(a1)
    sd a2, 8(a1)
    li a0, 0x111
    li a2, 0
    li a3, 0
    li a4, 0
    li a7, __NR_clone
    ecall
    bnez a0, .Lspawn_parent
    ld t0, 0(sp)
    ld a0, 8(sp)
    jalr t0
    li a7, __NR_exit
    ecall
1:  j 1b
.Lspawn_parent:
    ret

/* Linux discards V state on syscalls. Load the test state in user mode,
   publish readiness, and wait for another task without executing ecall. */
.globl rvv_exchange
rvv_exchange:
    load_state a0
    fence rw, rw
    sw a4, 0(a2)
1:  lw t0, 0(a3)
    bltu t0, a5, 1b
    fence rw, rw
    capture_state a1
    ret

/* Prove that the handler really overwrote all vector state before returning. */
.globl rvv_signal_clobber
rvv_signal_clobber:
    load_state a0
    capture_state a1
    restore_csrs a0
    ret

.option pop
.section .note.GNU-stack,"",@progbits
