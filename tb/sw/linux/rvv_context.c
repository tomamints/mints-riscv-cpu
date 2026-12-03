/* Freestanding Linux /init. Leave vector discovery and context to Linux. */
#include <asm/unistd.h>
#include <linux/prctl.h>
#include <stddef.h>
#include <stdint.h>
#include "rva23_hwprobe.h"

enum { VREG_BYTES = 16, VREGS = 32, ROUNDS = 8, SIGNAL_ROUNDS = 8 };
enum { SIGUSR1 = 10 };

struct rvv_state {
    _Alignas(16) uint8_t regs[VREGS * VREG_BYTES];
    unsigned long vstart, vl, vtype, vcsr;
};

_Static_assert(offsetof(struct rvv_state, vstart) == 512, "Assembly layout");
_Static_assert(offsetof(struct rvv_state, vl) == 520, "Assembly layout");
_Static_assert(offsetof(struct rvv_state, vtype) == 528, "Assembly layout");
_Static_assert(offsetof(struct rvv_state, vcsr) == 536, "Assembly layout");

extern int vector_c_main(void);
extern unsigned long rvv_vlenb(void);
extern long rvv_spawn(int (*worker)(long), void *stack_top, long arg);
extern void rvv_exchange(const struct rvv_state *want, struct rvv_state *got,
                         volatile unsigned *publish, const volatile unsigned *wait,
                         unsigned event, unsigned expected);
extern void rvv_signal_clobber(const struct rvv_state *want, struct rvv_state *got);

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

static void print(const char *s)
{
    unsigned int n = 0;
    while (s[n])
        ++n;
    syscall5(__NR_write, 1, (long)s, n, 0, 0);
}

static void hex(unsigned long value)
{
    char buf[] = "0x0000000000000000";
    const char digits[] = "0123456789abcdef";
    for (unsigned i = 0; i < 16; ++i)
        buf[17 - i] = digits[(value >> (4 * i)) & 15];
    print(buf);
}

static _Noreturn void fail(const char *stage)
{
    print("RVV-TEST-FAIL ");
    print(stage);
    print("\n");
    for (;;)
        syscall5(__NR_exit, 1, 0, 0, 0, 0);
}

static void discovery(const unsigned long *stack)
{
    struct mints_hwprobe result = {MINTS_HWPROBE_IMA_EXT_0, 0};
    if (!(mints_linux_hwcap(stack) & (1UL << ('V' - 'A'))))
        fail("AT_HWCAP V");
    if (syscall5(__NR_riscv_hwprobe, (long)&result, 1, 0, 0, 0) ||
        result.key != MINTS_HWPROBE_IMA_EXT_0 || !(result.value & MINTS_IMA_V))
        fail("riscv_hwprobe V");
    long ctrl = syscall5(__NR_prctl, PR_RISCV_V_GET_CONTROL, 0, 0, 0, 0);
    if (ctrl < 0 || (ctrl & PR_RISCV_V_VSTATE_CTRL_CUR_MASK) != PR_RISCV_V_VSTATE_CTRL_ON)
        fail("prctl V");
    if (rvv_vlenb() != VREG_BYTES)
        fail("vlenb");
    print("RVV-DISCOVERY-PASS vlenb=16\n");
}

#ifdef MINTS_TEST_RVA23_DISCOVERY
static void candidate_contract(void)
{
    struct mints_hwprobe results[] = {
        {MINTS_HWPROBE_IMA_EXT_0, 0}, {MINTS_HWPROBE_ZICBOZ_BLOCK_SIZE, 0},
    };
    if (syscall5(__NR_riscv_hwprobe, (long)results, 2, 0, 0, 0) ||
        results[0].key != MINTS_HWPROBE_IMA_EXT_0 ||
        (results[0].value & MINTS_CANDIDATE_EXTRA) != MINTS_CANDIDATE_EXTRA ||
        results[1].key != MINTS_HWPROBE_ZICBOZ_BLOCK_SIZE || results[1].value != 64)
        fail("candidate hwprobe V/B/Zicboz/64B");

    unsigned long answer;
    asm volatile("sh1add %0, %1, %2" : "=r"(answer) : "r"(3UL), "r"(8UL));
    if (answer != 14)
        fail("Zba sh1add");
    asm volatile("andn %0, %1, %2" : "=r"(answer) : "r"(15UL), "r"(3UL));
    if (answer != 12)
        fail("Zbb andn");
    asm volatile("bset %0, %1, %2" : "=r"(answer) : "r"(3UL), "r"(8UL));
    if (answer != 259)
        fail("Zbs bset");

    static _Alignas(64) volatile uint8_t blocks[192];
    for (size_t i = 0; i < sizeof blocks; ++i)
        blocks[i] = 0xa5;
    asm volatile("fence rw,rw; cbo.zero (%0); fence rw,rw"
                 : : "r"(&blocks[64 + 17]) : "memory");
    for (size_t i = 0; i < sizeof blocks; ++i)
        if (blocks[i] != (i >= 64 && i < 128 ? 0 : 0xa5))
            fail("Zicboz 64B extent and adjacent guards");
    print("RVA23-DISCOVERY-PASS V/B/Zicboz block=64\n");
}
#endif

static void seed(struct rvv_state *s, unsigned tag, unsigned round)
{
    for (unsigned i = 0; i < sizeof s->regs; ++i)
        s->regs[i] = (uint8_t)(tag * 59 + round * 11 + 17 * i + (i >> 8));
    s->vstart = 1 + (round & 1);
    s->vl = 4 + (round & 3);
    s->vtype = tag & 1 ? 0x08 : 0xd1; /* e16,m1,tu,mu or e32,m2,ta,ma */
    s->vcsr = ((tag << 1) + round) & 7;
}

static void check(const char *stage, unsigned byte, unsigned long want, unsigned long got)
{
    if (want == got)
        return;
    print("state offset=");
    hex(byte);
    print(" expected=");
    hex(want);
    print(" observed=");
    hex(got);
    print("\n");
    fail(stage);
}

static void compare(const char *stage, const struct rvv_state *want, const struct rvv_state *got)
{
    for (unsigned i = 0; i < sizeof want->regs; ++i)
        check(stage, i, want->regs[i], got->regs[i]);
    check(stage, 512, want->vstart, got->vstart);
    check(stage, 520, want->vl, got->vl);
    check(stage, 528, want->vtype, got->vtype);
    check(stage, 536, want->vcsr, got->vcsr);
}

static volatile unsigned phase;
static _Alignas(16) uint8_t child_stack[16384];

static void wait_for(const volatile unsigned *var, unsigned min)
{
    while (*var < min)
        asm volatile("" ::: "memory");
}

static void join(long child, const char *stage)
{
    int status;
    if (syscall5(__NR_wait4, child, (long)&status, 0, 0, 0) != child || status)
        fail(stage);
}

static int context_worker(long unused)
{
    (void)unused;
    struct rvv_state want, got;
    for (unsigned round = 0; round < ROUNDS; ++round) {
        unsigned base = round * 4;
        wait_for(&phase, base + 1);
        seed(&want, 2, round);
        rvv_exchange(&want, &got, &phase, &phase, base + 2, base + 3);
        compare("child context state", &want, &got);
        phase = base + 4;
    }
    return 0;
}

static void context(void)
{
    long child = rvv_spawn(context_worker, child_stack + sizeof child_stack, 0);
    if (child < 0)
        fail("context clone");
    struct rvv_state want, got;
    for (unsigned round = 0; round < ROUNDS; ++round) {
        unsigned base = round * 4;
        seed(&want, 1, round);
        rvv_exchange(&want, &got, &phase, &phase, base + 1, base + 2);
        compare("parent context state", &want, &got);
        phase = base + 3;
        wait_for(&phase, base + 4);
    }
    join(child, "child context exit");
    print("RVV-CONTEXT-PASS tasks=2 rounds_per_task=8 registers=32 csrs=4\n");
}

static struct rvv_state handler_want, handler_got;
static volatile unsigned sig_request, handled;
static void handle_usr1(int signo)
{
    if (signo != SIGUSR1)
        fail("signal number");
    rvv_signal_clobber(&handler_want, &handler_got);
    ++handled;
}

static int signal_sender(long parent)
{
    for (unsigned i = 1; i <= SIGNAL_ROUNDS; ++i) {
        wait_for(&sig_request, i);
        if (syscall5(__NR_kill, parent, SIGUSR1, 0, 0, 0))
            fail("signal send");
    }
    return 0;
}

static void signal_roundtrips(void)
{
    /* Raw RISC-V kernel sigaction without SA_RESTORER. Use the vDSO return. */
    struct {
        void (*handler)(int);
        unsigned long flags;
        unsigned long mask;
    } action = {handle_usr1, 0, 0};
    if (syscall5(__NR_rt_sigaction, SIGUSR1, (long)&action, 0, sizeof action.mask, 0))
        fail("rt_sigaction");
    long pid = syscall5(__NR_getpid, 0, 0, 0, 0, 0);
    if (pid <= 0)
        fail("getpid");
    long child = rvv_spawn(signal_sender, child_stack + sizeof child_stack, pid);
    if (child < 0)
        fail("signal clone");
    for (unsigned i = 0; i < SIGNAL_ROUNDS; ++i) {
        struct rvv_state want, got;
        seed(&want, 3, i);
        seed(&handler_want, 4, i + 2);
        rvv_exchange(&want, &got, &sig_request, &handled, i + 1, i + 1);
        if (handled != i + 1)
            fail("signal delivery");
        compare("signal handler state", &handler_want, &handler_got);
        compare("sigreturn state", &want, &got);
    }
    join(child, "signal sender exit");
    print("RVV-SIGNAL-PASS deliveries=8 registers=32 csrs=4\n");
}

int rvv_test_main(const unsigned long *stack)
{
    print("RVV-TEST-BEGIN\n");
    discovery(stack);
#ifdef MINTS_TEST_RVA23_DISCOVERY
    candidate_contract();
#endif
    int result = vector_c_main();
    if (result != 1) {
        print("C workload result=");
        hex(result);
        print("\n");
        fail("C workload");
    }
    print("RVV-C-WORKLOAD-PASS lengths=12\n");
    context();
    signal_roundtrips();
    print("RVV-TEST-PASS\n");
    for (;;)
        syscall5(__NR_ppoll, 0, 0, 0, 0, 0);
}
