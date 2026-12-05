/* A freestanding Linux /init for the RV64GC simulator. */
#include <asm/hwcap.h>
#include <asm/unistd.h>
#include <stddef.h>
#include <stdint.h>

enum { ROUNDS = 64, NCR = 32, AT_HWCAP = 16, SIGCHLD = 17 };

struct fp_state {
    uint64_t regs[NCR];
    uint32_t fcsr;
};
_Static_assert(offsetof(struct fp_state, fcsr) == 256, "Assembly layout");

extern double lp64d_add(double a, double b);
extern int fp_exchange(const struct fp_state *wanted, struct fp_state *observed,
                       long out_fd, long in_fd);

static long syscall5(long nr, long arg0, long arg1, long arg2, long arg3, long arg4)
{
    register long a0 asm("a0") = arg0;
    register long a1 asm("a1") = arg1;
    register long a2 asm("a2") = arg2;
    register long a3 asm("a3") = arg3;
    register long a4 asm("a4") = arg4;
    register long a7 asm("a7") = nr;
    asm volatile("ecall" : "+r"(a0) : "r"(a1), "r"(a2), "r"(a3), "r"(a4), "r"(a7) : "memory");
    return a0;
}

static void print(const char *str)
{
    size_t n = 0;
    while (str[n])
        ++n;
    syscall5(__NR_write, 1, (long)str, n, 0, 0);
}

static void hex(uint64_t value)
{
    char buf[] = "0x0000000000000000";
    const char digits[] = "0123456789abcdef";
    for (unsigned i = 0; i < 16; ++i)
        buf[17 - i] = digits[(value >> (4 * i)) & 15];
    print(buf);
}

static _Noreturn void fail(const char *why)
{
    print("LP64D-TEST-FAIL ");
    print(why);
    print("\n");
    for (;;)
        syscall5(__NR_exit, 1, 0, 0, 0, 0);
}

static int has_fd(const unsigned long *stack)
{
    const unsigned long *env = stack + 2 + stack[0]; /* argv terminator skipped */
    while (*env++)
        ;
    for (const unsigned long *aux = env; aux[0]; aux += 2)
        if (aux[0] == AT_HWCAP)
            return (aux[1] & (COMPAT_HWCAP_ISA_F | COMPAT_HWCAP_ISA_D)) ==
                   (COMPAT_HWCAP_ISA_F | COMPAT_HWCAP_ISA_D);
    return 0;
}

static void transfer(long fd, long nr)
{
    char token = 'K';
    if (syscall5(nr, fd, (long)&token, 1, 0, 0) != 1 || token != 'K')
        fail("pipe handoff");
}

static void check(unsigned task, unsigned round, unsigned reg, uint64_t want, uint64_t got)
{
    if (want == got)
        return;
    print("task=");
    hex(task);
    print(" round=");
    hex(round);
    print(" register=");
    hex(reg); /* 32 identifies fcsr */
    print(" expected=");
    hex(want);
    print(" observed=");
    hex(got);
    print("\n");
    fail("floating-point context mismatch");
}

static void exercise(unsigned task, long send, long recv)
{
    struct fp_state want, got;
    for (unsigned round = 0; round < ROUNDS; ++round) {
        for (unsigned reg = 0; reg < NCR; ++reg) {
            const uint64_t low = (uint32_t)(0x9e3779b9U * (reg + 1));
            if (reg & 1) {
                /* FLW boxes a distinct finite binary32 payload in each odd FPR. */
                const uint32_t single = 0x3f000000U | ((task + 1) << 20) |
                                        ((round + 1) << 8) | reg;
                want.regs[reg] = UINT64_C(0xffffffff00000000) | single;
            } else {
                want.regs[reg] = ((uint64_t)(task + 1) << 60) | ((uint64_t)(round + 1) << 32) | low;
            }
        }
        /* A uses round-down, B round-up. Both accrue distinct flag patterns. */
        want.fcsr = ((task ? 3U : 2U) << 5) | ((task ? 16U : 0U) | (round & 15U));
        if (fp_exchange(&want, &got, send, recv) != 0)
            fail("register exchange");
        for (unsigned reg = 0; reg < NCR; ++reg)
            check(task, round, reg, want.regs[reg], got.regs[reg]);
        check(task, round, NCR, want.fcsr, got.fcsr);
    }
}

int test_main(const unsigned long *initial_stack)
{
    int a_to_b[2], b_to_a[2], status;
    print("LP64D-TEST-BEGIN\n");
    if (!has_fd(initial_stack))
        fail("Linux AT_HWCAP lacks F/D");
    if (lp64d_add(1.25, 2.5) != 3.75)
        fail("double argument/result ABI");
    print("LP64D-ABI-PASS\n");

    if (syscall5(__NR_pipe2, (long)a_to_b, 0, 0, 0, 0) ||
        syscall5(__NR_pipe2, (long)b_to_a, 0, 0, 0, 0))
        fail("pipe2");
    long child = syscall5(__NR_clone, SIGCHLD, 0, 0, 0, 0);
    if (child < 0)
        fail("clone");

    if (child == 0) {
        syscall5(__NR_close, a_to_b[1], 0, 0, 0, 0);
        syscall5(__NR_close, b_to_a[0], 0, 0, 0, 0);
        transfer(a_to_b[0], __NR_read); /* A seeds its FPRs first. */
        exercise(1, b_to_a[1], a_to_b[0]);
        return 0;
    }

    syscall5(__NR_close, a_to_b[0], 0, 0, 0, 0);
    syscall5(__NR_close, b_to_a[1], 0, 0, 0, 0);
    exercise(0, a_to_b[1], b_to_a[0]);
    /* The final A check does not load any previous FPR image into the test
     * slots again. B still has to switch back after A checked its state. */
    transfer(a_to_b[1], __NR_write);
    if (syscall5(__NR_wait4, child, (long)&status, 0, 0, 0) != child || status)
        fail("child did not complete");

    print("LP64D-CONTEXT-PASS tasks=2 rounds_per_task=64 fprs_per_task=32 fcsr=checked\n");
    print("LP64D-MIXED-PASS f32_nanboxed=16 f64=16 per_task\n");
    print("LP64D-TEST-PASS\n");
    /* The host stops simulation on the marker. Avoid exiting PID 1 meanwhile. */
    for (;;)
        syscall5(__NR_ppoll, 0, 0, 0, 0, 0);
}
