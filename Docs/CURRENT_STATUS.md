# Current Status

As of 2026-11-13, MiNTs-CPU boots OpenSBI v1.3.1, Linux 6.12 and BusyBox 1.36.1
on a physical DE0-CV, with an interactive UART shell and the normal hardware
clocksource. The M1 Mac build workflow and the smaller board profile are
specified in the [board guide](../fpga/de0-cv/soc/README.md).

## Validated targets

| Target | Configuration | End-to-end result |
|---|---|---|
| Verilator on Apple M1 through Docker | Legacy simulated platform, 128 MiB RAM | Linux boot and `BUSYBOX-TEST-PASS` |
| Verilator VS guest (experimental) | Single-hart monitor, Sv39 + Sv39x4, virtual timer | Linux 6.12 switches to `riscv_clocksource` and reaches `BUSYBOX-TEST-PASS`. [Reproduce](LINUX_SETUP.md#experimental-vs-linux-smoke-test) |
| Verilator Linux KVM (experimental) | Linux 6.12 host, one guest vCPU, Sv39x4 | Host `/dev/kvm` API 12, guest UART MMIO probe, and Linux 6.12 guest reaches `BUSYBOX-TEST-PASS`. [Reproduce](LINUX_SETUP.md#experimental-linux-kvm-smoke-test) |
| DE0-CV physical FPGA | 20 MHz, 64 MiB SDRAM, 100 Hz periodic Linux ticks | BusyBox shell, repeated UART commands, CPU/file/zero-data load, sleep and idle recovery |
| Whisper reference comparison | Historical simulation configurations | Over 61 million compared architectural instructions through BusyBox autotest; not rerun for the final board profile |

The standard kernel rebuild also embeds [MiNTs Life](../examples/life/README.md),
a static RV64IMAC/LP64 C application. Its UART demo, self-test and deterministic
benchmark checksums have passed on the board, with shell operation after exit.
Benchmark time is application wall time, not hardware CPI.

A shell prompt alone is not the board test criterion. Continued command
responses, timer interrupts and time progression were also checked.

## Configuration comparison

| Item | Plain Makefile defaults | Linux simulator rebuild profile | DE0-CV build defaults |
|---|---:|---:|---:|
| RAM | 128 MiB | 128 MiB | 64 MiB |
| I-cache | 4 KiB | 4 KiB | 1 KiB |
| D-cache | 4 KiB | 16 KiB | 1 KiB |
| Store buffer | 4 | 8 | 4 |
| ITLB / DTLB entries | 8 each | 8 each | 2 each |
| Branch prediction | Enabled | Enabled | Disabled |
| D-cache policy | Write-through | Write-through | Write-through |
| DTB timebase | 50 MHz | 50 MHz | 20 MHz |

These are selected profiles, not size limits. Caches use 32-byte lines. The
board cache data arrays use synchronous M10K RAM. The board also enables
read-only JTAG CPU snapshots. Its 100 Hz kernel setting changes interrupt
frequency, not CPU frequency or the `riscv_clocksource` timebase.

## RVA23S64 readiness

The target is the mandatory profile in the [ratified RVA23 v1.0 specification](https://docs.riscv.org/reference/rva23/v1.0/rva23-profiles.html).
The current configuration is an RV64IMAC Linux platform with selected
extensions, **not** an RVA23S64 implementation. This initial audit tracks
the requirements inherited from RVA23U64 as well as the S-mode additions.
The [candidate acceptance checklist](RVA23_CHECKLIST.md#rva23s64-candidate-acceptance-checklist)
pairs each mandatory requirement with its existing evidence and remaining checks.
“Present” means the feature has a functioning implementation with some
evidence, not an assertion of full compliance. “Review” includes features
for which a related facility exists but the profile guarantee is unproven.

| Mandatory requirement | Current state | Evidence or next acceptance check |
| --- | --- | --- |
| RV64I, little-endian; M, A, C | Present | The [fixed ACT4 suite](TEST_STATUS.md#rv64-act4-sail-and-spike) passes 356/359 on both cache-block geometries. The three differences are PMP instruction-fetch boundary cases |
| Zicsr, Zifencei, Zicntr | Present | CSR/trap tests, posted-store `FENCE.I` regression, and all selected Zicntr cases including consecutive `instret` reads and xRET accounting |
| Zicond | Present | `czero.eqz` and `czero.nez` use full-width operands and existing forwarding. Directed tests and the two ACT4 Zicond cases pass in Verilator |
| F, D | Experimental | The RV64GC simulator advertises F/D and passes [204/204 ACT4 cases](TEST_STATUS.md#experimental-rv64gc-act4) across F, D and Zcd. Seeded results and flags match Spike. The [Linux LP64D call and two-task FP context test](TEST_STATUS.md#linux-lp64d-context-switching) pass. Full conformance is not established |
| B (Zba, Zbb, Zbs); Zcb | Experimental | The opt-in simulator passes [52/52 ACT4 cases](TEST_STATUS.md#experimental-bit-manipulation-and-zcb). This does not change the default RV64IMAC build and has not been tested on FPGA |
| V | Partial | Opt-in [integer execution](TEST_STATUS.md#experimental-vector-integer-execution) and [restartable unit-stride, constant-stride and indexed loads/stores](TEST_STATUS.md#experimental-vector-loads-and-stores) use 32 vector registers. Whole-register save/restore, packed-mask transfers, integer mask comparisons, mask logic and scans, integer multiplication and multiply-add, reductions, division/remainder, both integer slide directions, register gathers, compression, and mask prefix counts are included. [Whole-register copies and FP scalar moves](TEST_STATUS.md#experimental-whole-register-and-floating-point-scalar-moves) transfer data between register groups and between scalar FP and vector registers. [Carry/borrow and mask-prefix operations](TEST_STATUS.md#experimental-vector-carryborrow-and-mask-prefix) produce and consume packed masks. [Merge and single-position slides](TEST_STATUS.md#experimental-vector-merge-and-single-position-slides) cover integer and FP forms. [Integer widening and extension](TEST_STATUS.md#experimental-vector-widening-and-integer-extension) include signed/unsigned widened add/subtract and zero/sign extension. [Fixed-point arithmetic and narrowing shifts](TEST_STATUS.md#experimental-vector-fixed-point-arithmetic) cover rounding and sticky saturation. Segment transfers and fault-only-first loads are included. [FP32/FP64 vector arithmetic](TEST_STATUS.md#experimental-vector-floating-point) includes comparison, reduction, conversion, FP32-to-FP64 widening arithmetic and reciprocal/reciprocal-square-root estimates. The [single full-V ACT4 reference](TEST_STATUS.md#remaining-v-coverage) passes 2,301/2,301 selected integer, FP, memory, Zvbb and Zvfhmin fixtures. The [Linux RVV simulator test](TEST_STATUS.md#experimental-linux-rvv-userspace) passes the GCC-vectorized workload, timer-driven task switches and signal return. See [remaining V coverage](TEST_STATUS.md#remaining-v-coverage). Full V conformance and FPGA operation remain unverified |
| Zvbb | Experimental | All ten instruction families have RTL in the integer simulator, including widening shift. Directed results and a seeded element workload pass in Verilator, Spike and Sail. The [pinned upstream Zvbb suites](TEST_STATUS.md#upstream-zvbb-probe) pass 61/61 in Verilator. No extension is advertised |
| Zvkt | Review | [Sampled RVV and Zvbb retirement timing](TEST_STATUS.md#experimental-vector-integer-execution) matches at SEW 8, 16, 32 and 64. No full data-independent timing or physical guarantee |
| Zvfhmin | Experimental | The opt-in vector build supports binary16/binary32 widen and narrow conversions. Both pinned [Zvfhmin ACT4 tests](TEST_STATUS.md#experimental-vector-floating-point) and the directed reference checks pass. Full vector profile conformance is not established |
| Zfhmin | Experimental | Binary16 loads, stores, moves and conversions to and from binary32 and binary64 pass [14/14 ACT4 cases](TEST_STATUS.md#experimental-zfhmin). Native half-precision arithmetic is not included |
| Zfa | Experimental | RV64 F/D immediate constants, rounding, NaN-propagating min/max, quiet comparisons and modular conversion pass [26/26 ACT4 cases](TEST_STATUS.md#additional-scalar-instructions-and-hints) |
| Zimop, Zcmop | Experimental | 40 zero-writing MOPs and 8 compressed MOPs pass [48/48 ACT4 cases](TEST_STATUS.md#additional-scalar-instructions-and-hints) |
| Zawrs | Experimental | WRS waits on the live LR reservation. Directed and ACT4 cases cover timeout, timer wakeup, invalidation by a DMA write and the lower-privilege TW exception |
| Zihintpause, Zihintntl | Present as hints | Existing encodings preserve architectural behavior and pass the selected ACT4 cases. No locality-policy or power-saving effect is claimed |
| Zihpm | Experimental | Four selectable counters in the opt-in simulator. The default build still exposes inactive HPM slots. See [counter tests](TEST_STATUS.md#experimental-hardware-performance-counters) |
| Zicclsm | Experimental | Opt-in Sv39 scalar accesses can cross between independently translated RAM pages. [Cross-page tests](TEST_STATUS.md#experimental-cross-page-misaligned-accesses) cover data integrity, fault addresses, and prevention of partial stores on permission faults |
| Ziccif, Ziccrse, Ziccamoa, Za64rs | Review | Selected [main-memory ACT4 checks](TEST_STATUS.md#main-memory-and-trap-value-audit) and [directed DMA contention tests](TEST_STATUS.md#aligned-fetch-and-amo-with-an-independent-dma-agent) cover aligned fetches, LR/SC and AMOs. Full PMA guarantees remain unproven |
| Zic64b | Experimental | The opt-in simulator uses aligned 64-byte blocks. The [DE0-CV 64-byte fit](TEST_STATUS.md#de0-cv-64-byte-block-fit) meets 20 MHz timing, but has not been run on the board. The default remains 32 bytes |
| Zicbom, Zicboz | Experimental | Write-through D-cache maintenance, block zeroing, and M/S environment CSR controls. Directed tests and the [development ACT4 slice](TEST_STATUS.md#rva23-development-slice) check memory effects and trap behavior |
| Zicbop | Present as ignored hints | The three prefetch encodings pass ACT4 and do not initiate memory accesses in this implementation |
| Zkt | Review | The [scalar retirement timing regression](TEST_STATUS.md#scalar-zkt-timing-regression) checks the effect of different operands in Verilator. This is not a complete proof or a hardware claim |
| Supm, Ssnpm | Partial | Directed and ACT4 cases check host U-mode masking, MPRV and the MXR exemption. The [combined tests](TEST_STATUS.md#combined-rv64-verification) cover VS/VU masking, HLV/HSV, HUPMM and the HLVX exemption. The [stock Linux 6.13 selftest](TEST_STATUS.md#experimental-linux-supm-userspace) passes 61/61 in Verilator, including dereference and tagged-address control across fork/exec |
| Svbare, Sv39, Sstvecd | Present | Existing mode-switch, page-table and trap-vector tests; retain Linux boot as a regression |
| Svade | Present | The existing Sv39 walker faults when software needs to update PTE A/D bits. The development ACT4 reference uses the same policy |
| Ssccptr, Sstvala | Review | The [selected ACT4 checks](TEST_STATUS.md#main-memory-and-trap-value-audit) pass for hardware page-table reads and S/U traps. The [combined probe](TEST_STATUS.md#supervisor-113-scope) also checks selected guest trap values |
| Ssu64xl | Present | `sstatus.UXL` exposes 64-bit UXLEN, as used by the Linux userspace |
| Sscounterenw | Present for tested counters | Directed checks cover `cycle`, `time`, and `instret` with HPM off and programmable-counter access with HPM on |
| Ss1p13 | Audit | A separate [Supervisor 1.13 and Sha probe](TEST_STATUS.md#supervisor-113-scope) passes 93/93 selected ACT4 files with the reference modeling the same VMID width. The default target still declares supervisor 1.12 |
| Svinval, Svnapot | Experimental | SINVAL.VMA uses the conservative full TLB flush path. [Svnapot tests](TEST_STATUS.md#svnapot-contiguous-range-and-remap) verify fetch, load, store and remap in all 16 slices of a 64 KiB region in HS, VS and G-stage. ACT4 also checks reserved PTEs |
| Svpbmt | Experimental | Single-stage Sv39 carries PBMT through both TLBs. NC and I/O mappings bypass the caches, and I/O fetch waits for older operations. The integrated Svpbmt build passes 800/803 ACT4 cases. See [Svpbmt validation](TEST_STATUS.md#experimental-svpbmt) |
| Sstc | Experimental | S-mode programs `stimecmp` directly, with STCE and TM gating. The legacy machine-managed timer path remains available when STCE is clear |
| Sscofpmf | Experimental | Programmable counters support host/guest mode filters, sticky overflow, `scountovf`, and M/S overflow interrupt delivery. See [host counter tests](TEST_STATUS.md#experimental-hardware-performance-counters) and [guest counter tests](TEST_STATUS.md#guest-performance-counters) |
| Sha (H, Ssstateen, Shcounterenw, Shvstvala, Shtvala, Shvstvecd, Shvsatpa, Shgatpa) | Partial | [Opt-in Bare-mode guest execution](TEST_STATUS.md#experimental-bare-mode-h), [VS-stage Sv39](TEST_STATUS.md#experimental-vs-stage-sv39-with-g-stage-bare) and [nested G-stage Sv39x4](TEST_STATUS.md#experimental-nested-vsg-stage-sv39x4) pass 10/10, 4/4 and 11/11 directed tests in Verilator, Spike and Sail. [Guest memory instructions and combined translation cache](TEST_STATUS.md#experimental-hlvhlvxhsv) and [state-enable CSRs](TEST_STATUS.md#experimental-sha-state-enable-csrs) are opt-in. Integrated Svinval and virtual Sstc pass 40/40 directed tests. The [upstream H ACT4 subset](TEST_STATUS.md#upstream-h-act4-probe) passes 25/25. Full Sha and FPGA H validation are not established |

The experimental [integrated scalar ACT4 configuration](TEST_STATUS.md#integrated-scalar-act4)
combines the existing scalar extensions in one simulator and passes 726/729.
The [RVA23 development slice](TEST_STATUS.md#rva23-development-slice) extends that configuration with the features above and passes 796/799. With Svpbmt, Sscofpmf/Zihpm and
Zicclsm added, the [experimental simulator passes 848/851](TEST_STATUS.md#experimental-hardware-performance-counters).
Those counts do not establish profile conformance.

The [separate ISA-discovery candidate](TEST_STATUS.md#opt-in-linux-isa-discovery-candidate)
ties selected architectural advertisement and Linux DT capabilities to
an explicit simulator configuration. It does not change the original
integration flags, default build or validated DE0-CV profile.

The post-MXR [qualification baseline](TEST_STATUS.md#privileged-113-delta-review)
records **3,223/3,224** pinned upstream ACT4 cases with none unrun on
the IRQ test build. The raw VS WFI failure remains recorded. The matching
normal and separately identified `-O3` builds both passed Linux/RVV, all
61 Supm userspace tests and the
[KVM guest BusyBox replay](TEST_STATUS.md#privileged-113-delta-review).
Separate [timing and memory-path checks](TEST_STATUS.md#candidate-vector-timing-and-memory-path-acceptance)
cover 22 vector geometries, guest RAM atomics and software-managed CPU/DMA
buffer handoff. The later [v0.1.0-rc.1 source release candidate](releases/v0.1.0-rc.1.md)
adds regular misaligned vector accesses to qualifying RAM. Its separate
final replay passed Linux/RVV, Supm, KVM guest BusyBox and the RAM aperture
sweep on the recorded builds. ACT4 again reports **3,223/3,224**, with the
known VS WFI failure. The candidate does not claim complete RVA23S64
conformance.


The RVA23S64 audit is separate from the physical DE0-CV Linux results. The
initial Zicond result is a simulator result. See
[the verification scope and reproduction commands](TEST_STATUS.md#rv64-act4-sail-and-spike).

## Board GPIO

The board-only `SVCPU_BOARD_GPIO=1` build exposes a small MMIO peripheral at
`0x40000000` through Linux UIO. Switch/key inputs use two-stage synchronization;
applications can temporarily replace the diagnostic LED display. Fault bits
remain visible. The simulator's debug/exit window is retained in generic builds.

Physical tests passed GPIO register read/write self-test, LED ownership switching,
Life GPIO-mode generation/checksum and restoration on exit. Initial switch/key
readings were zero. Manual input transitions and optical LED observation were
not performed; native tests cover pause/resume, button reset and signal cleanup.
See [GPIO API](../examples/boardctl/README.md).

## VGA application display

The board build enables `SVCPU_BOARD_VGA=1`: an 80 × 30 text screen with
640 × 480 active pixels, driven from CLOCK_50 with a 25 MHz pixel enable.
The CPU/timer/SDRAM remain at 20 MHz. Double-buffered text RAM and font ROM
use nine additional M10K blocks. UART remains the Linux console.

Physical tests passed `vgactl self-test`, demo command acknowledgement, Life
four-generation checksum `401a90e3423e2d3c`, LED ownership restoration and
continued benchmark/shell operation using `riscv_clocksource`. The acknowledged
page count advanced from 0 to 9 through these display tests. No monitor image
was observed; command acknowledgements do not prove optical output.
See [VGA details](../fpga/de0-cv/vga/README.md).

## microSD storage

`SVCPU_BOARD_SD=1` adds a mode-0, eight-bit, 400 kHz SPI host at `0x40000040`.
The board kernel includes MMC block, VFAT/exFAT/ext4 and partition support.
Physical validation covers an SDHC card, whole-device and partition sector
reads with consistent hashes, FAT32 read-only mount/list/unmount, and continued
GPIO/VGA, Life and normal-clock operation. Existing card data was preserved.
Only FAT32 was physically mounted; exFAT/ext4 are built but not card-tested.
A new 64 KiB patterned file passed create/fsync, unmount, read-only remount and
full byte verification (checksum `215916bff0e06476`). Existing files were not
overwritten and the card was left unmounted.

The board-only Linux source view adds a direct MMIO polling loop to the Altera
SPI driver for eight-bit standalone MMIO transfers. IRQ, wider-word and subdevice
paths retain upstream code. The first sector-check command took 85.279777 s
before and 5.679393 s after this change in the tested setup; buffering/read-ahead
are included, so these are not raw SPI bandwidth results. There is no FIFO or
DMA, and the storage path remains slow. Read-ahead can be disabled for small
inspections. See [SD support](../fpga/de0-cv/sd/README.md).

The root filesystem remains the RAM initramfs. SD boot and
power-cycle/power-loss durability have not been verified. `sdverify` also passes
host failure tests and a physical CPU/RAM-file check.

## Physical implementation

| Metric | Validated DE0-CV build |
|---|---:|
| Device | Cyclone V 5CEBA4F23C7N |
| ALMs | 17,269 / 18,480 (93%) |
| Registers | 13,928 |
| RAM blocks | 64 / 308 |
| RAM bits | 230,052 / 3,153,920 |
| Pins checked | 84 |
| CPU / SDRAM controller / timer clock | 20 MHz |
| Worst setup slack | +2.168 ns |
| Estimated average / peak interconnect usage | 47% / 67% |
| Timing checks | Setup/hold/recovery/removal pass at all four corners |

This is a passing 20 MHz implementation, not an Fmax measurement. Rebuilt
artifacts need their own signoff. The loader writes volatile SRAM/SDRAM and
verifies all image words before releasing the CPU.

## Architecture and software boundaries

The CPU implements an RV64IMAC Linux boot path with M/S/U privilege modes,
Sv39 address translation, eight PMP entries, ACLINT, a PLIC-compatible controller
and an NS16550-compatible UART. Userspace is statically linked for RV64IMAC/LP64.

The default and DE0-CV builds claim no F/D or vector support, and the project
claims no SMP/cache coherence, complete RVA23 certification, persistent root
filesystem or graphical board console. The opt-in scalar FP, vector and
hypervisor RTL is simulation-only (see the
[architecture diagram](images/architecture_simulation.svg)). It and the
experimental write-back cache support are outside the validated board profile.

The 100 Hz board profile works with `riscv_clocksource`. Tested 250 Hz
configurations still lost responsiveness; long-duration stability remains
unverified. Historical simulator CPI figures
cannot be applied to the board's smaller caches and disabled predictor.
See [test status](TEST_STATUS.md) and [Linux baseline](LINUX_BASELINE.md).
