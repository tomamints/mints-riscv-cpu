/* Freestanding RV64 Linux init for an in-simulator KVM smoke test.
 * No RISC-V floating-point ABI or userspace package is required.
 */
#include <asm/unistd.h>
#include <linux/kvm.h>
#include <linux/mman.h>
#include <linux/reboot.h>
#include <stddef.h>

#define RAM_BASE 0x80000000UL
#define RAM_SIZE 0x04000000UL
#define KERNEL_OFFSET 0x00200000UL
#define DTB_OFFSET 0x03f00000UL
#define UART 0x10000000UL

static long sys(long nr, long x0, long x1, long x2, long x3, long x4, long x5)
{
    register long a0 asm("a0") = x0, a1 asm("a1") = x1, a2 asm("a2") = x2;
    register long a3 asm("a3") = x3, a4 asm("a4") = x4, a5 asm("a5") = x5;
    register long a7 asm("a7") = nr;
    asm volatile("ecall" : "+r"(a0)
                 : "r"(a1), "r"(a2), "r"(a3), "r"(a4), "r"(a5), "r"(a7) : "memory");
    return a0;
}

static void say(const char *s)
{
    unsigned long n = 0;
    while (s[n]) ++n;
    if (n) sys(__NR_write, 1, (long)s, n, 0, 0, 0);
}

static void hex(unsigned long n)
{
    char s[19] = "0x";
    for (unsigned i = 0; i < 16; ++i) {
        s[2 + i] = "0123456789abcdef"[n >> 60];
        n <<= 4;
    }
    s[18] = 0;
    say(s);
}

static void stop(void) __attribute__((noreturn));
static void stop(void)
{
    /* A simulator-side marker controls normal termination. */
    for (;;) {
        const long wait[2] = {1, 0};
        sys(__NR_nanosleep, (long)wait, 0, 0, 0, 0, 0);
    }
}

static void fail(const char *where, long v) __attribute__((noreturn));
static void fail(const char *where, long v)
{
    say("MINTS-KVM-FAIL ");
    say(where);
    say(" ");
    hex(v);
    say("\n");
    stop();
}

static long must(const char *where, long v)
{
    if (v < 0) fail(where, v);
    return v;
}

static long kio(long fd, unsigned long request, unsigned long argument)
{
    return sys(__NR_ioctl, fd, request, argument, 0, 0, 0);
}

static long open_file(const char *name, int flags)
{
    return sys(__NR_openat, -100, (long)name, flags, 0, 0, 0);
}

static long map(unsigned long size, int flags, long fd)
{
    return must("mmap", sys(__NR_mmap, 0, size, PROT_READ | PROT_WRITE, flags, fd, 0));
}

static void load_blob(const char *name, char *dst, unsigned long room)
{
    long fd = must(name, open_file(name, 0));
    unsigned long used = 0;
    for (;;) {
        if (room == used) fail("blob too large", used);
        long n = must("read blob", sys(__NR_read, fd, (long)(dst + used), room - used, 0, 0, 0));
        if (!n) break;
        used += n;
    }
    if (!used) fail("empty blob", 0);
    sys(__NR_close, fd, 0, 0, 0, 0, 0);
}

static void set_core(long cpu, unsigned long index, unsigned long value)
{
    struct kvm_one_reg r = {
        .id = KVM_REG_RISCV | KVM_REG_SIZE_U64 | KVM_REG_RISCV_CORE | index,
        .addr = (unsigned long)&value,
    };
    must("KVM_SET_ONE_REG", kio(cpu, KVM_SET_ONE_REG, (unsigned long)&r));
}

static unsigned char uart_regs[8];
static unsigned char divisor[2];
static int tx_irq_pending;
static char line[768];
static unsigned long line_len;
static int guest_pass;

static int same(const char *a, const char *b)
{
    while (*a && *a == *b) { ++a; ++b; }
    return *a == *b;
}

static void emit(unsigned char c)
{
    if (c == '\r') return;
    if (c == '\n') {
        line[line_len] = 0;
        if (same(line, "BUSYBOX-TEST-PASS")) guest_pass = 1;
        if (same(line, "BUSYBOX-TEST-FAIL")) fail("guest BusyBox", 0);
    }
    line[line_len++] = c;
    if (c == '\n' || line_len == sizeof(line)) {
        must("guest UART", sys(__NR_write, 1, (long)line, line_len, 0, 0, 0));
        line_len = 0;
    }
}

static void uart(struct kvm_run *run)
{
    unsigned long addr = run->mmio.phys_addr;
    if (addr < UART || addr >= UART + 8 || run->mmio.len != 1)
        fail("unsupported guest MMIO", addr);
    unsigned int reg = addr - UART;
    int dlab = uart_regs[3] & 0x80;
    if (run->mmio.is_write) {
        unsigned char val = run->mmio.data[0];
        if (dlab && reg <= 1)
            divisor[reg] = val;
        else if (reg == 0) {
            if (!(uart_regs[4] & 0x10)) emit(val);
            /* The test sink drains each byte immediately. */
            tx_irq_pending = 1;
        } else {
            if ((reg == 1 && (val & 2) && !(uart_regs[1] & 2)) ||
                (reg == 2 && (val & 4)))
                tx_irq_pending = 1;
            uart_regs[reg] = val;
        }
    } else {
        unsigned char val;
        switch (reg) {
        case 0: case 1: val = dlab ? divisor[reg] : uart_regs[reg]; break;
        case 2:
            /* Linux with IRQ 0 polls IIR before draining userspace TX. */
            val = (uart_regs[2] & 1) ? 0xc0 : 0x00;
            if (tx_irq_pending && (uart_regs[1] & 2)) {
                val |= 0x02;  /* THRE pending. */
                tx_irq_pending = 0;
            } else
                val |= 0x01;  /* No interrupt pending. */
            break;
        case 5: val = 0x60; break;
        case 6:
            if (uart_regs[4] & 0x10) {
                /* MCR loopback: RTS->CTS, DTR->DSR, OUT1->RI, OUT2->DCD. */
                unsigned m = uart_regs[4];
                val = ((m & 2) << 3) | ((m & 1) << 5) | ((m & 4) << 4) | ((m & 8) << 4);
            } else val = 0xb0;
            break;
        default: val = uart_regs[reg]; break;
        }
        run->mmio.data[0] = val;
    }
}

static void step(long cpu, struct kvm_run *run)
{
    for (;;) {
        long v = kio(cpu, KVM_RUN, 0);
        if (v == -4 || v == -11) continue;  /* EINTR/EAGAIN. */
        must("KVM_RUN", v);
        if (run->exit_reason == KVM_EXIT_INTR) continue;
        if (run->exit_reason != KVM_EXIT_MMIO)
            fail("unexpected KVM exit", run->exit_reason);
        return;
    }
}

#ifdef KVM_RVV
struct rvv_state {
    _Alignas(16) unsigned char regs[512];
    unsigned long vstart, vl, vtype, vcsr;
};
_Static_assert(offsetof(struct rvv_state, vcsr) == 536, "Assembly layout");
extern const unsigned char kvm_vector_guest_start[], kvm_vector_guest_end[];
extern unsigned long rvv_vlenb(void);
extern long rvv_spawn(int (*worker)(long), void *stack_top, long arg);
extern void rvv_exchange(const struct rvv_state *, struct rvv_state *,
                         volatile unsigned *, const volatile unsigned *, unsigned, unsigned);
static _Alignas(16) unsigned char vector_stack[16384];
static volatile unsigned vector_phase;

static void seed_vector(struct rvv_state *s, unsigned tag)
{
    for (unsigned i = 0; i < sizeof(s->regs); ++i)
        s->regs[i] = (unsigned char)(tag * 53 + 7 * i + (i >> 8));
    s->vstart = 2;
    s->vl = 16;
    s->vtype = 0xc0;   /* e8,m1,ta,ma */
    s->vcsr = tag;
}

static void check_vector(const char *stage, const struct rvv_state *want,
                         const struct rvv_state *got)
{
    for (unsigned i = 0; i < sizeof(want->regs); ++i)
        if (want->regs[i] != got->regs[i])
            fail(stage, i);
    if (want->vstart != got->vstart || want->vl != got->vl ||
        want->vtype != got->vtype || want->vcsr != got->vcsr)
        fail(stage, 512);
}

static int host_vector_worker(long unused)
{
    (void)unused;
    struct rvv_state want, got;
    if (rvv_vlenb() != 16) fail("host vlenb", 0);
    seed_vector(&want, 3);
    /* No syscall while vector state is live. Linux discards it on syscalls. */
    rvv_exchange(&want, &got, &vector_phase, &vector_phase, 1, 2);
    check_vector("host vector context", &want, &got);
    return 0;
}

static void check_mmio(long cpu, struct kvm_run *run, unsigned char token)
{
    step(cpu, run);
    if (run->mmio.phys_addr != UART || !run->mmio.is_write ||
        run->mmio.len != 1 || run->mmio.data[0] != token)
        fail("vector guest MMIO token", run->mmio.data[0]);
}

static void test_kvm_vector(long kvm, long run_size)
{
    enum { TEST_PAGE = 4096, VECTOR_DATA_OFFSET = 1024 };
    struct {
        long vm, cpu;
        char *ram;
        struct kvm_run *run;
        struct rvv_state want;
    } probe[2];
    unsigned long size = (unsigned long)kvm_vector_guest_end -
                         (unsigned long)kvm_vector_guest_start;
    if (size > VECTOR_DATA_OFFSET) fail("guest vector payload size", size);
    for (unsigned n = 0; n < 2; ++n) {
        probe[n].vm = must("create vector VM", kio(kvm, KVM_CREATE_VM, 0));
        probe[n].ram = (char *)map(TEST_PAGE, MAP_PRIVATE | MAP_ANONYMOUS, -1);
        struct kvm_userspace_memory_region reg = {
            .guest_phys_addr = RAM_BASE, .memory_size = TEST_PAGE,
            .userspace_addr = (unsigned long)probe[n].ram,
        };
        must("vector memslot", kio(probe[n].vm, KVM_SET_USER_MEMORY_REGION, (long)&reg));
        for (unsigned long i = 0; i < size; ++i)
            probe[n].ram[i] = kvm_vector_guest_start[i];
        seed_vector(&probe[n].want, n + 1);
        for (unsigned i = 0; i < sizeof(probe[n].want.regs); ++i)
            probe[n].ram[VECTOR_DATA_OFFSET + i] = (char)probe[n].want.regs[i];
        probe[n].cpu = must("vector vCPU", kio(probe[n].vm, KVM_CREATE_VCPU, 0));
        probe[n].run = (struct kvm_run *)map(run_size, MAP_SHARED, probe[n].cpu);
        set_core(probe[n].cpu, KVM_REG_RISCV_CORE_REG(regs.pc), RAM_BASE);
        set_core(probe[n].cpu, KVM_REG_RISCV_CORE_REG(regs.a0), 'A' + n);
        set_core(probe[n].cpu, KVM_REG_RISCV_CORE_REG(regs.a1), RAM_BASE + VECTOR_DATA_OFFSET);
        set_core(probe[n].cpu, KVM_REG_RISCV_CORE_REG(regs.a2), n + 1);
    }

    long worker = must("clone host vector worker",
        rvv_spawn(host_vector_worker, vector_stack + sizeof(vector_stack), 0));
    while (vector_phase != 1) asm volatile("" ::: "memory");
    check_mmio(probe[0].cpu, probe[0].run, 'A');
    check_mmio(probe[1].cpu, probe[1].run, 'B');
    check_mmio(probe[0].cpu, probe[0].run, 'a');
    check_mmio(probe[1].cpu, probe[1].run, 'b');
    vector_phase = 2;
    int status;
    long waited = sys(__NR_wait4, worker, (long)&status, 0, 0, 0, 0);
    if (waited != worker || status)
        fail("join host vector worker", waited != worker ? waited : status);

    for (unsigned n = 0; n < 2; ++n) {
        const char *p = probe[n].ram + VECTOR_DATA_OFFSET + sizeof(probe[n].want.regs);
        check_vector("guest vector context", &probe[n].want, (const struct rvv_state *)p);
        must("unmap vector vCPU", sys(__NR_munmap, (long)probe[n].run, run_size, 0, 0, 0, 0));
        must("close vector vCPU", sys(__NR_close, probe[n].cpu, 0, 0, 0, 0, 0));
        must("close vector VM", sys(__NR_close, probe[n].vm, 0, 0, 0, 0, 0));
        must("unmap vector RAM", sys(__NR_munmap, (long)probe[n].ram, TEST_PAGE, 0, 0, 0, 0));
    }
    say("KVM-VECTOR-CONTEXT-PASS\n");
}
#endif

void _start(void)
{
    say("MINTS-KVM: host init\n");
    must("mount devtmpfs", sys(__NR_mount, (long)"devtmpfs", (long)"/dev",
         (long)"devtmpfs", 0, 0, 0));
    long kvm = must("open /dev/kvm", open_file("/dev/kvm", 2));
    long ver = must("KVM_GET_API_VERSION", kio(kvm, KVM_GET_API_VERSION, 0));
    if (ver != 12) fail("unexpected API version", ver);
    say("MINTS-KVM: /dev/kvm API 12\n");

    long vm = must("KVM_CREATE_VM", kio(kvm, KVM_CREATE_VM, 0));
    char *ram = (char *)map(RAM_SIZE, MAP_PRIVATE | MAP_ANONYMOUS, -1);
    struct kvm_userspace_memory_region region = {
        .guest_phys_addr = RAM_BASE, .memory_size = RAM_SIZE, .userspace_addr = (unsigned long)ram,
    };
    must("KVM_SET_USER_MEMORY_REGION", kio(vm, KVM_SET_USER_MEMORY_REGION, (unsigned long)&region));
    long cpu = must("KVM_CREATE_VCPU", kio(vm, KVM_CREATE_VCPU, 0));
    long run_size = must("KVM_GET_VCPU_MMAP_SIZE", kio(kvm, KVM_GET_VCPU_MMAP_SIZE, 0));
    struct kvm_run *run = (struct kvm_run *)map(run_size, MAP_SHARED, cpu);

    /* lui t0,0x10000; li t1,'K'; sb t1,0(t0); j . */
    unsigned int *probe = (unsigned int *)ram;
    probe[0] = 0x100002b7;
    probe[1] = 0x04b00313;
    probe[2] = 0x00628023;
    probe[3] = 0x0000006f;
    set_core(cpu, KVM_REG_RISCV_CORE_REG(regs.pc), RAM_BASE);
    step(cpu, run);
    if (run->mmio.phys_addr != UART || !run->mmio.is_write ||
        run->mmio.len != 1 || run->mmio.data[0] != 'K')
        fail("incorrect guest probe MMIO", run->mmio.phys_addr);
    say("KVM-HOST-SMOKE-PASS\n");

    /* Use a fresh vCPU so the probe's pending MMIO cannot leak into boot. */
    must("unmap probe vCPU", sys(__NR_munmap, (long)run, run_size, 0, 0, 0, 0));
    must("close probe vCPU", sys(__NR_close, cpu, 0, 0, 0, 0, 0));
    must("close probe VM", sys(__NR_close, vm, 0, 0, 0, 0, 0));
#ifdef KVM_RVV
    test_kvm_vector(kvm, run_size);
#endif
    vm = must("KVM_CREATE_VM for Linux", kio(kvm, KVM_CREATE_VM, 0));
    must("KVM_SET_USER_MEMORY_REGION for Linux",
         kio(vm, KVM_SET_USER_MEMORY_REGION, (unsigned long)&region));
    cpu = must("KVM_CREATE_VCPU for Linux", kio(vm, KVM_CREATE_VCPU, 0));
    run = (struct kvm_run *)map(run_size, MAP_SHARED, cpu);
    load_blob("/guest.Image", ram + KERNEL_OFFSET, DTB_OFFSET - KERNEL_OFFSET);
    load_blob("/guest.dtb", ram + DTB_OFFSET, RAM_SIZE - DTB_OFFSET);
    set_core(cpu, KVM_REG_RISCV_CORE_REG(regs.pc), RAM_BASE + KERNEL_OFFSET);
    set_core(cpu, KVM_REG_RISCV_CORE_REG(regs.a0), 0);
    set_core(cpu, KVM_REG_RISCV_CORE_REG(regs.a1), RAM_BASE + DTB_OFFSET);
    say("KVM-GUEST-BOOT-BEGIN\n");
    do {
        step(cpu, run);
        uart(run);
    } while (!guest_pass);
    say("KVM-GUEST-SMOKE-PASS\n");
    stop();
}
