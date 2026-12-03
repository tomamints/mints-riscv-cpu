/* Run a scalar /init on baseline hardware with the same vector-enabled kernel. */
#include <asm/unistd.h>
#include "rva23_hwprobe.h"

asm(".section .text.init, \"ax\"\n.globl _start\n_start:\n"
    "mv a0, sp\ncall discovery_negative_main\n1: j 1b\n.previous\n");

static long syscall5(long nr, long a, long b, long c, long d, long e)
{
    register long a0 asm("a0") = a;
    register long a1 asm("a1") = b;
    register long a2 asm("a2") = c;
    register long a3 asm("a3") = d;
    register long a4 asm("a4") = e;
    register long a7 asm("a7") = nr;
    asm volatile("ecall" : "+r"(a0) : "r"(a1), "r"(a2), "r"(a3), "r"(a4), "r"(a7) : "memory");
    return a0;
}

static void write_message(const char *message, unsigned size)
{
    syscall5(__NR_write, 1, (long)message, size, 0, 0);
}

_Noreturn void discovery_negative_main(const unsigned long *stack)
{
    struct mints_hwprobe results[] = {
        {MINTS_HWPROBE_IMA_EXT_0, 0}, {MINTS_HWPROBE_ZICBOZ_BLOCK_SIZE, 0},
    };
    unsigned long hwcap = mints_linux_hwcap(stack);
    int failed = !(hwcap & (1UL << ('C' - 'A'))) || (hwcap & (1UL << ('V' - 'A')));
    failed |= syscall5(__NR_riscv_hwprobe, (long)results, 2, 0, 0, 0) != 0;
    failed |= results[0].key != MINTS_HWPROBE_IMA_EXT_0 ||
        !(results[0].value & MINTS_IMA_C) || (results[0].value & MINTS_CANDIDATE_EXTRA) ||
        results[1].key != MINTS_HWPROBE_ZICBOZ_BLOCK_SIZE || results[1].value != 0;
    if (failed) {
        static const char error[] = "RVA23-DISCOVERY-NEGATIVE-FAIL baseline hardware probe\n";
        write_message(error, sizeof error - 1);
        for (;;)
            syscall5(__NR_exit, 1, 0, 0, 0, 0);
    }
    static const char success[] = "RVA23-DISCOVERY-NEGATIVE-PASS no V/B/Zicboz\n";
    write_message(success, sizeof success - 1);
    for (;;)
        syscall5(__NR_ppoll, 0, 0, 0, 0, 0);
}
