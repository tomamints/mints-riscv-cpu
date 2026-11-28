#include "riscv_test.h"
#include "test_macros.h"

#ifdef CAPACITY_INVALID
RVTEST_RV64M
#else
RVTEST_RV64U
#endif
RVTEST_CODE_BEGIN
#ifdef CAPACITY_INVALID
    # Aligned access just outside RAM must trap. A split store at the last
    # word must not modify the mapped portion before detecting the fault.
    li TESTNUM, 1
    csrr s0, mtvec
    la t0, capacity_trap
    csrw mtvec, t0
    csrw medeleg, zero
    li t0, 0x84000000
    li t1, 0x123456789abcdef0
    sd t1, -8(t0)
    li t5, 7
    la t3, outside_store
    la t4, after_outside_store
outside_store:
    sd zero, 0(t0)
    j fail
after_outside_store:
    li t5, 5
    la t3, outside_load
    la t4, after_outside_load
outside_load:
    ld t2, 0(t0)
    j fail
after_outside_load:
    li t5, 7
    la t3, split_store
    la t4, after_split_store
split_store:
    sd zero, -3(t0)
    j fail
after_split_store:
    ld t2, -8(t0)
    bne t2, t1, fail
    csrw mtvec, s0
    RVTEST_PASS

.align 2
capacity_trap:
    csrr t2, mcause
    bne t2, t5, fail
    csrr t2, mtval
    bne t2, t0, fail
    csrr t2, mepc
    bne t2, t3, fail
    csrw mepc, t4
    mret
#else
    li TESTNUM, 1
    li t0, 0x80fffff8
    li t1, 0x123456789abcdef0
    sd t1, 0(t0)
    ld t2, 0(t0)
    bne t1, t2, fail
    li TESTNUM, 2
    li t0, 0x81000000
    not t1, t1
    sd t1, 0(t0)
    ld t2, 0(t0)
    bne t1, t2, fail
    # Unaligned access above the historical 16 MiB normal-memory boundary.
    # This crosses an eight-byte word and must be split by memunit.
    li TESTNUM, 3
    sd t1, 5(t0)
    ld t2, 5(t0)
    bne t1, t2, fail
    li TESTNUM, 4
    li t0, 0x83fffff8
    sd t1, 0(t0)
    ld t2, 0(t0)
    bne t1, t2, fail
    li TESTNUM, 5
    li t1, 0xa5
    sb t1, 7(t0)
    lbu t2, 7(t0)
    bne t1, t2, fail
    li TESTNUM, 6
    li t1, 0x7654
    sh t1, 6(t0)
    lhu t2, 6(t0)
    bne t1, t2, fail
    li TESTNUM, 7
    li t1, 0x12345678
    sw t1, 4(t0)
    lwu t2, 4(t0)
    bne t1, t2, fail
    RVTEST_PASS
#endif
fail:
#ifdef CAPACITY_INVALID
    csrw mtvec, s0
#endif
    RVTEST_FAIL
RVTEST_CODE_END
.data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
