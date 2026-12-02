/* Position-independent VS payload. a0=token, a1=buffer, a2=vcsr. */
.section .rodata
.balign 4
.option push
.option norelax
.option norvc
.option arch, +v
.globl kvm_vector_guest_start, kvm_vector_guest_end
kvm_vector_guest_start:
    lla t0, .Lexception
    csrw stvec, t0
    li t0, 1 << 9
    csrs sstatus, t0
    vsetvli zero, zero, e8, m8, ta, ma
    vl8re8.v v0, (a1)
    addi t0, a1, 128
    vl8re8.v v8, (t0)
    addi t0, a1, 256
    vl8re8.v v16, (t0)
    addi t0, a1, 384
    vl8re8.v v24, (t0)
    vsetivli zero, 16, e8, m1, ta, ma
    csrw vcsr, a2
    li t0, 2
    csrw vstart, t0
    lui t0, 0x10000
    sb a0, 0(t0)             /* Pause with dirty vector registers. */
    addi t1, a1, 512
    csrr t0, vstart
    sd t0, 512(t1)
    csrr t0, vl
    sd t0, 520(t1)
    csrr t0, vtype
    sd t0, 528(t1)
    csrr t0, vcsr
    sd t0, 536(t1)
    vsetvli zero, zero, e8, m8, ta, ma
    vs8r.v v0, (t1)
    addi t0, t1, 128
    vs8r.v v8, (t0)
    addi t0, t1, 256
    vs8r.v v16, (t0)
    addi t0, t1, 384
    vs8r.v v24, (t0)
    fence rw, rw
    addi a0, a0, 32
    lui t0, 0x10000
    sb a0, 0(t0)
1:  j 1b
.balign 4
.Lexception:
    li a0, 255
    lui t0, 0x10000
    sb a0, 0(t0)
    j 1b
kvm_vector_guest_end:
.option pop
.section .note.GNU-stack,"",@progbits
