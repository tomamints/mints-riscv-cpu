/* Fixture M-mode policy for OpenSBI v1.3.1, which predates state-enable
 * initialization. The default/FPGA reset ROM is not affected. */
.section .text.init
.globl _start
_start:
    li t0, (1 << 63) | (1 << 62)
    csrw 0x30c, t0          /* mstateen0.SE + ENVCFG */
    csrw 0x60c, t0          /* hstateen0.SE + ENVCFG */
    li a0, 0
    li a1, LINUX_DTB_ADDR
    li t0, 0x80000000
    jr t0
