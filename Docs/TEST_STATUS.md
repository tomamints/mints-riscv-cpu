# Test Status

This page distinguishes physical-board results, simulator results and historical
reference-model results. Documentation updates do not constitute a fresh run of
all regressions on the latest commit.

## Evidence summary

| Check | Recorded result | Scope / limitation |
|---|---|---|
| DE0-CV Linux 6.12 + BusyBox | Pass | Final 20 MHz board profile, 64 MiB SDRAM, normal `riscv_clocksource`, 100 Hz periodic ticks |
| MiNTs Life C application | Pass on board | Self-test, 1/100-generation benchmark checksums, four-generation UART demo, shell responsive after exit; native C also checked against independent Python model |
| Board GPIO / UIO | Pass for register access and application integration | Hardware ID, control readback, LED ownership, Life four-generation checksum and restoration; physical switch transitions/optical LED checks not performed |
| Physical UART interaction | Pass | Repeated commands at 115200 8N1, not just a shell banner |
| Board userspace checks | Pass | CPU loop, file create/read/remove, 1 MiB zero-data processing, sleep, response after 30 seconds idle |
| Board time progression | Short comparison passed | Linux 21.96 s vs host 21.92 s; not a precision calibration |
| VGA renderer / MMIO | Pass in simulation | All 307,200 visible pixels match a reference; sync, blanking, buffer ownership, reset and backpressure checked |
| VGA Linux clients | Pass for physical command/ack path | Self-test, demo, Life four-generation checksum, LED restoration and continued normal-clock operation; monitor image not observed |
| SD SPI / shared MMIO | Pass in simulation | All byte values, SDHC init/CMD17+CRC fixture, CS-high clocks, lanes, errors and reset; CPU board-path SD-SPI test passes |
| SD storage | Pass for physical FAT32 reads/new-file writes | SDHC recognition, whole/partition sector reads, mount/list/unmount; new 64 KiB file fsynced and verified after a read-only remount; power-cycle/loss durability untested |
| Board SPI polling optimization | Physical comparison | Initial sector-check command 85.279777 s → 5.679393 s; same content hash, includes kernel buffering/read-ahead |
| Private kernel-source view | Pass | Original sources preserved; repeatable private view and rejection of unexpected edits/context drift |
| File verifier | Host failure tests and physical RAM-file test pass | Independent pattern, overwrite/corruption/truncation/extra-data/symlink checks; 64 KiB file verified in RAM and on FAT32 after remount |
| Quartus implementation | Pass | 17,252 / 18,480 ALMs. At 20 MHz, all four corners pass setup/hold/recovery/removal with worst setup +3.898 ns and worst hold +0.107 ns. |
| JTAG image transfer | Pass | SD-enabled image's 608,569 words written and read back before CPU release |
| 64-bit timer probe | Pass on board | High bits, low-word rollover, monotonic reads and timer-compare expiry/clear |
| Verilator Linux autotest on M1 | Pass | `BUSYBOX-TEST-PASS` with the privilege/CSR and counter-forwarding fixes, using the legacy 32-byte-block RV64IMAC simulator and normal `riscv_clocksource`. The Linux test does not use injected interrupts. |
| [Linux RVV userspace](#experimental-linux-rvv-userspace) | Pass in Verilator and Spike | GCC-vectorized C, two-task timer preemption and Linux signal return on a single hart, with unchanged default and FPGA profiles |
| Historical Whisper lockstep | Pass | BusyBox autotest reached after over 61 million architectural comparisons; not rerun for final FPGA profile |
| RV64 riscv-tests | 110/111 | `rv64mi-p-breakpoint` remains the only failure in the six RV64 suites |
| Directed RV64 regression | 28/28 | Includes CSR aliasing and visibility, counter forwarding, trap return, physical access faults and frontend prediction recovery across executable mappings |
| RV64 ACT4 fixed-fixture replay | 356/359 | Same Zicond and external-interrupt ELFs on 32- and 64-byte blocks. 14 additional passes and no regressions against 342/359. All 35 interrupt cases pass. |
| RV64 ACT4 replay without external stimulus | 354/357 | Older, pre-Zicond fixture, 32-byte blocks. Same three PMP-boundary failures. |
| RV64 ACT4 integrated scalar | 726/729 | F/D/Zcd, B/Zcb, Zfhmin, Zfa, MOPs, and hints enabled together with 64-byte blocks. All 370 added case names pass. The same three PMP failures remain. |
| RV64 ACT4 Zicond | 2/2 | Newly generated, separate suite using Sail expectations for `czero.eqz` and `czero.nez` |
| Seeded Sail and Spike comparison | 106,505 retire events and 14,092 data accesses matched | Seed 12345, 50,000 generated operations. M-mode retire PC, GPR effects and aligned doubleword loads/stores. |
| JTAG mailbox / board-path simulation | Recorded passes | Request/acknowledgement, frozen snapshots, image verification/release and board self-test; configuration-specific |
| Delayed-memory `fence.i` regression | Recorded pass after store-drain fix | Directed posted-store/latency tests, distinct from ordinary zero/short-latency ISA tests |

Tested 250 Hz board configurations still showed loss of responsiveness. The
validated result is the 100 Hz profile, not a resolution of all 250 Hz cases.

The board passed continued-command testing on an initial candidate and again
with the final source-built kernel, ordinary boot arguments and canonical image
paths. No debug `initcall` prints or `clocksource=jiffies` override are required.

## Physical-board validation

Follow [the board guide](../fpga/de0-cv/soc/README.md). Expected behavior includes:

1. The loader verifies every image word before `CPU released`.
2. UART reaches a BusyBox shell and responds to `uname -a`.
3. `current_clocksource` reports `riscv_clocksource`.
4. Timer/serial interrupt counts increase; file and load commands complete.
5. Sleep and an idle interval do not prevent subsequent command responses.

The PMP locked-entry checkpoint (`2e24609`) passed a fresh 20 MHz DE0-CV
build and physical boot. JTAG read back all 608,569 image words before CPU
release. The Linux 6.12 BusyBox shell handled `uname -a`, reported the normal
`riscv_clocksource`, wrote/read/removed a temporary RAM file, and responded
after `sleep 1`. The directed PMP cases were rerun in Verilator, not as
bare-metal tests on the board. The VGA, GPIO and SD storage results above
are from earlier runs.

For automated UART tests, send one command at a time and pace the
characters if needed. A single unpaced long write caused an RX overrun
in an earlier check.

A 1 MiB transfer from `/dev/zero` to `/dev/null` is a load check, not a complete
SDRAM test. The standalone SDRAM test and JTAG loaded-word verification have
different coverage. The board tests do not validate all possible memory contents,
interrupt schedules or workloads.

## Simulator Linux test

```sh
bash tools/rebuild-linux.sh all
bash tools/run-linux.sh
```

Require `BUSYBOX-TEST-PASS` without `BUSYBOX-TEST-FAIL` or a kernel panic.
The simulator autotest and physical interactive shell use different profiles.

## ISA and directed tests

The RV64 RTL implements `mconfigptr` as read-only zero, denies lower-privilege
HPM reads when the corresponding counter enable is clear, and counts
read-only `minstret` accesses as retired instructions. The `senvcfg` CSR
implements the FIOM bit. In the write-through configuration used in these tests,
`FENCE` waits for outstanding data transactions to finish, including
buffered stores. `FENCE.I` also invalidates the instruction cache.

After preparing the Linux Docker build image:

```sh
bash tools/setup-riscv-tests.sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make test-rv64ui TEST_DIR=build/riscv-tests/isa TEST_OUT=build/test/isa
bash tools/test-fence-i-posted-store.sh
```

Run the directed RV64 CSR, compressed exception, trap-vector, and `FENCE.I`
checks in the same toolchain image.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make test-rv64-directed OBJ_DIR=build/rv64-directed/obj \
  TEST_BUILD_DIR=build/rv64-directed TEST_OUT=build/rv64-directed/results
```

The directed `fence.i` script uses a controlled memory-latency shim. It can also
exercise the SDRAM model path with `RAM_BACKEND=sdram_model`. These are separate
regressions, not prerequisites that the normal Linux rebuild automatically runs.

Native GPIO-client tests cover pause/resume, debounced reset, ID rejection and
SIGINT restoration using a file-backed register:

```sh
python3 tools/test-board-apps.py
```

Useful board-interface simulations:

```sh
bash tools/test-board-gpio.sh
bash tools/test-jtag-block-mailbox.sh
bash tools/test-de0cv-soc-sim.sh
bash tools/test-de0cv-uart.sh
bash tools/test-sdram-native16.sh
bash tools/test-sdram-bridge64.sh
```

## UVM Membus regression

The opt-in UVM harness runs the existing posted-store `fence.i` ELF on
`core_top`. It attaches passive probes to the CPU and RAM sides of the
RAM latency shim. The test does not change the CPU or drive either bus.

The monitor samples request acceptance (`valid && ready`) separately
from completion (`rvalid`). The scoreboard checks request address,
write data and byte enables across the shim, exactly-once response
accounting, and the return data of reads. The ELF must pass after its
completion word reaches RAM, and the existing independent trace checker
must confirm that all 16 slots refetch the updated instruction after
the corresponding write. A timeout is scoped to the sampled delay
profiles, not a general memory response bound.

```sh
bash tools/test-uvm-membus.sh
UVM_MEMBUS_SEED=42 bash tools/test-uvm-membus.sh seeded-hit
```

The default run passes both cache-hit and cache-miss fixtures under
fixed and seeded delays (seed 17). The additional seeded-miss (7)
and seeded-hit (42) runs also pass. Across the six runs, all 96 fence
slots pass and the scoreboard checks 2,208 completed transfers.
None of these runs hit a same-cycle CPU response and new acceptance;
the [shim unit test](../tools/test-membus-latency-shim.sh) separately
exercises that case.

Two negative controls omit one response or flip a read bit **in the
monitor only**. A third delays the response beyond the test watchdog.
All three produce their expected scoreboard error. Because UVM can
report a fatal with process exit zero, the runner checks the UVM
severity counts and the specific negative-control outcome.

The runner pins the UVM library revision and verifies the source
archive hash. It uses the existing Verilator 5.046 image and leaves
the default simulator, ACT4 and FPGA builds unchanged. Per-run logs,
versions, transaction counts, ELF/ROM hashes, and fence traces are kept
under `build/uvm-membus/run.*/`. This is a check of a single-hart
simulation RAM path, not validation of the FPGA SDRAM interface,
coherence, or all main-memory guarantees.

### LR/SC with RAM stalls and DMA

The same bench runs both RV64 doubleword and word LR/SC fixtures, with
fixed and seeded wait schedules. It covers constrained loops with no
DMA, with disjoint DMA traffic, and recovery after an overlapping DMA
write. All **12/12** cases pass and the independent trace checker
matches **260** successful SC instructions to real masked RAM writes.
The disjoint fixtures observe DMA writes while the loops run, including
**12** cycles in which CPU SC acceptance blocks a competing DMA request.
The overlap fixtures check that a completed DMA write defeats the
pending reservation, that the failed SC writes nothing, and that a
fresh LR/SC succeeds. They also check that a successful SC consumes
the reservation. Four additional cases per cache geometry place a DMA
write to the neighboring eight-byte beat in the same aligned 64 bytes
between LR and SC. The adjacent write completes without invalidating
the reservation, while the same-beat control still invalidates it.
These tests check the implemented reservation granularity for the
single-hart platform, not general LR/SC progress.

The baseline with base A and without Zawrs failed the overlapping
DMA check in both widths. Reservation invalidation now applies
independently of Zawrs. A waiting SC remains conditional until the
CPU hands it to MMIO, and DMA is excluded from the handoff cycle before
normal RAM arbitration takes over. The original UVM fence checks still
pass, as do the default directed tests (28/28), the five development
tests including Zawrs, and the unchanged upstream PMA ACT4 corpus (8/8).

```sh
bash tools/test-uvm-membus.sh lrsc
```

The result covers the sampled single-hart RAM and DMA schedules. It
does not demonstrate general multicore or platform-wide progress. The
[RISC-V Zalrsc specification](https://docs.riscv.org/reference/isa/v20250508/unpriv/a-st-ext.html#_eventual_success_of_store_conditional_instructions)
distinguishes constrained-loop progress from interference with the
reservation. No new FPGA fit or board test was run.

### Aligned fetch and AMO with an independent DMA agent

The PMA fixtures exercise aligned 16-bit and 32-bit instruction
fetches from the simulation RAM path during an actual DMA copy.
The checker matches all 64 writes against the replacement image and
checks the affected RAM read responses and retired instructions
independently. Each encoding changes in both halves. Some instructions
actually retire during the copy; the final synchronized sweep sees
the replacement everywhere. The test does not require two separate
instructions to change together or establish instruction-cache coherence.

The same harness checks all nine Zaamo operations at each of 32 and
64 bits, including signed/unsigned comparisons and preservation of the
other 32-bit lane. An additional case issues 64 AMOADD.D operations
against a competing 64-word DMA copy. Each word must have exactly two
completed RAM writes in a legal serial order, and the AMO must return
the old value for that order. Both orders occur across the schedules.

Before the fix, two seeded runs showed a DMA write completing between
the AMO's read and its update, losing the DMA value. The shared RAM
arbiter now defers a new DMA **write to the same beat** until the AMO
completes; an already accepted DMA access finishes before the AMO
read. Disjoint DMA traffic and DMA reads do not gain this interlock.
The old failing trace is rejected by the independent checker.

```sh
bash tools/test-uvm-membus.sh pma
UVM_MEMBUS_BLOCK_BYTES=64 bash tools/test-uvm-membus.sh all
```

With both 32- and 64-byte blocks, all **12/12** PMA runs per
geometry pass along with **16/16** LR/SC runs, four fence runs and
three negative controls per geometry. The fetch cases each observe
10–16 target retirements during the copy. An altered fetch trace with
portions from different encodings is
rejected. This adds contended, single-hart evidence beyond the
[ACT4 PMA subset](#main-memory-and-trap-value-audit).
It does not prove all Ziccif, Ziccrse, Ziccamoa or Za64rs requirements,
coherence between harts, or the FPGA SDRAM path.

## Experimental scalar FP

Build and test the development-only state and data-transfer slice in Verilator:

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make test-rv64-fp-state EXPERIMENTAL_FP_STATE=1 OBJ_DIR=build/rv64-fp/obj \
  TEST_BUILD_DIR=build/rv64-fp TEST_OUT=build/rv64-fp/results
```

The opt-in build implements `mstatus/sstatus.FS`, the `SD` summary, the
`fcsr`/`frm`/`fflags` views of one register, and 32 64-bit FP registers.
It supports the four scalar `FMV` bit moves, `FLW`, `FLD`, `FSW`, and
`FSD`, and the four Zcd compressed doubleword transfers. It does not
enable the F/D bits in `misa`. The default configuration
keeps FP state inaccessible and traps on the added encodings.

Seven RV64 directed cases pass on the opt-in state build. They check transfer
width, NaN boxing, status and flag aliases, M/S access, `FS=Off`, and
PMP-denied loads/stores without changing the destination register or memory.
The Zcd case checks all four encodings, `f0` as a stack-load destination,
and preservation of the original 16-bit encoding in `mtval` on an
`FS=Off` trap. The six cases that do not depend on the deliberately incomplete FP
configuration also passed as identical ELFs on Spike. The default FP-disabled
guard passed separately, with no new failures in the ACT4 baseline.

A second opt-in, `EXPERIMENTAL_FP_ARITH=1`, enables `FADD`, `FSUB`, `FMUL`,
`FMADD`, `FMSUB`, `FNMSUB`, `FNMADD`, `FDIV`, and `FSQRT` in both precisions.
It also enables the non-rounding `FSGNJ*`, `FMIN/FMAX`, `FEQ/FLT/FLE`,
and `FCLASS` instructions, plus all 18 base RV64 F/D `FCVT` encodings.
`FCVT` covers S/D and signed/unsigned W/L integer types in both directions,
as well as widening S to D and narrowing D to S.
The arithmetic and conversion units use the RISC-V specialization of
[Berkeley HardFloat Release 1](https://www.jhauser.us/arithmetic/HardFloat.html).
The setup script verifies the upstream archive by SHA-256 and retains its
license under `build/external/HardFloat-1`. The script also creates a build
copy of the div/sqrt module without its redundant ANSI output redeclaration
for Verilator. The original archive and extracted source are unchanged.
The simulator does not compile HardFloat unless arithmetic is enabled.

```sh
bash tools/setup-hardfloat.sh
# Place a Linux Spike binary compatible with the container at this path.
docker run --rm --init -v "$PWD:/repo" -w /repo -e SPIKE_BIN=build/reference/spike \
  mints-linux-verilator:5.046 bash tools/test-rv64-fp-arith.sh
```

The test compares the same ELF in Verilator and Spike
[`982f078`](https://github.com/riscv-software-src/riscv-isa-sim/commit/982f078e65ab52d5d9a91248c2178f5399df7783).
Seed 20261128 matched 28,521 result/flag pairs over 114,033 retired events,
including 13,020 conversions.
The workload uses all five rounding modes both statically and via `frm`
and exercises signed zeros, subnormals, infinities, overflow, NaNs, incorrect
NaN boxing, and dependent instructions. Reading results back as 64-bit
integers checks the full register bits, including the single-precision box.
Conversion cases cover the boundaries of W/WU/L/LU, NaN and infinity clipping,
and ties, subnormal rounding and overflow when narrowing to binary32.
Eleven directed tests also check trap behavior, sticky flags, and the
load–arithmetic–store path. For `(1 + 2^-23)(1 - 2^-23) - 1` in single
precision, the directed test checks that separate multiply/add gives
zero with an accrued inexact flag, while the fused instruction gives
`-2^-46` exactly. It also checks the third FPR operand and the invalid
flag for infinity times zero with a quiet NaN addend. The non-rounding
case checks that a comparison can set `fflags.NV` even when its integer
destination is `x0`, and that classification does not set flags. The
iterative case checks a dependent divide/sqrt pair, accumulated DZ/NX,
and that a trapped divide leaves its destination and flags unchanged.
The conversion case checks unsigned word sign extension, both register-file
dependencies, and suppression of integer writeback on a trap.
The Spike comparison and all eleven directed tests also pass with the
RAM latency shim (seed 47, 8–48 added response cycles).

The state and arithmetic test builds above do not set `misa.F/D` by
default. Neither the Spike comparison nor directed cases establish F/D
conformance, Linux LP64D, or timing and operation on the FPGA.

### Experimental RV64GC ACT4

`EXPERIMENTAL_RV64GC=1` enables the scalar FP datapath and advertises fixed
F/D bits in `misa` in a separate simulator build. Software still needs to
enable `mstatus.FS` before executing FP instructions or accessing FP CSRs.
The default RV64IMAC simulator and the DE0-CV profile are unchanged.

```sh
ACT4_PROFILE=rv64gc bash tools/run-act4.sh
```

The wrapper verifies and prepares HardFloat, then generates and runs the
upstream F, D and Zcd tests with a matching UDB and Sail configuration. It
keeps the complete failure list and per-suite counts in `report.txt` under
the printed run directory. To rerun the same verified ELFs, use
`bash tools/run-act4.sh --replay <run-dir>`. Replay inherits the profile
recorded in the fixture and rejects a conflicting override.

With upstream riscv-arch-test `98a1ec7` and Sail 0.16, the selected suites
pass 204/204 in Verilator 5.046. A separate replay also passed 204/204
with identical ELF hashes and outcomes. The RV64GC build passes all eleven FP
directed cases, including checking that software cannot clear the fixed
F/D discovery bits. The same 357-test RV64IMAC fixture still passes the
same 296 cases, with no changed outcomes.

| ACT4 suite | Passed / selected |
| --- | ---: |
| F | 84 / 84 |
| D | 116 / 116 |
| Zcd | 4 / 4 |

These results are specific to the selected bare-metal suites and simulator
profile. They do not by themselves establish Linux FP context switching,
FPGA operation, or RVA23 compliance.

### Linux LP64D context switching

```sh
bash tools/test-linux-lp64d.sh
```

This builds an isolated RV64GC simulator by default, along with
OpenSBI v1.3.1, Linux 6.12 with `CONFIG_FPU=y`, a simulator-only F/D
device tree, and a static LP64D
`/init` without a libc dependency. The init checks that Linux exposes F/D
in `AT_HWCAP` and exercises the LP64D calling convention with an actual
double-precision call across C and assembly.

Two Linux processes run on the same simulated hart. A pair of pipes forces
each process to let the other write a different FP context before reading
its own context again. The assembly does not reload the test registers
between the pipe handoff and the snapshot. Both processes check all 32
registers and `fcsr` after each of 64 handoffs. The runner checks for
both `LP64D-ABI-PASS` and `LP64D-CONTEXT-PASS` before accepting
`LP64D-TEST-PASS`. The current fixture seeds the even registers with
`FLD` and the odd registers with `FLW`. The full-width snapshot
checks that each binary32 value retains its NaN box while the
binary64 registers and `fcsr` retain their independent values. The
runner for rebuilt images also requires `LP64D-MIXED-PASS`.

To use an existing discovery executable without recompiling it, set
`LP64D_SIM` to its path relative to the checkout and allow a longer
simulation budget. The runner verifies the executable and boot/RAM
image SHA-256 before and after the run.

```sh
LP64D_SIM=build/discovery/obj/sim LP64D_TIMEOUT=2700 bash tools/test-linux-lp64d.sh
```

The UART log, kernel config and ELF metadata are saved under
`build/linux-lp64d/run.*`. The default RV64IMAC and DE0-CV artifacts are not modified.

The original all-64-bit register fixture passed on an Apple M1 Pro in
Verilator 5.046 with Linux's
`riscv_clocksource` and the simulator's periodic 250 Hz kernel tick. The run
checked 4,096 register values and 128 `fcsr` snapshots after handoffs. A
full simulated kernel boot can take more than ten minutes. A fresh
replay of the original RV64GC Linux image on the frozen discovery
candidate also reached all three required LP64D markers. The rebuilt
mixed-width fixture on that same executable reached all four markers,
checking **2,048** full-width snapshots of NaN-boxed FP32 registers,
**2,048** FP64 snapshots and **128** `fcsr` values. The boot ROM and RAM
image hashes were verified independently after the UART test. This is a
single-hart Linux and ABI test, not an FPGA or full F/D conformance claim.

### Experimental Zfhmin

The Zfhmin simulator can load and store binary16 values and convert them
directly to and from binary32 or binary64. Ordinary computation still uses
F/D. This does not enable full Zfh, including native half-precision addition.

```sh
ACT4_PROFILE=rv64zfhmin bash tools/run-act4.sh
```

After running the ACT4 wrapper, the directed tests can be reproduced in the
`mints-linux-verilator:5.046` environment with separate simulator outputs.

```sh
make EXPERIMENTAL_RV64GC=1 OBJ_DIR=build/rv64gc-obj test-rv64-zfhmin
make EXPERIMENTAL_ZFHMIN=1 OBJ_DIR=build/rv64zfhmin-obj test-rv64-zfhmin
```

The RV64GC-only run verifies that `flh` raises an illegal-instruction
exception. With Zfhmin enabled, the same application payload that failed on
RV64GC reads two half values, adds them in single precision, and writes
binary16 `0x4380` (3.75) without changing the other bytes. The directed test
also checks raw NaN payload transfer, NaN boxing, rounding and exception
flags, and a direct binary64-to-binary16 conversion that would give a
different result if rounded through binary32.

The 14 selected ACT4 cases all passed in Verilator 5.046, and the directed
test also passed in Spike. With Zfhmin and B/Zcb enabled together, the same
204 F/D/Zcd ACT4 payloads all still passed, as did the FP and B/Zcb directed
tests. Full Zfh remains disabled and still traps on `fadd.h`. The default
CPU and DE0-CV profile are unchanged. Linux feature
discovery and FPGA synthesis for Zfhmin were not tested.

## Experimental bit manipulation and Zcb

`EXPERIMENTAL_BITMANIP=1` adds RV64 B (Zba, Zbb and Zbs) and Zcb in
Verilator. Zcb expands into existing integer, multiplier and load/store
operations. Only the opt-in build sets `misa.B`, and the bit is read-only
in that build. The default simulator does not expose the new instructions.

Run the following in the `mints-linux-verilator:5.046` environment. Use
different object directories to avoid reusing a simulator built with the other
feature setting.

```sh
ACT4_PROFILE=rv64b bash tools/run-act4.sh
make EXPERIMENTAL_BITMANIP=1 OBJ_DIR=build/rv64b-obj test-rv64-bitmanip
make OBJ_DIR=build/rv64imac-obj test-rv64-bitmanip
```

| ACT4 suite | Passed / selected |
| --- | ---: |
| Zba | 8/8 |
| Zbb | 24/24 |
| Zbs | 8/8 |
| Zcb | 12/12 |

The directed test checks RV64 width and sign-extension rules, compressed
subword accesses, and rejection of neighboring encodings. It also passed
with seeded RAM response delays of 8–48 extra cycles (seed 47).
The default-build test checks that B and Zcb instructions trap when disabled.
With both experimental flags enabled, the B/Zcb directed test and all 11 FP
directed tests also passed in the same simulator build. Replaying the 52
B/Zcb ELFs reproduced all results. On the same 357-ELF default ACT4 fixture,
296 passed before and after the change, with no newly failing case. These are
simulation results and do not establish runtime speed, FPGA timing, or full
RVA23 conformance.

## Additional scalar instructions and hints

The RV64 F/D build previously trapped on the Zfa immediate-load instruction.
With `EXPERIMENTAL_ZFA=1`, `fli.s` loads 0.625 into an FP register without
a memory read or an integer-register staging instruction. The same test
payload then shows that `fround.s` produces the FP value 1.0 without setting
NX, whereas `froundnx.s` produces 1.0 and sets NX. The directed checks also
cover quiet NaN comparison, NaN propagation in min/max, and modular
double-to-word conversion instead of saturation. Full Zfh, Q, and their
corresponding Zfa forms are not enabled. For the C function
`float constant(void) { return 0.625f; }`, GCC 13.2 did not select
`fli.s` at `-O2`. GCC 16.1 and Clang 18.1.3 did with the Zfa target.
The GCC 16.1 binaries also ran in Verilator and returned the same value.
The retired function body including return shrank from three to two
instructions, and its one data read was eliminated.

With `EXPERIMENTAL_MOP=1`, `mop.r.*` and `mop.rr.*` write zero instead
of trapping. Previously the compressed encoding `c.mop.1` was expanded
as a zero-immediate LUI and could overwrite `ra`. The same payload now
verifies that `c.mop.1` leaves `ra` intact and neighboring reserved
encodings still trap. Without the option, C.MOP encodings also trap.

The locality and prefetch HINTs already executed without software-visible
side effects. The `pause` encoding already retired as a FENCE hint.
Verification of these existing encodings does not show cache-prefetch,
locality-policy, or energy improvements.

```sh
ACT4_PROFILE=rv64zfa bash tools/run-act4.sh
ACT4_PROFILE=rv64mop bash tools/run-act4.sh
```

| ACT4 suite | Passed / selected |
| --- | ---: |
| Zfa | 26/26 |
| Zimop | 40/40 |
| Zcmop | 8/8 |
| Zihintntl | 8/8 |
| Zihintpause | 1/1 |
| Zicbop | 3/3 |

After preparing HardFloat with the Zfa ACT4 wrapper, run the directed tests
inside the Verilator image to check enabled and disabled behavior.

```sh
make EXPERIMENTAL_ZFA=1 EXPERIMENTAL_MOP=1 OBJ_DIR=build/rv64-scalar-obj test-rv64-scalar-extensions
make OBJ_DIR=build/rv64-baseline-obj test-rv64-scalar-extensions
```

At the scalar-extension checkpoint, the default configuration retained
the same 296 passing tests on the 357-ELF ACT4 fixture. See the
[fetch-fault recovery regression](#fetch-fault-recovery) for the subsequent
improvement. No FPGA run is recorded.

## Configurable cache block size

`CACHE_BLOCK_BYTES=64` changes both caches to naturally aligned 64-byte
blocks in Verilator. The default simulator and DE0-CV profile still use
32-byte blocks. With unchanged line counts the cache capacity doubles,
and a complete cold fill fetches eight 64-bit beats instead of four.

```sh
bash tools/test-cache-block-size.sh
make CACHE_BLOCK_BYTES=64 OBJ_DIR=build/cache64-obj test-rv64-directed
```

Both cache RAM styles passed the unit tests at both sizes. The I-cache
tests verify that all words hit after a fill and that the next aligned
block needs its own fill. They also offer a new fetch while an accepted,
cancelled backing read is pending, and verify that the late response is
not delivered as the new response. The D-cache tests check the requested word first,
wraparound at the block boundary, hits on the other seven words in the
64-byte configuration, and a 20,000-operation checked workload in each
write-through RAM style. Both styles produced identical architectural
D-cache traces for each size. All 13 RV64 directed cases also passed with
64-byte blocks. The combined experimental build with 64-byte blocks also
retained 204/204 on the F/D/Zcd fixture. This establishes tested cache
geometry, not support for the separate Zicbom and Zicboz instructions.

### DE0-CV 64-byte-block fit

Quartus Prime Lite 20.1 on an Apple M1 Pro fitted the optional
64-byte-block DE0-CV configuration at 20 MHz. Sixteen lines per cache
keep the I-cache and D-cache at 1 KiB each. The synthesis report places
all eight data banks of each cache in M10K blocks. The fit used
**17,745/18,480 ALMs (96%)**, 78 RAM blocks and 84 pins. Quartus estimated
48% average and 73% peak interconnect usage.

Across the four analyzed timing corners, the minimum setup, hold,
recovery and removal slacks were **+1.830 ns**, **+0.125 ns**,
**+4.965 ns** and **+0.371 ns**, respectively. The 84 board-pin checks
passed and there were no ignored assignments. This was a fit and timing
run, not physical programming or a board Linux boot. It did not enable
the experimental HPM, vector configuration or cross-page options.
The default DE0-CV profile remains at 32-byte blocks.

```sh
SOC_CACHE_BLOCK_BYTES=64 SOC_CACHE_LINES=16 STAGE=fit \
  SOC_BUILD_DIR=build/fpga/de0cv-soc-64b bash tools/build-de0cv-soc.sh
```

### Fetch-fault recovery

The upstream `PMP_Sm_cfg_A_tor_zero-00` ELF initially stalled with 32-byte
blocks but completed with 64-byte blocks. Both configurations detected
the instruction access fault, and the architectural retire traces matched
through the branch that led to it. The 32-byte trace showed a younger
fetch entering the I-cache before the core redirected to the handler.
The pending uncached request did not receive a response, preventing
the I-cache from accepting the handler fetch. The 64-byte timing kept
that request from being accepted in this run. Block size did not change
the PMP permission decision.

After queuing an instruction fetch fault, the fetcher now waits for the
core's redirect instead of issuing more requests. The fault still reaches
the existing exception machinery. No PMP permission or cache-line access
rules were changed. The identical ACT4 ELF now completes in both profiles.
On the full, unchanged 357-ELF fixture this was the only changed outcome
from the 296-pass checkpoint. Existing ACT4 failures remain. The fix
has not been verified on FPGA.

The fetcher also rejects physical instruction targets outside the ROM and
decoded RAM before issuing a cache request. Previously, a fetch to an
unmapped target could wait indefinitely for a response. The directed tests
check trap cause, exception PC, fault address, and recovery in bare mode
and for a 32-bit instruction crossing a Sv39 page boundary. On the same
ACT4 fixture, six exception payloads reached their trap handlers after
an unmapped instruction fetch, but initially stopped later at an unmapped
data load.

The data unit now checks the interconnect's physical map before issuing
loads, stores, and atomics, including the second beat of a split store. An
unmapped target raises the corresponding load or store/AMO access fault.
Sv39 page-table walks also reject unmapped or MMIO PTE locations with the
access-fault cause of the originating instruction. The directed suite
checks cause, fault address, and trap recovery in bare mode, through a leaf
PTE, and when the page table itself is inaccessible. On the bounded 64 MiB
SDRAM simulation, both an aligned store past the end and a split store
crossing the end trap, and the last RAM word retains its previous contents.

A scalar misaligned access to an unmapped target now reports an access fault
rather than a misalignment fault. Misaligned LR reports the load exception,
while SC and AMO report the store/AMO exception. Together these changes raise
the fixed-fixture result from 301/357 to 320/357, including all nine
Exceptions and all 51 Sv payloads. This does not add an error response for
arbitrary bus masters or failures inside a mapped peripheral.

```sh
CACHE_BLOCK_BYTES=32 bash tools/run-act4.sh --replay <fixture-run-dir>
CACHE_BLOCK_BYTES=64 bash tools/run-act4.sh --replay <fixture-run-dir>
```

### Cache block benchmark

```sh
BENCHMARK_MODE=cache-block bash tools/run-rv64-benchmarks.sh
```

The runner builds each pinned riscv-tests workload once and executes the
same ELF and boot ROM at 32 B × 128 lines, 64 B × 64 lines, and
64 B × 128 lines. This separates changing block size at the same 4 KiB
capacity per cache from keeping line count fixed and doubling capacity.
All other simulator knobs are held fixed. The RAM shim runs with either
0 or 12 extra response cycles and no randomized ready gaps or refresh
stalls. Two repetitions must agree exactly, and all six configurations
must retire the same number of instructions within each workload's
benchmark interval.

| Workload | 32 → 64 B CPI, 0 added cycles | 32 → 64 B CPI, 12 added cycles |
| --- | ---: | ---: |
| median | 1.902 → 1.953 | 2.575 → 2.571 |
| multiply | 1.215 → 1.215 | 1.264 → 1.259 |
| vvadd | 2.226 → 2.242 | 4.786 → 4.358 |

These results hold capacity constant at 4 KiB per cache. The two 64-byte
geometries also produced identical measurements on these three workloads.
CPI is measured between the retired markers. Hit rates, backing requests,
and wait counters in `cache-block.json` cover the whole test, including
preparation. For example, with 12 added cycles, `vvadd` took 8.9% fewer
benchmark cycles while the D-cache load hit rate over the whole program
rose from 43.76% to 46.84% and D-cache fill response waiting increased
from 43,357 to 81,787 cycles. The fill counter includes background
traffic and must not be read as cycles during which the CPU could not
retire. These measurements do not determine FPGA resource use, clock
frequency, or power.

To compare a range of fixed byte capacities at more latencies, use the
sweep. The defaults cover 1, 2, 4, 8, and 16 KiB for each cache, both
block sizes, and 0, 12, 24, and 48 added response cycles. The selected
points are recorded in `cache-plan.tsv`. The result remains a comparison
of the legacy simulator with a controlled added delay, not an SDRAM timing
model. The recorded sweep covered 120 workload/configuration points
with two identical repetitions per point. At +24 cycles, the 64-byte
`vvadd` run took 10.9% fewer cycles at 1 KiB and 11.6% fewer at 2–16 KiB
than the 32-byte run at the same capacity. The direction and magnitude
are workload- and latency-dependent.

```sh
BENCHMARK_MODE=cache-sweep bash tools/run-rv64-benchmarks.sh
# Optional: estimate the same demand-load stream at other associativities.
python3 tools/estimate-cache-ways.py build/benchmarks/run.ABC123
```

The associativity estimate replays cacheable retired loads from the
4-KiB/32-byte run, warms the tag model before the benchmark start, and
compares 1-, 2-, and 4-way LRU. It ignores speculation, refill overlap
and cycle timing. It does not estimate RTL CPI or FPGA cost.

For synthesis estimates on equal-capacity DE0-CV builds, keep the
previously programmed profile untouched and use dedicated output
directories.

```sh
STAGE=map SOC_BUILD_DIR=build/fpga/cache-geometry-b32-l32 \
  SOC_CACHE_BLOCK_BYTES=32 SOC_CACHE_LINES=32 bash tools/build-de0cv-soc.sh
STAGE=map SOC_BUILD_DIR=build/fpga/cache-geometry-b64-l16 \
  SOC_CACHE_BLOCK_BYTES=64 SOC_CACHE_LINES=16 bash tools/build-de0cv-soc.sh
```

Both 1-KiB-per-cache builds passed Quartus 20.1 Analysis & Synthesis.
The estimate was 16,485 ALMs for 32-byte blocks and 16,808 for 64-byte
blocks, with 230,052 total block-memory bits in both. These are
pre-Fitter estimates. The runs did not program a board, establish the
physical M10K count, or determine post-route timing.

## Integrated scalar ACT4

The experimental `rv64scalar` simulator enables F/D/Zcd, B/Zcb, Zfhmin,
Zfa, Zimop/Zcmop, Zihintpause/Zihintntl, and Zicbop together with
64-byte cache blocks. Its Sail model and Verilator build use the same
configuration. The default simulator and FPGA profiles are unchanged.

```sh
ACT4_PROFILE=rv64scalar ACT4_EXT_IRQ=1 bash tools/run-act4.sh
```

With the pinned riscv-arch-test checkout and Sail 0.16, the combined
fixture passes 726 of 729 payloads. All 370 case names added to the
359-case base fixture pass. All shared case names keep their outcomes,
although the payloads are regenerated for the larger ISA configuration.
The three PMP boundary tests are left unchanged and still fail. This is
an integration checkpoint, not evidence of RVA23S64 conformance.

## RV64 ACT4, Sail and Spike

The runner uses upstream riscv-arch-test commit
`98a1ec7b0ae0373e25b015cb0f4bf8b0dd5f9924` and Sail 0.16 to generate
self-checking ELFs for the RV64IMAC simulator. The configuration covers M/S/U
mode and Sv39. The baseline harness can stimulate software and timer
interrupts. External interrupt stimulus is available in a separate opt-in
simulator fixture and is not part of the FPGA configuration.
[riscv-arch-test](https://github.com/riscv/riscv-arch-test)

The tested unprivileged suite passes all 132 cases, including
`M-remw-00`. The eight inactive PMP entries (8–15) read as zero and
ignore writes through their address CSRs and `pmpcfg2`. This does not add
protection regions. Locked entries prevent configuration and address writes
until reset, including the preceding address for a locked TOR entry. Their
permissions also apply in M-mode. The region decoder implements NA4 for
naturally aligned four-byte regions. Previously the config field accepted
NA4, but the range decoder treated it as inactive. Four previously failing
NA4 payloads now pass and the PMP suite improves from 73/80 to 77/80.
The remaining three PMP failures exercise misaligned instruction fetches
at region boundaries (NA4, NAPOT and TOR). This does not establish full
PMP conformance.

`bash tools/test-pmp-prefix.sh` checks both comparator implementations
(146,132 vectors each), including NA4 priority, lower-privilege permissions,
machine-mode locking, and partial matches at either end of the region.
The NA4 change was tested in Verilator, not on physical hardware.

```sh
bash tools/run-act4.sh
```

To generate the separate external-interrupt fixture with Sail:

```sh
ACT4_EXT_IRQ=1 ACT4_SUITES=InterruptsS,InterruptsSm bash tools/run-act4.sh
```

Replay reads the stimulus option from the original fixture. The simulator
uses accepted MMIO writes to assert or clear machine and supervisor
external interrupt inputs, without replacing PLIC interrupt outputs.
The SEIP regression uses the ordinary UART-to-PLIC path. It checks that
`mip.SEIP` combines the external line with the software pending bit on
reads, that CSR read-modify-write updates only the software bit, and that
`sip.SEIP` remains read-only.

On the same 359-ELF fixture, the `sie`/delegated-`mie` alias brings the
interrupt suite to 35/35. Clearing MPRV on an xRET to lower privilege fixes
the trap-return case. The remaining CSR and counter fixes make `sip.STIP`
read-only, limit `medeleg` to implemented causes, hide MPRV from `sstatus`,
expose `menvcfg.FIOM`, and make a MEM-stage `instret`/`minstret` access
see the older instruction retiring in WB on the same edge. The default
write-through configuration already orders FENCE and atomics conservatively
across both memory and I/O.

### PMP boundary results and disposition

The three existing ACT4 failures are bare-mode, halfword-aligned
32-bit instructions that straddle PMP regions configured as NA4, NAPOT
or TOR. They are the same three failures in the 77/80 PMP baseline
and the later expanded 92/95 scalar fixture. The
[current fetch RTL](../src/inst_fetcher.sv)
checks the complete instruction in the Bare path. The
[PMP comparator](../src/pmp_checker.sv) rejects a first matching entry
that covers only part of that access. Sail 0.16 checks the two 16-bit
instruction parcels separately.

The privileged ISA requires each individual access to be fully covered by
its first matching entry and allows, but does not mandate, decomposition
of misaligned instruction fetches. The result here is a permitted
difference in access grouping. No RTL change is required to match these
three fixtures. They remain failures in the unmodified Sail-based ACT4
results. This finding does not waive any PMP permission or address
checks, establish full PMP conformance, or cover the separate Ziccif
guarantee for naturally aligned fetches.
[RISC-V Privileged ISA 1.13, PMP matching](https://docs.riscv.org/reference/isa/v20250508/priv/machine.html#_priority_and_matching_logic)
· [Sail 0.16 instruction fetch](https://github.com/riscv/sail-riscv/blob/0.16/doc/ReadingGuide.md)
· [RVA23 v1.0, Ziccif](https://docs.riscv.org/reference/rva23/v1.0/rva23-profiles.html#_rva23u64_mandatory_extensions)

Set `ACT4_SUITES=Exceptions` to select just the exception suite. The generated
configuration, ELF hashes, and individual results are kept under
`build/act4/run.*/`. The runner reports reference generation and MiNTs
simulation exit codes independently.

`ACT4_SUITES=Zicond bash tools/run-act4.sh` generates the two RV64 Zicond
tests with the extension enabled in both UDB and Sail. The Zicond-capable
RTL also passed the directed checks for a condition that is nonzero only
above bit 31, back-to-back forwarding, and rejection of an OP-32 encoding.
The pre-Zicond fixture is reported separately so that changes in the
generated test set do not appear as changes in RTL pass rate. No FPGA
rebuild or physical Zicond test is recorded for this revision.

Use `python3 tools/act4/compare.py triage <run-dir>` to separate a
self-check failure from a test that left no output or whose log was
missing. These labels identify where to start looking and do not imply
architectural root causes.

To test a new RTL revision against the exact same ACT4 payloads, replay the
existing run and compare its results with the new run:

```sh
bash tools/run-act4.sh --replay build/act4/run.BASELINE
python3 tools/act4/compare.py compare build/act4/run.BASELINE build/act4/run.CANDIDATE
```

Replay verifies the recorded ELF hashes, copies the fixture to a new run
directory, and rebuilds the simulator from the current checkout. The original
run is not modified. Use the output directory printed by the replay command as
the candidate. The test runner exits nonzero when any test fails, including
known failures. The comparison separately reports new passes and regressions
for identical inputs. It exits 1 for a newly failing case and 2 if the runs
cannot be compared, such as when a result is missing or an ELF hash differs.
Keep the initial fixture and its outputs outside Git.

The `a0588a9` RTL was replayed on the existing 357-ELF fixture and reproduced
296 passes, including 132/132 unprivileged and 72/80 PMP. Relative to the
older 225-pass run on that same fixture, 71 cases gained a pass and none
lost one. This is not an architectural certification result.

For a short seeded M-mode comparison, replace the example path with the ACT4
output directory printed by the runner.

```sh
bash tools/test-rv64-differential.sh build/act4/run.ABC123
```

This checks ordered retire PCs, privilege tags, integer register writeback, and
the address and value of aligned 64-bit data accesses. The workload exercises
arithmetic (including zero-divisor word operations), compressed instructions,
branches, CSR readback and M-mode exception handling. It does not separately
compare all CSR writes or inject interrupts.

The optional second argument selects the seed. `RV64_DIFF_COUNT` sets the
number of generated operations (default 128, maximum 50,000). To compare
against Spike as well, set `SPIKE_BIN` to a Linux Spike executable compatible
with the Verilator container's architecture. The recorded three-way comparison
used [Spike at `982f078`](https://github.com/riscv-software-src/riscv-isa-sim/commit/982f078e65ab52d5d9a91248c2178f5399df7783).

```sh
SPIKE_BIN=/path/to/linux/spike RV64_DIFF_COUNT=50000 \
  bash tools/test-rv64-differential.sh build/act4/run.ABC123 12345
```

The assembly, ELF, Sail configuration, tool identifiers and traces are kept
under `build/act4/differential.*/`.
GitHub Actions runs the directed RV64 tests on changes to `main` and on pull
requests. ACT4 and the reference comparisons are run separately.

## RVA23 development slice

These opt-in RV64 simulator features are independent of the DE0-CV profile.
They do not add ISA claims to the default device tree.

| Feature | Checked behavior |
| --- | --- |
| Zicboz | Zero the containing cache block even with an unaligned operand. Preserve neighboring data and report store exceptions on denied accesses. The full block passes PMP before any write and is then written as 64-bit stores, not as an atomic block transaction. |
| Zicbom | In the write-through D-cache, drain posted writes before acknowledging clean, flush or invalidate. Flush and invalidate discard the addressed cached line. A RAM-to-RAM DMA test checks that stores reach RAM and that a CPU load after invalidation sees the new RAM value. |
| Sstc | S-mode can program a delegated timer interrupt through `stimecmp` rather than an M-mode call. Tests cover STCE and TM controls, legacy software-managed STIP, and compare-driven interrupt delivery and clearing. |
| Svinval | SINVAL.VMA uses a full, ordered local invalidation. The two ordering instructions do not trap in S-mode just because TVM is set. No batching speedup or guest instruction support is claimed. |
| Svnapot | Sv39 accepts the 64 KiB NAPOT leaf encoding and substitutes the page number for the requested 4 KiB slice. Other NAPOT leaf encodings fault. A [separate test](#svnapot-contiguous-range-and-remap) exercises all 16 slices in HS, VS and G-stage translation. No reduction in TLB entry use is claimed. |
| Zawrs | A live LR reservation can stall execution. Directed checks cover no-reservation completion, the short timeout, masked wakeup and enabled timer interrupt delivery, DMA writing the reserved word, and the TW trap in U-mode. This does not establish Za64rs or general multicore LR/SC progress. |
| Ssnpm (without H) | U-mode data addresses support both 7- and 16-bit pointer masking. The directed test covers Bare, Sv39 sign extension, MPRV and MXR. The Linux userspace interface is tested separately with the [Supm fixture](#experimental-linux-supm-userspace). |

The [pinned ACT4 checkout](https://github.com/riscv/riscv-arch-test/tree/98a1ec7b0ae0373e25b015cb0f4bf8b0dd5f9924)
passes **158/161** in the 64-byte development profile with external interrupt
injection enabled. The only failures are the same three PMP instruction-fetch
boundary cases as the fixed baseline. This selection includes Zicbom, Zicboz,
Sstc, Svinval, Svnapot, Svade and additional Sv39/PMP tests. Sail is configured
for the CPU's existing Svade policy, under which software handles missing
A/D bits. This narrower selection does not exercise Zawrs or Ssnpm.

```sh
ACT4_PROFILE=rv64rva23dev ACT4_EXT_IRQ=1 \
  ACT4_SUITES=Zicbom,Zicboz,Sstc,Svinval,Svnapot,Svade,Sv,PMP \
  bash tools/run-act4.sh
```

The integrated `rv64rva23scalar` profile enables the existing scalar/FPU
options as well as all RTL features in the table and uses a bounded 128 MiB
RAM map. With fixtures regenerated for those exact extensions, it passes
**796/799**, including **37/37** selected Ssnpm cases and **3/3** Zawrs cases.
It contains the prior 729 case names and 70 additional cases. Only the
three previously recorded PMP differences remain.

The added pointer tests also found a problem independent of pointer masking:
a non-canonical Sv39 address could hit a warm TLB entry with matching low
VPN bits. The shared address translator now rejects such an address before
TLB lookup. A directed test checks the warmed-entry case with masking
disabled by MXR.

```sh
ACT4_PROFILE=rv64rva23scalar ACT4_EXT_IRQ=1 bash tools/run-act4.sh
```

All five development directed tests pass with immediate RAM and with injected
request backpressure and a variable response delay. The ordinary directed
suite passes **24/24** with the new flags either on or off, including a
`scounteren` writability and access test for the implemented counters.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-rva23-dev test-rv64-directed CACHE_BLOCK_BYTES=64 \
  EXPERIMENTAL_ZICBOM=1 EXPERIMENTAL_ZICBOZ=1 EXPERIMENTAL_SSTC=1 \
  EXPERIMENTAL_SVINVAL=1 EXPERIMENTAL_SVNAPOT=1 EXPERIMENTAL_ZAWRS=1 \
  EXPERIMENTAL_SSNPM=1 SIM_RAM_BOUNDED=1 OBJ_DIR=build/rva23-dev/obj \
  TEST_BUILD_DIR=build/rva23-dev/test TEST_OUT=build/rva23-dev/results
```

For the delayed RAM run, use a separate `OBJ_DIR`, set `RAM_LATENCY_SHIM=1`,
and pass
`TEST_ARGS="--sim-arg +RAM_SHIM_SEED=17 --sim-arg +RAM_SHIM_READY_MAX=7 --sim-arg +RAM_SHIM_RSP_MIN=3 --sim-arg +RAM_SHIM_RSP_MAX=12"`.
During this development, the separate 32-byte baseline booted Linux 6.12
on an Apple M1 Pro in Verilator 5.046 and reached `BUSYBOX-TEST-PASS`
using `riscv_clocksource`. That boot predates the final TLB canonicality fix,
which was subsequently exercised by the architectural tests above.
These are functional simulator tests. They do not establish FPGA fit, Linux
discovery of the new extensions, timing or full profile conformance.

## Experimental Svpbmt

This opt-in single-stage Sv39 implementation honors [the ratified memory types](https://docs.riscv.org/reference/isa/v20240411/priv/svpbmt.html) with
`menvcfg.PBMTE` reset to zero. Legal leaves carry their memory type through
a page walk, TLB refill, TLB hit, and the queued physical-memory request.
Reserved encodings, nonzero PBMT on non-leaf entries, and nonzero PBMT with
PBMTE off fault. PBMT does not override the mapped physical address range.

NC and I/O requests bypass both the cache-hit and refill paths. Uncached data
requests wait behind older posted stores, and bypass stores hold the D-cache
port until a bus response. A translated I/O fetch waits for older instructions
and data operations before reading its natural eight-byte bus beat. This
platform rejects misaligned scalar accesses and CBO.ZERO on a PBMT=I/O
mapping. The experiment uses a bounded RAM map and write-through D-cache.

The M1 Pro simulator passed all four selected Svpbmt ACT4 executables.
With Svpbmt added to the integrated scalar profile, ACT4 passed **800/803**.
All 799 previous outcomes were unchanged, including the three known PMP
differences. The default simulator independently stayed at **356/359**.
The ordinary directed suite passed **24/24** with Svpbmt enabled.
The directed test warms both caches, uses DMA to distinguish cache hits
from new RAM reads on the data side, and checks actual accepted instruction
bus beats on repeated NC and I/O calls. It includes a 32-bit instruction
crossing an eight-byte beat and detects an unnecessary I/O read after the
return. It passes with and without the simulated RAM latency shim and with
registered-read cache data arrays.

```sh
ACT4_SVPBMT=1 ACT4_PROFILE=rv64rva23dev ACT4_SUITES=Svpbmt bash tools/run-act4.sh
ACT4_SVPBMT=1 ACT4_PROFILE=rv64rva23scalar ACT4_EXT_IRQ=1 bash tools/run-act4.sh

docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make test-rv64-svpbmt EXPERIMENTAL_SVPBMT=1 CACHE_BLOCK_BYTES=64 \
  OBJ_DIR=build/svpbmt-test/obj TEST_BUILD_DIR=build/svpbmt-test/test \
  TEST_OUT=build/svpbmt-test/results
```

Use a separate `OBJ_DIR` with `RAM_LATENCY_SHIM=1` to repeat the directed
test with added latency. For the run above, the injection parameters were
`TEST_ARGS="--sim-arg +RAM_SHIM_SEED=23 --sim-arg +RAM_SHIM_READY_MAX=7 --sim-arg +RAM_SHIM_RSP_MIN=3 --sim-arg +RAM_SHIM_RSP_MAX=12"`.

The extension is not enabled or advertised by the default Linux or FPGA
profiles. Two-stage translation, Linux discovery, and FPGA timing have not
been validated.

## Experimental hardware performance counters

`EXPERIMENTAL_SSCOFPMF=1` enables four 64-bit counters, HPM3 through HPM6.
Each counter has its own event selector, M/S/U inhibition, software count
inhibit, and sticky overflow flag. A wrap with overflow armed also sets the
local interrupt pending bit. M-mode can delegate the interrupt to S-mode,
which can acknowledge its delegated pending bit. Counter visibility follows
`mcounteren` and `scounteren`. These facilities are not enabled in the usual
Linux or FPGA builds, and neither an SBI PMU interface nor Linux `perf` is
claimed.

| Event selector | Counted event |
| --- | --- |
| 0 | Disabled |
| 1 | Retired `FENCE` |
| 2 | Core cycles |
| 3 | Retired instructions |
| 4 | Retired scalar loads |
| 5 | Retired scalar stores |

These are local selector values, not portable Linux event IDs. Retirement
events use the privilege of the retiring instruction. The cycle event uses
the current hart mode. The directed suite passes **3/3**, including handled
M- and S-mode overflow interrupts, access-denial traps in S and U,
inhibition, overflow acknowledgment and rearming. The ordinary directed
suite passes **24/24** with the counters enabled and **24/24** without them.

The opt-in integrated scalar simulator passes **848/851** with `Svpbmt`,
`Sscofpmf`, and `Zicclsm` enabled. All **48** additional cases pass
(**26/26** `Sscofpmf`, **2/2** `Zihpm`, **20/20** `Zicclsm`) and all **803**
previous case outcomes are unchanged, including the three PMP differences.
These are newly generated fixtures for the enabled extensions, not
byte-identical replays. A separate M1 Pro Verilator run with these three
features enabled and the legacy DTB/32 B geometry reaches
`BUSYBOX-TEST-PASS` in Linux 6.12 with `riscv_clocksource`. That boot does not
exercise Linux PMU discovery, Linux Supm, or new FPGA hardware.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-hpm test-rv64-directed EXPERIMENTAL_SSCOFPMF=1 \
  OBJ_DIR=build/hpm-test/obj TEST_BUILD_DIR=build/hpm-test/test \
  TEST_OUT=build/hpm-test/results

ACT4_SSCOFPMF=1 ACT4_PROFILE=rv64rva23dev ACT4_SUITES=Zihpm,Sscofpmf \
  bash tools/run-act4.sh

ACT4_SSCOFPMF=1 ACT4_ZICCLSM=1 ACT4_SVPBMT=1 ACT4_EXT_IRQ=1 \
  ACT4_PROFILE=rv64rva23scalar bash tools/run-act4.sh
```

Pass a riscv-arch-test Git checkout to generate from a custom revision.
Use `--replay` with a finished run directory to reuse its recorded ELF
contents and configuration.

## Experimental cross-page misaligned accesses

The baseline splits ordinary misaligned data accesses within a page but traps
before attempting a second Sv39 translation. `EXPERIMENTAL_ZICCLSM=1` allows
an access spanning two normal RAM pages, even when their physical pages are
not adjacent. The data path translates and checks both parcels before
issuing either data beat. A fault in the second translation or physical
access reports the second virtual address. The feature does not make the
two data beats atomic and does not extend misaligned atomics or MMIO.

The directed test checks cold and warm translations, exact byte placement
and sign extension, and no partial store when the second page is absent,
read-only, denied by PMP, or mapped to device space. With Svpbmt enabled,
it also checks a cacheable-to-NC load and I/O rejection. It passes at 32 B
with normal RAM and at 64 B with the variable RAM-latency shim. An RV64GC
build additionally passes cross-page `FLW`, `FSW`, `FLD`, and `FSD`.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-zicclsm test-rv64-svpbmt EXPERIMENTAL_ZICCLSM=1 \
  EXPERIMENTAL_SVPBMT=1 CACHE_BLOCK_BYTES=64 \
  OBJ_DIR=build/cross-page-test/obj TEST_BUILD_DIR=build/cross-page-test/test \
  TEST_OUT=build/cross-page-test/results
```

Use a separate `OBJ_DIR`, `RAM_LATENCY_SHIM=1`, and the same
`TEST_ARGS` as the [Svpbmt latency test](#experimental-svpbmt) for a repeat
with request backpressure and delayed responses.

## Experimental Linux Supm userspace

This Verilator fixture boots stock Linux 6.13 with `CONFIG_RISCV_ISA_SUPM=y`
and an Ssnpm test device tree. It runs the unmodified upstream
[`pointer_masking` selftest](https://github.com/torvalds/linux/blob/v6.13/tools/testing/selftests/riscv/abi/pointer_masking.c)
as a userspace process. Tests include the tagged-address `prctl` ABI,
actual dereferences with PMLEN 0, 7 and 16, and checks across fork and exec.
The integrated simulator passed **61/61** TAP cases with no skips and a
clean userspace exit (`SUPM-SELFTEST-PASS`). This fixture does not change
the standard Linux 6.12 or FPGA targets.

Use the [combined simulator](#combined-rv64-verification) and the generic
OpenSBI `fw_jump.bin` from the normal
[firmware build](REBUILD_FROM_CLEAN.md#linux-dependencies-and-stages).

```sh
SUPM_SIM=build/rv64-integration/obj/sim \
  SUPM_OPENSBI_BIN=build/external/opensbi/build/platform/generic/firmware/fw_jump.bin \
  bash tools/test-linux-supm.sh
```

Each run keeps the UART transcript, kernel configuration and artifact
hashes under its own `build/linux-supm/` directory.

## Scalar Zkt timing regression

The [Zkt instruction list](https://docs.riscv.org/reference/isa/v20240411/unpriv/scalar-crypto.html#_data_independent_execution_latency_subset_zkt)
defines data-independent execution timing for covered instructions, including
multiply but not divide. `test-zkt-timing` runs identical machine code twice,
once with a zero operand stream and once with corner cases and seeded
random operands. It compares the full instruction and retirement-cycle
sequence and verifies that the targeted instructions saw differing results,
except for encodings whose output does not depend on the data.

The default simulator matched all **7,119** retirement timestamps over
**53 encodings × 64 iterations**. With the implemented Zbb overlap included,
all **8,527** retirement timestamps match over **64 encodings × 64 iterations**,
including the two Zicond conditional-zero encodings.
The same 64 scalar encodings also match with seeded RAM response
latency (5–28 cycles), request backpressure (0–7 cycles), and periodic
12-cycle wait windows in the combined simulator. The corresponding
vector probe matches retirement timestamps across 16 operand pairs
at SEW 8, 16, 32 and 64, covering 223, 227, 231 and 159 encodings
respectively. These are regressions over sampled operands and schedules,
not proofs for all inputs or physical timing claims. No Zkt or Zvkt
capability is advertised.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-zkt-timing OBJ_DIR=build/zkt-test/obj \
  TEST_BUILD_DIR=build/zkt-test/test TEST_OUT=build/zkt-test/results
```

Set `EXPERIMENTAL_BITMANIP=1` with a separate `OBJ_DIR` to include the
overlap with implemented Zbb encodings.

## Experimental vector configuration

`EXPERIMENTAL_VECTOR_CFG=1` enables the three `vset*` forms, vector
configuration CSRs and `mstatus.VS` with a proposed VLEN of 128 and ELEN of
64. The directed test covers legal and unsupported `vtype` values,
length selection, scalar result forwarding, CSR permissions and sticky
state aliases. With the configuration-only option it checks that `misa.V`
is clear and that `vadd.vv` traps. The integer option below adds execution
without changing the advertised ISA.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-vector-cfg EXPERIMENTAL_VECTOR_CFG=1 \
  OBJ_DIR=build/vector-cfg/obj TEST_BUILD_DIR=build/vector-cfg/test \
  TEST_OUT=build/vector-cfg/results
```

## Experimental vector integer execution

`EXPERIMENTAL_VECTOR_INT=1` includes vector configuration and adds 32
128-bit vector registers. The integer unit processes one element per cycle
while the in-order MEM stage holds the instruction. Integer arithmetic,
logic, shifts, comparisons that return values (min/max), moves, element
indices and both slide directions cover SEW 8/16/32/64 and the supported
integer and fractional LMULs. Register gathers (`vrgather.vv/vx/vi` and
`vrgatherei16.vv`) can read any source element below VLMAX, even beyond
`vl`, and return zero for out-of-range indices. EI16 uses a separately
checked index register group and shares the existing second operand port.
`vcompress.vm` packs selected elements in order. `viota.m` counts earlier
selected elements and, together with a masked gather, can restore packed
elements to the selected positions. Directed tests exercise groups that
span multiple registers, an empty mask, `vl=0`, and reserved encodings.
Tail and inactive elements keep their old values where the instructions'
policies permit it. A long addition
test verifies that a timer interrupt taken at its next instruction sees
the complete vector result.

All ten [Zvbb](https://docs.riscv.org/reference/isa/v20250508/unpriv/vector-crypto.html)
instruction families are decoded, including the widening shift
`vwsll` and the six-bit immediate form of `vror`. Widening uses a
separately checked destination group and permits only the specified
high-group overlap for an overlapping narrow source. This does not
advertise V, Zve64x or Zvbb. Unit-stride vector loads and stores require
the separate option below. Other RVV instructions and vector floating
point remain incomplete.

The pinned `rv64vxaudit` ACT4 profile passes **822/822** integer-vector
fixtures selected by the probe configuration without an instruction-name
filter. The counts are 216 Vx8, 218 Vx16, 220 Vx32 and 168 Vx64. This
does not include the vector memory suites or establish full V conformance.

```sh
ACT4_PROFILE=rv64vxaudit TEST_TIMEOUT=90 bash tools/run-act4.sh
```

The vector integer tests pass **18/18** in Verilator, including **10,130**
element checks over **22** SEW/LMUL combinations with seed **20261130**.
The configuration test passes **1/1** and the scalar directed suite
passes **24/24**. The 64-byte-cache, RV64GC, Svpbmt and HPM simulator also
passes these suites with RAM request backpressure and variable response
delay. The long seeded workload has a separate **45 s** per-ELF timeout
(`VECTOR_INT_TEST_TIMEOUT`). Using the exact same self-checking ELFs, Spike 1.1.1-dev
passes `integer`, `layout`, `zvbb`, `seeded`, `gather`, `pack`, `fixed`, `clip`, `widen`, `extend`, `permute`, `carry`, `prefix` and `whole_copy`. Sail 0.16 passes
`integer`, `layout`, `resume`, `zvbb`, `seeded`, `gather`, `pack`, `fixed`, `clip`, `widen`, `extend`, `permute`, `carry`, `prefix` and `whole_copy`. Its override selects
VLEN=128 and the supported nonzero `vstart` policy. Spike's arithmetic
policy can legally reject a software-set nonzero `vstart`, so it is not
used as the reference for the resume test. The vector-disabled scalar
ACT4 replay stays at **848/851**, with no changed case outcomes.

The Zvkt timing test holds instruction flow, vector configuration and mask
fixed while changing the data operands. The extended matrix on the combined
simulator matches the following retirement timestamps.

| SEW | Encodings, each with 16 operand pairs | Matching timestamps |
| ---: | ---: | ---: |
| 8 | 223 | 9,344 |
| 16 | 227 | 9,472 |
| 32 | 231 | 9,600 |
| 64 | 159 | 5,248 |

The probes sample RVV integer and Zvbb operations, including regular,
masked, widening and narrowing forms where legal for the chosen width.
Each data-dependent target must show at least one changed result. The
earlier e8-only set (77 encodings × 64 pairs) also agreed with and without
RAM stalls. These are sampled retirement checks, not proof of instruction
latency for every input, schedule or microarchitectural state, and not a
physical side-channel measurement.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 EXPERIMENTAL_VECTOR_INT=1 \
  test-rv64-vector-cfg test-rv64-vector-int test-rv64-directed test-zvkt-slice-timing \
  OBJ_DIR=build/rvv/obj TEST_BUILD_DIR=build/rvv/test TEST_OUT=build/rvv/results
```

To replay all four widths with the combined executable, use a bare-metal
boot ROM such as the one produced by `make bootrom-build`.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 bash -ec '
  make bootrom-build TEST_BUILD_DIR=build/zvkt-audit/boot
  for sew in 8 16 32 64; do
    python3 tools/test-zkt-timing.py build/rv64-integration/obj/sim \
      build/zvkt-audit/boot/bootrom.hex "build/zvkt-audit/e$sew" \
      --vector-int --vector-sew "$sew" --iterations 16
  done
'
```

The reference simulators can run the generated ELFs without rebuilding
them. In a shell with the corresponding RISC-V reference installed,
set `SPIKE_BIN` to its executable and `ACT4_CHECKOUT` to the
[pinned ACT4 checkout](https://github.com/riscv/riscv-arch-test/tree/98a1ec7b0ae0373e25b015cb0f4bf8b0dd5f9924).

```sh
for case in integer layout zvbb seeded gather pack fixed clip widen extend permute carry prefix whole_copy; do
  "$SPIKE_BIN" --isa=RV64IMACV_Zicsr_Zifencei_Zvbb --priv=MSU -m128 \
    "build/rvv/test/rv64-vector-int/$case.elf" || exit
done

for case in integer layout resume zvbb seeded gather pack fixed clip widen extend permute carry prefix whole_copy; do
  sail_riscv_sim --config "$ACT4_CHECKOUT/config/sail/sail-rv64-max/sail.json" \
    --config-override tools/act4/vector-int-sail-override.json --inst-limit 1000000 \
    "build/rvv/test/rv64-vector-int/$case.elf" || exit
done
```

## Experimental whole-register and floating-point scalar moves

`vmv1r.v`, `vmv2r.v`, `vmv4r.v` and `vmv8r.v` copy the aligned
register groups directly, without memory. They ignore `vl` and LMUL,
and use SEW to interpret `vstart`. The copy path writes one 128-bit
register per cycle, with a partial first write for a resumed copy.
Directed tests cover copy at `vl=0`, self-copy, group alignment, and
preservation of bytes preceding a nonzero `vstart`. MiNTs also tests
that an accepted `vstart` at the effective end does not change any
destination bytes. Sail 0.16 traps in that last boundary case, so it
is a MiNTs-only policy test.

In a 64-sample Verilator comparison at e8,m4 and `vl=64`, the
retirement interval for `vmv.v.v` was 66 cycles and for `vmv4r.v`
was 6 cycles. This is an instruction-level sample and says nothing
about FPGA Fmax.

`vfmv.s.f` and `vfmv.f.s` move the first element between the scalar FP
and vector register files at SEW 32/64, independent of LMUL. Insertion
does not write at `vl=0`, but extraction still writes the (NaN-boxed
when required) scalar destination and marks FS dirty. The tests cover
FP32 boxing, a raw FP64 payload, an odd vector register under LMUL=2,
the writable f0 register and immediate use of the scalar result.

The ordinary whole-group and FP scalar tests pass in Verilator, Spike
and Sail. The pinned `rv64vregmoveprobe` ACT4 profile passes **20/20**
selected upstream cases. The preceding `rv64vopsprobe` suite also
remains at **187/187** on byte-identical ELFs.

```sh
ACT4_PROFILE=rv64vregmoveprobe TEST_TIMEOUT=90 bash tools/run-act4.sh
```

## Experimental vector carry/borrow and mask prefix

`vadc` and `vsbc` consume one bit of `v0` per element and write the
arithmetic result to every body element. `vmadc` and `vmsbc` write the
carry or borrow bits into a mask register and can run with or without
a carry/borrow input. A program can pass a carry mask from the addition
of low words to the addition of high words in matching lanes. No carry
propagates automatically between adjacent lanes.

The three mask-prefix operations (`vmsbf.m`, `vmsif.m`, and `vmsof.m`)
select lanes before, through, or at the first active set source bit. A masked-off set bit does not end the search
and a masked-off destination is preserved under the undisturbed policy.
Nonzero `vstart` and reserved register overlaps trap for the prefix forms.

The directed ELFs pass in Verilator, Spike and Sail. They cover carry
chaining, reading and updating `v0` in the same mask-producing instruction,
carry beyond bit 63, and a subtract with borrow whose low word wraps to
zero. Mask-prefix tests cover empty source masks and odd mask register numbers
under LMUL=2.

## Experimental vector merge and single-position slides

`vmerge` selects between two operands per body element rather than
disabling writes where the mask is zero. It supports vector, scalar and
immediate inputs. `vslide1up` and `vslide1down` shift the vector one place
and insert a scalar at index zero or `vl-1`, respectively. In a masked
slide, an inactive lane retains its old value. In-place slide1down is
supported; slide1up with an overlapping source is reserved.

The FP32/FP64 forms use a scalar FP register. `vfmerge.vfm`, `vfmv.v.f`
and `vfslide1up/down.vf` copy raw FP payloads and do not change
`fflags`. A bad scalar FP32 NaN box supplies a canonical NaN instead.
The integer and FP directed ELFs pass in Verilator, Spike and Sail.
The tests distinguish mask selection from write suppression and check a
register boundary, `vl=0`, NaN payloads and an invalid scalar NaN box.
The integer resume test also exercises a nonzero `vstart`.

## Experimental vector widening and integer extension

Signed and unsigned widening add/subtract have vector and scalar forms,
including `.wv`/`.wx` with an already-wide first operand. `vzext` and
`vsext` support factors of 2, 4 and 8 where the narrower source width
and register group are legal. The checks include an allowed high-register
overlap, an in-place wide operand, and distinct alignment requirements for
fractional and integer EMUL.

`vector_wide` loads two 8-bit arrays, computes `[260, 120, 256, 3]` with
`vwaddu`, and checks the exact output bytes and an adjacent sentinel.
It reads the result with `vle16.v` without changing the 8-bit `vtype`,
then switches to 16-bit arithmetic and checks the next result. Together
with `widen` and `extend`, it passes in Verilator, Spike and Sail 0.16.

A separate GCC 16.1.0 code-generation check used a plain C loop assigning
`uint8_t` inputs to a `uint16_t` output array. With `-O3 -march=rv64gcv_zicsr
-mrvv-vector-bits=zvl` for VLEN=128, GCC emits `vle8.v`, `vwaddu.vv` and
`vs1r.v`; the resulting ELF produces all 16 expected sums in Verilator.
The exact instruction selection is specific to the compiler and options.

The timing test samples 128 add/sub retirements at SEW=8 across the
ordinary and widening forms, including a masked scalar subtraction.
Retirement cycles match both with and without injected RAM delays. This
is a Verilator measurement, not a clock-frequency claim for hardware.

The pinned `rv64vwideprobe` ACT4 profile passes **60/60** selected
widening and extension fixtures from Vx8/Vx16/Vx32/Vx64. This does not
advertise the full V extension.

```sh
ACT4_PROFILE=rv64vwideprobe TEST_TIMEOUT=75 bash tools/run-act4.sh
```

## Experimental vector fixed-point arithmetic

The integer vector simulator supports signed and unsigned saturating add
and subtract, averaging add and subtract, fractional multiply, rounded
right shifts and narrowing clip. It also implements nonrounding narrow
right shifts. Single-width forms cover SEW 8/16/32/64. Narrowing forms
take a twice-wide source (up to EEW 64) and check both register-group
alignment and legal overlap.

All four `vxrm` modes apply to the instructions that round. Narrowing clip
rounds before it checks the destination bounds. Fractional multiply keeps
the full signed product until rounding. An active saturated lane sets
the sticky `vxsat` at instruction retirement. Inactive lanes and instructions
with no body elements leave it unchanged. Averaging subtraction wraps
rather than setting `vxsat`.

The fixed-point and narrowing directed ELFs pass in Verilator, Sail 0.16
and Spike. They check multi-register narrowing, signed and unsigned
bounds, rounding ties, and masked saturation. The Verilator trap test
also checks high-half overlap, a conflicting shift-count register, and
a reserved 128-bit source width.

The pinned ACT4 profile passes **171/171** selected fixed-point and
narrowing-shift cases from Vx8/Vx16/Vx32/Vx64. The embedded-vector reference
configuration does not select SEW=64 `vsmul`. That form is covered by the
Verilator/Spike/Sail directed test and by the
[full-V reference probe](#remaining-v-coverage). Neither run establishes
full V conformance.

```sh
ACT4_PROFILE=rv64vfixedprobe TEST_TIMEOUT=90 bash tools/run-act4.sh
```

## Experimental vector loads and stores

`EXPERIMENTAL_VECTOR_LDST=1` also enables vector configuration and integer
execution. It implements the normal unit-stride `vle{8,16,32,64}.v` and
`vse{8,16,32,64}.v` forms from the [RISC-V V specification](https://docs.riscv.org/reference/isa/v20240411/unpriv/v-st-ext.html).
The constant-stride `vlse{8,16,32,64}.v` and `vsse{8,16,32,64}.v`
also take a signed byte step from a scalar register. An address
accumulator advances over prestart and masked-off elements without
sending a request. The memory element width supplies the register
grouping (EMUL) together with SEW and LMUL. The sequencer issues one active element at a time through the
existing LSU, DTLB, PMP and cache/store paths.

The same option implements `vl{1,2,4,8}re{8,16,32,64}.v` and
`vs{1,2,4,8}r.v`. These move complete registers regardless of `vl` and
`vtype`, including `vl=0` and `vill`. The encoded register count and
memory element width determine the transfer length and the units of
`vstart`. Packed-mask `vlm.v`/`vsm.v` instead transfer
`ceil(vl/8)` bytes, including the full final byte.

This implementation is limited to naturally aligned elements in normal
main memory. It raises an access fault for MMIO, unmapped physical
addresses and Svpbmt I/O mappings. Noncacheable RAM remains accessible.
On a synchronous memory fault, the trap records the faulting element in
`vstart`. A return to the same instruction resumes there and successful
completion clears `vstart`. Interrupts are deferred after launch.
Ordered and unordered indexed loads and stores take byte offsets of
8/16/32/64 bits from a vector group. The data width and group come from
SEW and LMUL, independent of the index width and group. Both variants
issue elements in increasing index order here. Unit-stride
`vle{8,16,32,64}ff.v` traps normally for an element-zero fault. A
later synchronous memory fault retires with `vl` shortened to the
faulting index and does not update the faulting destination lane.
Unit-stride, strided and indexed segment forms split each structure
into two to eight fields. The sequencer processes one field at a time.
It restarts in units of segments, so it may replay already transferred
fields of the faulting segment but never completed earlier segments.
Unit-stride segment fault-only-first loads apply the same `vl` rule
in units of segments. The defaults and FPGA profiles are unchanged. This does not advertise V or Zve64x, and per-element vector
memory events are not yet included in the scalar lockstep trace.

The directed suite covers the four memory widths, mixed and fractional
EMUL, masking, register-group legality, empty transfers, PMP, alignment
and MMIO. The Sv39 cases independently test a missing load page and a
read-only store page. Each handler checks the fault index and address,
changes the first two elements in RAM, repairs the page table and
returns to the same instruction. Final register and memory checks detect
if the prefix was transferred twice. With Svpbmt enabled the same tests
exercise an NC prefix followed by an I/O access fault.

The `context` case covers all 16 whole-register count/width combinations
and switches between two 512-byte register images. It explicitly restores
`vl`, `vtype`, `vcsr` and `vstart`, as software must do separately.
It also checks that a store starting at element 127 in an eight-register
group updates only the last byte. The whole-register Sv39 cases resume
at index 2 for an EEW=64 load and index 16 for the byte-width store after
the same 16-byte prefix. This is an instruction-level context switch
test, not Linux vector-context validation.

The constant-stride cases check forward, backward and zero byte
steps, including a stride produced by a preceding scalar load. They
also cover a masked store with nonzero `vstart` and page-fault restart
for both load and store.

The `mask_alu` and `mask_alu_policy` tests add the result-checking chain
`vmsne.vv` / `vfirst.m` and exercise integer compares, all eight mask
logic operations, `vcpop.m` and upward slides. They cover mask writes to
`v0`, LMUL-aligned source groups, prestart preservation, the empty
mask scan, index 127 and a count of 128. The policy test checks reserved
encodings, disallowed overlap and nonzero `vstart` on a mask scan.

The indexed tests cover discontiguous accesses, masked and prestart
lanes, repeated destinations in ordered stores, legal mixed-width
overlap and Sv39 restart without replaying completed elements. The
`indexed_overlap_fault_load` case combines those conditions in one ELF:
an ordered indexed load uses EEW=32 indices in the high register of
an EEW=64 destination group. The first two results must survive an Sv39
fault at element 2, and the remaining two indices must survive until
restart. The handler changes the memory backing the completed prefix to
detect unwanted replay. A negative control that clears `vstart` before
returning fails as expected.
The fault-only-first case checks first-element traps, later trimming,
zero length, masking and prestart. It finds a string terminator in the
valid prefix using `vmseq.vi` and `vfirst.m`.

Segment tests cover fractional and integral field register groups,
2/3/8 fields, signed stride, indexed and masked transfers, prestart,
and reserved register allocations. Sv39 load/store handlers repair
the second page after a fault in the middle of a segment. Changed
memory values confirm that the faulting segment is replayed but its
predecessor is not. Additional segment FOF checks cover silent trimming
after a complete segment and a trap in the second field of segment zero.

The ordered indexed segment load and store use a separate masked case.
The second field of segment 2 faults on an Sv39 page boundary, while
the two inactive segment offsets point at an unmapped page and must not
fault. The handler checks `vstart=2`, repairs the mapping, and changes
the preceding segment's data. This distinguishes a segment restart from
accidentally reexecuting the prefix. Both ELFs match Spike and Sail.
The store test also fails if the handler deliberately clears `vstart`
before returning.

The `vector_div` case checks signed and unsigned vector division and
remainder at SEW 8/16/32/64, including zero divisors, the minimum signed
integer divided by -1, masking and forwarding a scalar divisor.
The vector unit uses an instance of the existing iterative divider.

`vector_mul` covers low/high products, signedness combinations, widening,
destructive multiply-add/subtract, masked scalar operands and a 64-bit
high product. `vector_reduce` covers all eight single-width reductions,
both widening sums, odd scalar registers under LMUL=2, destination/source
overlap, masking and zero-length behavior.

Verilator passes **30/30** with the default RAM model and **30/30** with a
64-byte cache, RV64GC, HPM, Svpbmt, Zicclsm and injected RAM backpressure
and variable response delays (seed 23). The latter configuration also
passes the existing vector configuration (**1/1**), vector integer
(**18/18**), scalar directed (**24/24**) and sampled vector timing tests.
With vector memory disabled, identical scalar ACT4 ELFs remain at
**848/851**, with no changed case outcomes.

Spike 1.1.1-dev and Sail 0.16 both pass the 24 ELFs listed in
`common_cases` below. MiNTs and Spike also complete `mask_source` and
`whole_empty`. The masked store in `mask_source` reads `v0` as both
EEW=8 data and an EEW=1 mask. The [vector register operand rules](https://docs.riscv.org/reference/isa/v20240411/unpriv/v-st-ext.html)
reserve this encoding, so Sail's illegal-instruction trap is not a
disagreement on legal V behavior. The case records MiNTs behavior for
that encoding without imposing it as a reference expectation. With the
current Sail configuration, `whole_empty` traps on the whole-register load with
`vstart=2` and an effective length of two. MiNTs and Spike complete it
without memory access. The `policy`, `mask_alu_policy` and `segment_policy` cases are
MiNTs-directed negative and restart tests and are not scored against
the reference models.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-vector-ldst EXPERIMENTAL_VECTOR_LDST=1 \
  OBJ_DIR=build/vector-ldst/obj TEST_BUILD_DIR=build/vector-ldst/test \
  TEST_OUT=build/vector-ldst/results

common_cases="geometry fault_load fault_store context mask_state whole_fault_load whole_fault_store
stride strided_fault_load strided_fault_store mask_alu indexed first_fault indexed_fault_load indexed_fault_store
indexed_overlap_fault_load segment segment_fault_load segment_fault_store segment_indexed_fault_load segment_indexed_fault_store
vector_div vector_mul vector_reduce"
for case in $common_cases mask_source whole_empty; do
  "$SPIKE_BIN" --isa=RV64IMACV_Zicsr_Zifencei --priv=MSU -m128 \
    "build/vector-ldst/test/rv64-vector-ldst/$case.elf" || exit
done

for case in $common_cases; do
  sail_riscv_sim --config "$ACT4_CHECKOUT/config/sail/sail-rv64-max/sail.json" \
    --config-override tools/act4/vector-int-sail-override.json --inst-limit 1000000 \
    "build/vector-ldst/test/rv64-vector-ldst/$case.elf" || exit
done
```

### Upstream Zvbb probe

`ACT4_PROFILE=rv64zvbbprobe` builds the pinned upstream Zvbb suites for
8-, 16-, 32- and 64-bit elements. The profile's vector dependencies are
reference-model and generator inputs. The DUT still does not advertise
a complete V, Zve64x or Zvbb target.

The pinned suite passes **61/61** in Verilator, up from **0/61** on
byte-identical ELFs. With the previous RTL, the checker in every test
trapped on its first `vmsne.vv`. The simulator can now compare vector
elements, use `vfirst.m` to find a mismatch and complete the checker.
By element width the results are **16/16** for 8 bits, **16/16** for
16 bits, **16/16** for 32 bits and **13/13** for 64 bits. The same ELFs
also pass **61/61** with the 64-byte cache and delayed-memory configuration
above. As a negative control, replacing the first computed element in a copy of a
`vbrev.v` ELF with an incorrect value caused the comparison to report
FAIL. The original ELF still passed. This result does not establish
complete V/Zve64x support or full Zvkt timing conformance.

```sh
ACT4_PROFILE=rv64zvbbprobe TEST_TIMEOUT=30 bash tools/run-act4.sh
```

### Selected upstream vector memory tests

`ACT4_PROFILE=rv64vls32probe` runs the fixed list of 12 tests in
`tools/act4/vls32-probe-cases.txt` from the pinned upstream Vls32 suite.
It includes regular and fault-only-first loads, indexed transfers and
unit-stride, strided and indexed segment forms. It is not the complete
Vls32 suite. The selected ELFs pass **12/12** in the normal and
delayed-memory configurations. Before vector integer
division/remainder was added the same ELFs passed **8/12**, with four
of the indexed fixtures trapping on `vremu.vx` in their setup code.
Those cases now reach and pass the transfer checks.

```sh
ACT4_PROFILE=rv64vls32probe TEST_TIMEOUT=30 bash tools/run-act4.sh
```

### Upstream vector memory audit

The pinned audit passes **1,240/1,240** vector memory fixtures without an
instruction-name filter, with **310/310** each in Vls8, Vls16, Vls32 and
Vls64. It covers unit-stride, strided, indexed, mask and whole-register
memory operations, including segment and fault-only-first forms. The
suite names identify test-plan widths, not the only encoded load/store
widths covered by their fixtures. The byte-identical Vls32 ELFs also pass
**310/310** with the seeded delayed RAM model.

```sh
ACT4_PROFILE=rv64vlsaudit TEST_TIMEOUT=90 bash tools/run-act4.sh
# Optional single-width audit
ACT4_PROFILE=rv64vls32audit TEST_TIMEOUT=90 bash tools/run-act4.sh
```

## Compiler-generated RVV workload

`rv64_vector_c.c` is a freestanding RV64GCV workload, not a Linux ABI
test. GCC 16.1.0 vectorizes three portable C loops. They widen unsigned
byte sums, split interleaved pairs, and accumulate products of FP32
inputs into FP64 results. The build checks the emitted instructions in
each kernel before accepting the ELF. The compiled kernels use
`vwaddu.vv`, `vlseg2e32.v`, and `vfwcvt.f.f.v` followed by FP64
`vfmadd.vv`. An otherwise identical scalar-only build is rejected.

The same ELF checks against a scalar oracle at twelve lengths from 0 to
127 and verifies that unused output slots remain untouched. It passes in
Verilator with both RAM models, in Spike, and in Sail. The workload
enters M-mode with VS and FS enabled and does not depend on ISA discovery
or operating-system vector context management.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo --entrypoint bash mints-act4:sail-0.16 \
  -ec 'make build-rv64-vector-c TEST_BUILD_DIR=build/rvv-c/test'
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-vector-c EXPERIMENTAL_VECTOR_FP=1 \
  OBJ_DIR=build/rvv-c/obj TEST_BUILD_DIR=build/rvv-c/test TEST_OUT=build/rvv-c/results
```

## Experimental Linux RVV userspace

```sh
bash tools/test-linux-rvv.sh
```

This boots unmodified Linux 6.12 with its RISC-V vector support enabled,
OpenSBI v1.3.1, a 64 MiB test device tree and an external initramfs. Only
the test device tree advertises `v` to Linux. The default DT, default
simulator, DE0-CV FPGA profile and architectural `misa.V` do not change.

The static `/init` checks Linux's V capability through `AT_HWCAP`,
`riscv_hwprobe` and the vector `prctl`, then reads the hardware's
`vlenb=16`. It runs the same GCC-vectorized C workload as the
freestanding test. The runner rejects a build that lowers the workload
to scalar-only code.

Two processes on one hart share a small handshake through `CLONE_VM`.
Each tests all 32 registers and `vstart`, `vl`, `vtype` and `vcsr`
after a real peer has written a different context. The receiver performs
no syscall between seeding and observation. Linux 6.12 deliberately
discards vector state on syscall entry, so pipe reads or writes would
test that ABI behavior rather than preservation across scheduling.

A separate sender delivers eight `SIGUSR1` signals. The receiver waits
in user mode with live vector state. The handler writes and verifies a
second complete state. Returning through Linux's usual signal trampoline
must restore the original state, including nonzero `vstart`.

All markers passed on Verilator 5.046 with the normal
`riscv_clocksource` and 250 Hz periodic ticks. The C workload passed
twelve lengths, both tasks passed eight handoffs each, and all eight
signal returns restored the original state. The same Linux image and
initramfs passed on Spike with a Spike-specific device tree.

The build configuration, artifact hashes and UART results are kept in
`build/linux-rvv/run.*`. The runner requires the discovery, workload,
context-switch and signal markers, as well as the final
`RVV-TEST-PASS` marker. A full RTL kernel boot can take many minutes.
This is a one-hart Linux simulator test, not full V/RVA23 conformance
or proof of FPGA timing.

## Experimental vector floating point

`EXPERIMENTAL_VECTOR_FP=1` enables the RV64GC/Zfhmin simulator and vector
memory configuration. FP32/FP64 vector and vector–scalar add, subtract, multiply,
min/max, sign injection and fused multiply–add/subtract are supported,
along with reverse subtract and class. Divide, reverse divide and square
root share the scalar iterative datapath, with one request outstanding.
The vector lanes reuse the existing scalar HardFloat datapaths at the
in-order MEM stage. FP32 vector
elements are boxed internally only at that interface. A scalar FPR operand
uses its architectural NaN box.

Floating-point compares write packed masks. EQ and NE use quiet
comparison and the ordered comparisons signal invalid on either kind of
NaN. Sum and min/max reductions write a scalar element, with FP32→FP64
widening for both sums. The unordered sum uses the same ordered fold as the
ordered sum, which is a permitted implementation. Masked-out lanes
neither update the accumulator nor contribute exception flags.

Vector instructions use `frm` for rounding. Only active lanes contribute
to the sticky `fflags`, which are committed at instruction retirement.
Both FS and VS must be enabled. The ten directed ELFs pass with the
default and delayed RAM configurations. Spike and Sail also pass the
arithmetic, flags, conversion, iterative, comparison, reduction, integer conversion, permutation and scalar-move ELFs.
Comparison cases distinguish quiet from signaling NaNs and exercise a mask
destination equal to `v0`. Reduction cases check ordered rounding,
widening, an empty mask and `vl=0`. Tests cover all eight FMA forms, an operand
combination that distinguishes fused arithmetic from separate operations,
NaN boxing, signed zero, ties under RNE/RUP, masked invalid operations,
sticky flags, FS dirtying and rejection of reserved configurations.
The iterative case also checks masked square root and back-to-back
scalar/vector/scalar use of the shared FP divider.

The vector unit shares the scalar conversion datapath for signed and
unsigned FP/integer conversions, including same-width and widening or
narrowing forms with FP32/FP64 operands. There are direct 16-bit integer
bounds for FP32-to-i16/u16, and signed or unsigned extension for the
reverse conversion. RTZ overrides `frm`, and the FP64→FP32 round-to-odd
form uses HardFloat's round-to-odd mode. Directed tests check masks, ties,
overflow, NaNs, saturation and tiny nonzero inputs.

The same datapath handles `vfwcvt.f.f.v` and `vfncvt.f.f.w`. At SEW=16 these are the binary16 ↔
binary32 operations specified by Zvfhmin. At SEW=32 they convert
binary32 ↔ binary64. Directed tests observe subnormals, quieting of
signaling NaNs, signed zero, low-register narrowing overlap, and
underflow/overflow/inexact flags under two rounding modes. Binary16
arithmetic is not included. Both pinned upstream Zvfhmin ACT4 cases
pass (**2/2**). A selected upstream Vf32 check passes all six fixtures
(`vfadd.vv`, `vfsub.vf`, `vfmacc.vv`, `vfdiv.vv`, `vfsqrt.v`,
`vfclass.v`). Replaying byte-identical scalar F/D/Zcd and Zfhmin ELFs
with vector FP enabled still gives **204/204** and **14/14**.

At SEW=32, the widening FP add/subtract, multiply and fused multiply-add
instructions produce FP64 lanes directly. The `.w` forms can consume an
existing FP64 vector, and the fused forms keep their FP64 accumulator.
The pinned `rv64vfwideprobe` passes **18/18** upstream fixtures. A separate
directed ELF passes in Verilator, Spike and Sail. It checks a sum that
would overflow in FP32, preserved FP64 accumulator bits, a subnormal,
signed zero, masked signaling NaNs and invalid scalar NaN boxing.

The vector FP unit also implements `vfrec7.v` and `vfrsqrt7.v` at
SEW=32/64 using the ISA lookup tables. These estimates let software start
refinement without waiting for the iterative divider or square root.
They do not replace an exact divide or square root. A shared directed ELF
checks subnormal inputs and outputs, overflow under different rounding
modes, masked negative inputs, signed zero and signaling NaN handling
in Verilator, Spike and Sail. The unfiltered pinned `rv64vfaudit` ACT4
run passes **167/167** selected by the probe configuration (101 Vf32 and
66 Vf64), including all four estimate fixtures. This is not coverage of
all vector instructions, configurations or native FP16 arithmetic.

The vector-directed suites pass **61/61** with both the default RAM
model and a 64-byte-cache simulator with request backpressure and variable
memory response delay. The total includes 1 configuration, 18 integer,
30 load/store and 12 FP cases.

The pinned `rv64vopsprobe` ACT4 profile passes **187/187** selected upstream fixtures:
**71** from Vf16/Vf32/Vf64 (comparisons, reductions, conversions and
permutations) and **116** from Vx8/Vx16/Vx32/Vx64 (gather, compress, iota,
merge, single-position slides, carry/borrow and mask prefix). Vf16 is limited to operations between
16-bit integers and FP32, not native FP16 arithmetic. The probe does not
run the rest of those suites.
The vector builds are experimental and do not advertise V.

```sh
bash tools/setup-hardfloat.sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-vector-fp EXPERIMENTAL_VECTOR_FP=1 \
  OBJ_DIR=build/vector-fp/obj TEST_BUILD_DIR=build/vector-fp/test \
  TEST_OUT=build/vector-fp/results

ACT4_PROFILE=rv64zvfhminprobe TEST_TIMEOUT=30 bash tools/run-act4.sh
ACT4_PROFILE=rv64vopsprobe TEST_TIMEOUT=90 bash tools/run-act4.sh
ACT4_PROFILE=rv64vfwideprobe TEST_TIMEOUT=90 bash tools/run-act4.sh
ACT4_PROFILE=rv64vfaudit TEST_TIMEOUT=90 bash tools/run-act4.sh
```

## Remaining V coverage

The simulator runs with VLEN=128 and ELEN=64. The ACT4 probes use scoped
reference configurations and are not a whole-profile pass. The Linux
userspace test uses a test device tree. The default, DE0-CV and
original integration configurations keep `misa.V` clear. The separate
[discovery candidate](#opt-in-linux-isa-discovery-candidate) sets it
only on its explicitly selected simulation configuration.

The pinned `rv64vfullaudit` profile uses one full-V Sail 0.16 reference
rather than combining outcomes from embedded-vector and full-V references.
It selects all **2,301/2,301** generated sources in the 15 vector suites and
passes every selected ELF in the integrated Verilator configuration.

| Coverage from that one reference | Passing ELFs |
| --- | ---: |
| Integer SEW 8, 16, 32 and 64, including the nine SEW=64 high-product and fractional multiply cases | 831 |
| Floating-point FP32 and FP64 | 167 |
| Memory EEW 8, 16, 32 and 64 | 1,240 |
| Zvfhmin conversions | 2 |
| Zvbb in four widths | 61 |

```sh
ACT4_PROFILE=rv64vfullaudit ACT4_SIM=build/rv64-integration/obj/sim \
  TEST_TIMEOUT=90 bash tools/run-act4.sh
```

| Area | Evidence | What the evidence does not establish |
| --- | --- | --- |
| Base V instruction behavior | One pinned full-V corpus plus directed overlap, mask and restart cases | Exhaustive instruction, operand, and cross-extension coverage |
| Memory and restart | Selected synchronous faults preserve completed elements. [Vector memory and timer overlap](#vector-memory-and-timer-overlap) checks the interrupt boundary and data after resume under four RAM wait schedules | General interrupt response bounds and vector alignment behavior across platform memory types |
| Software and implementation | A single-hart Linux workload switches vector state in Verilator and Spike | A production V-enabled Linux profile or FPGA operation |
| Zvkt | Sampled retirement timing with differing operands | A guarantee across the required instructions and supported execution conditions |

### Vector memory and timer overlap

The integrated architecture configuration, with a test-only delayed RAM
path and passive Verilator probe, passes **8/8** directed replays. One
strided load and one strided store transfer sixteen 64-bit elements
under a fixed extra 40-cycle RAM delay and three seeded wait profiles.
The RTL probe requires an actual machine-timer assertion after the
vector instruction starts and while an element access is stalled. It
records the vector completion, trap acceptance and handler retirement
separately. The ELF checks the timer cause, the following instruction
as the return PC, zero `vstart` and all elements after return. The store
test also checks guard words and exactly one completed RAM write per
element.

| Operation | Pending timer to trap acceptance (cycles) |
| --- | ---: |
| Strided load | 4,249–5,761 |
| Strided store | 219–297 |

The timer trap is accepted on the retirement cycle of the vector
instruction in these fixtures. The first handler instruction retires
later. These are observations of the current completion-before-interrupt
policy, not a general bound, a proof of mid-instruction restart, or
measurements from FPGA hardware.

```sh
bash tools/test-rvv-mem-irq.sh
```

## Experimental Bare-mode H

`EXPERIMENTAL_H_BARE=1` adds guest context and a separate VS CSR bank.
HS and M can enter and resume VS/VU with an xRET. Guest traps can go to
VS, HS, or M, and software can assert virtual software, timer, and
external interrupts. The [ratified H specification](https://docs.riscv.org/reference/isa/v20240411/priv/hypervisor.html)
defines the CSR aliases, trap delegation and translated interrupt causes.

| ELF | Checks |
| --- | --- |
| `hs`, `machine` | Guest ECALL exits to HS or M as configured. The host and guest scratch registers stay distinct, and return resumes the guest |
| `vs`, `vu` | Delegated breakpoint and user ECALL reach VS. SRET restores VS or VU as appropriate |
| `guards` | Blocked guest CSR, SRET, WFI and counter operations deliver the expected exception. Host TVM does not block allowed accesses to guest SATP. An enabled guest reads the offset time |
| `irq_vs`, `irq_vtimer`, `irq_vext` | Injected virtual software, timer and external interrupts reach the correct VS vectored slots. Guest writes can clear software pending but not timer or external pending |
| `irq_hs` | HS software interrupt takes priority over a nondelegated virtual software interrupt, even with HS SIE clear while the guest runs |
| `bare_mem` | HS Sv39 faults on an unmapped address while the guest fetches and loads there with both guest stages Bare. An M-mode load with MPRV/MPV set also uses that Bare view |

The same ten ELFs pass in MiNTs Verilator, Spike 1.1.1-dev, and Sail
0.16. MiNTs also passes all ten with RAM response delays of 3–12 cycles
and up to 7 cycles of ready backpressure (seed 23). With the option off,
the default RV64 directed regression passes 24/24, and the standard
Linux 6.12 simulator configuration reaches `BUSYBOX-TEST-PASS`.

The Bare-only build leaves `vsatp` and `hgatp` at zero. Its guests
do not gain memory isolation from address translation. It does not
advertise H in `misa` and is off by default, including on DE0-CV.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-h-bare EXPERIMENTAL_H_BARE=1 \
  OBJ_DIR=build/h-bare/obj TEST_BUILD_DIR=build/h-bare/test \
  TEST_OUT=build/h-bare/results

for elf in build/h-bare/test/rv64-h-bare/*.elf; do
  "$SPIKE_BIN" --isa=RV64IMACH_Zicsr_Zifencei_Zicntr --priv=MSU -m128 "$elf" || exit
  sail_log=$(sail_riscv_sim --config "$ACT4_CHECKOUT/config/sail/sail-rv64-max/sail.json" \
    --inst-limit 100000 "$elf") || exit
  printf '%s\n' "$sail_log"
  printf '%s\n' "$sail_log" | grep -qx SUCCESS || exit
done
```

### Experimental VS-stage Sv39 with G-stage Bare

`EXPERIMENTAL_H_VS_SV39=1` enables the Bare-mode H slice and gives
`vsatp` its own Sv39 page-table root. The first stage reuses the existing
walker. The instruction and data translation paths each clear their
TLB when their effective host/guest context changes, so entries with
identical virtual addresses and ASIDs cannot be reused across contexts.
Changes to MPRV/MPV that only affect data do not invalidate the instruction
stream. Translation fences drain posted writes in the write-through
D-cache before using new page-table entries. HFENCE.VVMA and HFENCE.GVMA
use conservative global invalidation, and their privilege checks remain
distinct. See the [H address-translation and fence rules](https://docs.riscv.org/reference/isa/v20240411/priv/hypervisor.html).

| ELF | Checks |
| --- | --- |
| `context` | The same virtual address and ASID resolve to different code and data pages in HS and VS. It warms the host translations and checks them again after guest exit |
| `fault` | A guest removes a mapping, fences, takes the expected VS load page fault, repairs the mapping, and resumes the faulting instruction |
| `mprv` | M-mode instruction fetch stays untranslated while loads use VS translation with MPRV/MPV. HFENCE.VVMA exposes an updated VS mapping |
| `fences` | HFENCE.VVMA is legal in HS under TVM, HFENCE.GVMA traps there, and both trap as virtual instructions in VS |

The same four Sv39 ELFs pass in MiNTs Verilator, Spike 1.1.1-dev, and
Sail 0.16. MiNTs also passes the ten Bare-mode fixtures with this option
enabled. Both suites pass with the default RAM model and with 3–12
cycle responses and up to 7 cycles of ready backpressure (seed 23).
The Bare-only build independently passes 10/10 and the default RV64
build passes 24/24. In a negative control, disabling the world-switch
TLB invalidation makes `context` fail on the first guest entry.

In the VS-stage-only configuration, G-stage stays Bare, so it does
not isolate guest-physical memory. See the separate opt-in G-stage
configuration below.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-h-vs-sv39 test-rv64-h-bare EXPERIMENTAL_H_VS_SV39=1 \
  OBJ_DIR=build/h-vs-sv39/obj TEST_BUILD_DIR=build/h-vs-sv39/test \
  TEST_OUT=build/h-vs-sv39/results
```

The four ELFs in `build/h-vs-sv39/test/rv64-h-vs-sv39` can be passed
to the same Spike and Sail commands as the Bare-mode fixtures.

### Experimental nested VS/G-stage Sv39x4

`EXPERIMENTAL_H_G_SV39X4=1` enables both stages. With `hgatp.MODE=Sv39x4`,
instruction fetch and load/store requests apply G-stage translation to
each guest-physical VS page-table read as well as to the final guest
physical address. VS-stage can also be Bare. Sv39x4 uses a 16 KiB root
and a 41-bit GPA. G-stage enforces its own R/W/X, U and A/D checks, then
PMP still checks the system physical access regardless of either
translation. See the [H stage and guest-page-fault rules](https://docs.riscv.org/reference/isa/v20240411/priv/hypervisor.html).

| ELF | Checks |
| --- | --- |
| `nested`, `g_only` | Guest code, data and VS page tables map to distinct system-physical pages through an upper Sv39x4 root slot. G-stage also works with VS Bare |
| `load_fault`, `store_fault`, `fetch_fault` | G permissions reject load, store and fetch with causes 21, 23 and 20. The fault carries the original VA and shifted GPA, and the denied store leaves memory intact |
| `split_fetch` | A 32-bit instruction spans two pages. Its entry PC is preserved and the G fault reports the second page's VA/GPA |
| `implicit_fault` | A missing G mapping for a VS PTE reports the original fetch cause and VA, the PTE's shifted GPA in `mtval2`, and the implicit-read pseudoinstruction in `mtinst` |
| `vs_fault`, `pmp_fault` | An ordinary VS page fault and a system-physical PMP denial are not incorrectly reported as G-stage page faults |
| `mprv` | MPRV/MPV data reads and writes apply both stages without redirecting M-mode instruction fetch |
| `retry` | HS repairs the G mapping, fences, then resumes the previously faulting guest load |

The same 11 ELFs pass in MiNTs Verilator, Spike and Sail. MiNTs also
passes 11/11 with seeded RAM delays of 3–12 cycles and up to 7 cycles
of request backpressure (seed 23). The same G-enabled build passes
the four earlier VS-stage and ten Bare fixtures, with G-stage Bare
in those fixtures. The default RV64 regression remains 24/24.
For the ordinary VS-stage load page fault, the test accepts either zero
or the permitted transformed LD in `htinst`. It checks the required
pseudoinstruction exactly for the implicit G-stage fault.

The walker is serialized on each translation path. It implements VMIDLEN=0,
uses the existing fault-on-clear-A/D policy, and treats PBMT as disabled for
nested walks. Combined translations need the separate opt-in described below.
`misa.H` stays clear, and both options are off in the default and DE0-CV builds.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-h-g-sv39x4 test-rv64-h-vs-sv39 test-rv64-h-bare \
  EXPERIMENTAL_H_G_SV39X4=1 OBJ_DIR=build/h-g/obj \
  TEST_BUILD_DIR=build/h-g/test TEST_OUT=build/h-g/results
```

The ELFs in `build/h-g/test/rv64-h-g-sv39x4` can be passed to
the same Spike and Sail commands as the Bare-mode fixtures. A twelfth
fixture, `cached_vs_remap`, primes a data translation, rewrites the guest
PTE, then checks that `SFENCE.VMA` exposes the new physical page and that
a cached read never authorizes a store. It passes in Verilator with and
without the combined TLB, as well as in Spike and Sail. The
`cached_pmp` fixture checks that a hit for a different offset on the
same page still goes through physical PMP. Verilator confirms a data
TLB hit and the expected access fault, with Spike and Sail agreeing on
the fault.

### Experimental HLV/HLVX/HSV

`EXPERIMENTAL_H_VMEM=1` lets M, HS and HU-enabled U software explicitly
load from or store to guest memory without entering V=1. `hstatus.SPVP`
selects the effective guest privilege. `HLVX` checks execute permission
at both page-table stages and read plus execute permission at physical
PMP. Failures are still reported as load faults. `henvcfg.FIOM` is
available with experimental H. The existing conservative FENCE
implementation already orders both memory and I/O.

The nine HLV/HLVX/HSV ELFs cover widths, sign extension, byte lanes,
stage-specific permissions, PMP, SUM, HU and guest-mode rejection.
They pass in Verilator, Spike and Sail 0.16. The separate `henvcfg`
read/write fixture also passes in Verilator, Spike and Sail 0.16.
For Sail, use state-enable CSRs off for the base H build, or run the
fixture compiled for the opt-in state-enable build that sets
`mstateen0.ENVCFG` first.

### Experimental combined translation cache

`EXPERIMENTAL_H_G_TLB=1` enables a separate eight-entry cache on each
translation path. It remembers successful 4 KiB VA-to-system-PA
translations, keyed by the VS/G roots, access type, effective
privilege, SUM and MXR. Physical protection checks still run on hits.
Guest-context changes and translation fences invalidate the cache.
Superpages are cached as individual 4 KiB slices.

For the same `cached_vs_remap` ELF on the same simulator memory model,
combined caching reduced completion from **2,301 to 1,465 cycles** with
**206** retired instructions in both configurations. This is a directed
microbenchmark, not a Linux performance or FPGA timing result.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-h-vmem test-rv64-h-g-sv39x4 test-rv64-h-vs-sv39 test-rv64-h-bare \
  EXPERIMENTAL_H_VMEM=1 EXPERIMENTAL_H_G_TLB=1 OBJ_DIR=build/h-cached/obj \
  TEST_BUILD_DIR=build/h-cached/test TEST_OUT=build/h-cached/results
```

The [experimental VS Linux smoke test](LINUX_SETUP.md#experimental-vs-linux-smoke-test)
uses the same translation path.

### Experimental Sha state-enable CSRs

`EXPERIMENTAL_SHA_STATEEN=1` adds the four RV64 M, H and S state-enable
registers. M can grant H/S access to each bank. H controls guest access
to the S bank and `senvcfg`. Unsupported state bits read as zero. The
gating fixture checks reserved bits, independent banks, and that an M
denial gives an illegal instruction while an H denial gives a virtual
instruction. It passes in Verilator, Spike and Sail 0.16. A second
fixture exercises all four open banks on the discovery configuration.
See [the Supervisor and Sha contracts](#supervisor-and-sha-architectural-contracts)
for the separate reference and latency-variation results.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-sha-stateen EXPERIMENTAL_SHA_STATEEN=1 \
  EXPERIMENTAL_H_G_TLB=1 OBJ_DIR=build/sha/obj \
  TEST_BUILD_DIR=build/sha/test TEST_OUT=build/sha/results
```

### Experimental H with Svinval and Sstc

When H and Svinval are enabled together, `HINVAL.VVMA` and
`HINVAL.GVMA` use the corresponding HFENCE ordering, privilege checks
and conservative full invalidation path. The `retry_hinval` fixture
repairs a G-stage mapping and uses the ordered HINVAL sequence before
retrying the guest load.

When H and Sstc are both enabled, VS accesses `vstimecmp` through
`stimecmp` if the machine and hypervisor environment and counter-enable
bits allow it. The timer compares guest time, including `htimedelta`.
The live pending bit is combined with the independently injectable
`hvip.VSTIP` bit. The `vstimer` fixture checks both hypervisor gates,
direct guest interrupt delivery and that writing `hip` cannot latch
a live compare interrupt into `hvip`. Both new fixtures pass in
Verilator, Spike and Sail 0.16.

The integrated opt-in build passes **40/40** directed tests across H,
Svinval, virtual Sstc and state-enable suites. The nested and timer
regressions also pass **15/15** with RAM response latency of 3–12 cycles
and up to 7 cycles of request backpressure (seed 23). The separate
default RV64 directed build passes **24/24**.

The later RVA23 discovery replay also runs the virtual timer with
`htimedelta` set to `0x100000`, `0xffffffff` and `0xffffffffffffffff`.
The latter two cover carry across the low 32 bits and addition modulo
2^64. The VS `time` read must lie between two HS physical-time reads
after applying the same offset. Each ELF also exercises compare-driven
VS interrupt delivery and the hypervisor counter and environment gates.
It also clears the compare and software-injection sources in both orders
and checks that `hip.VSTIP` remains set until the last source is cleared.
All three pass on the post-MXR discovery build with normal RAM and again
with seed-177 delayed RAM. The identical ELFs pass pinned Sail 0.16.
This does not cover every interrupt ordering or offset change in flight.
The three additional `-hs` variants deliver an active guest compare
interrupt to HS when `hideleg.VSTI` is clear and the host enables it
through `hie`, leaving guest SIE clear. The host observes interrupt
cause 6 and checks the guest resume PC and recorded prior privilege.
The delegated variants still deliver cause 5 to VS. In a seventh
case, an HS software interrupt and a guest virtual timer interrupt
are pending together on guest entry. HS handles the software
interrupt (cause 1) before the virtual timer interrupt (cause 6).
All seven pass on normal RAM, seed-177 delayed RAM and pinned Sail
0.16. This is one priority pairing, not a complete interrupt matrix.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-h-bare test-rv64-h-vs-sv39 test-rv64-h-g-sv39x4 \
  test-rv64-h-vmem test-rv64-h-sstc test-rv64-sha-stateen \
  EXPERIMENTAL_SHA_STATEEN=1 EXPERIMENTAL_H_G_TLB=1 EXPERIMENTAL_SVINVAL=1 \
  EXPERIMENTAL_SSTC=1 EXPERIMENTAL_ZICCLSM=1 OBJ_DIR=build/h-full/obj \
  TEST_BUILD_DIR=build/h-full/test TEST_OUT=build/h-full/results
```

### Upstream H ACT4 probe

The `rv64hprobe` profile selects the pinned upstream RV64 Sv39/Sv39x4
H fixtures and the two H/Svinval fixtures for Sv39x4 and guest VTVM.
The reference models fault-on-clear A/D (`Svade`), VMIDLEN=0 and
GEILEN=0, with Sv39 as the only paged VS-stage mode. Cross-page data
access is enabled on the DUT. No upstream test sources are patched.
The pinned run passes **25/25** (23 Sv39/Sv39x4 and two H/Svinval ELFs).

```sh
ACT4_PROFILE=rv64hprobe bash tools/run-act4.sh
```

This probe checks a selected subset of the architecture. It does not
establish full H, Sha, or RVA23S64 conformance, hardware KVM operation,
or FPGA operation with H. The DUT does not advertise H in `misa`.

## Combined RV64 verification

`EXPERIMENTAL_RVA23_INTEGRATION=1` builds one opt-in simulator with
the scalar development configuration, vector integer/FP/memory paths,
64-byte cache blocks, and H, guest TLB and state-enable CSRs. It is
not an RVA23S64 declaration. The default and DE0-CV configurations
do not select this option.

```sh
bash tools/setup-hardfloat.sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 EXPERIMENTAL_RVA23_INTEGRATION=1 DCACHE_LINE_COUNT=512 \
    DCACHE_STORE_BUFFER_DEPTH=8 OBJ_DIR=build/rv64-integration/obj \
    TEST_BUILD_DIR=build/rv64-integration/test TEST_OUT=build/rv64-integration/results \
    test-rv64-directed test-rv64-rva23-dev test-rv64-h-bare test-rv64-h-vs-sv39 \
    test-rv64-h-g-sv39x4 test-rv64-h-vmem test-rv64-h-cbo test-rv64-h-sstc test-rv64-sha-stateen \
    test-rv64-vector-cfg test-rv64-vector-int test-rv64-vector-ldst test-rv64-vector-fp
```

The new guest pointer-masking cases check normal VS and VU accesses,
the explicit HS-to-VS and HS-to-VU data paths, host U-mode access with
`HUPMM`, and the unmasked HLVX path. Reserved PMM encodings read back as a
legal value. The nested fixtures check that denied second-stage
accesses report the guest physical address to HS, while a delegated VS
fault updates the guest's `vstval` without corrupting HS state.

**140/140** directed cases pass with the combined configuration, including
the new guest `henvcfg` cache-operation permission case. With guest
permissions disabled, a VS cache operation traps and cannot modify RAM.
Enabling it and retrying lets the operation complete. The five new
pointer-masking and trap-value ELFs also pass in Sail 0.16 and Spike.
The default non-H configuration passes **28/28** directed cases.
A combined build with seeded RAM latency (3–12 cycles) and request
backpressure (0–7 cycles, seed 23) passes **61/61** selected nested
translation, guest access, virtual timer, CBO and vector memory cases.

Three directed frontend cases map different instructions at the same
virtual address. If the old fetch-side branch prediction does not match
the current instruction boundary and opcode, the frontend keeps the
decoded instruction and refetches at its fallthrough. This covers a
non-branch at the predicted address and a prediction into the second
half of a 32-bit instruction, including one split across fetch blocks.
All three fail on the earlier RTL, pass on the new RTL and pass on
Spike. They also pass with three seeded RAM delay schedules. The
median, multiply and vvadd tests retire the same instructions in the
same cycles in the before/after comparison on the H simulator.

Replay saved upstream fixtures on the same simulator with
`ACT4_SIM=build/rv64-integration/obj/sim bash tools/run-act4.sh --replay RUN_DIR`.
The ELF hashes, actual executable hash, simulator flags and boot ROM
are recorded. Replays use the recorded test timeout unless
`TEST_TIMEOUT` is specified. For a simulator with state-enable CSRs the ACT4 ROM sets
the initial ENVCFG permission expected by the existing references.
That setup does not change the upstream ELFs. The separate state-enable
tests start from reset and explicitly test refusal as well as permission.
The [combined Linux fixture](LINUX_SETUP.md#kvm-and-rvv-on-the-same-simulator)
can use the same executable.

After the frontend fix, simulator builds with the combined profile replayed
the vector integer **822/822**, the additional SEW=64 **9/9**, the vector FP
**167/167**, the Zvfhmin probe **2/2**, and the vector memory fixtures
**930/930** for EEW 8/16/64 and **310/310** for EEW 32. These are pinned
replays, not an exhaustive vector conformance suite.

The unchanged ordinary Linux, Linux RVV and KVM boot images all passed
on the same repaired combined simulator executable. The ordinary boot reached
`BUSYBOX-TEST-PASS`. The RVV boot checked compiler-generated arithmetic,
two-task context switching and signal return, and reached `RVV-TEST-PASS`.
The KVM replay passed the host API/MMIO probe and the two-VM vector-context
check, then booted a Linux guest through its own `BUSYBOX-TEST-PASS`
and the host runner's `KVM-GUEST-SMOKE-PASS`. The
[KVM smoke test](LINUX_SETUP.md#experimental-linux-kvm-smoke-test) separately
records the fix verification using the image that originally failed. To
run the RVV workload using a combined executable rather than building a
vector-only simulator:

```sh
RVV_SIM=build/rv64-integration/obj/sim RVV_TIMEOUT=5400 bash tools/test-linux-rvv.sh
```

The older standalone H reference replays **25/25** with the combined
simulator. The older scalar corpus expects a non-H/non-V reference and
an external interrupt injection device. The matching scalar simulator
replays **848/851** after the frontend fix, with the same three PMP
instruction-boundary failures. Replaying that scalar corpus with H/V
enabled is a configuration-mismatched check. It returned **839/851**,
including all **35** interrupt cases. For example, the scalar reference
expects the vector state in `sstatus` to be read-only zero.

### Combined memory-ordering regression

With the AMO/DMA interlock, the combined build replays **140/140**
in the directed command above. The additional clean and delayed
regressions each pass **46/46** directed cases. The selected
suites cover 30 vector load/store cases, ten guest PBMT cases, four
guest-counter cases, one virtual timer case and one Sha state-enable
case. Vector cases include address misalignment, page faults and restart,
PMP denial, unmapped space, and PBMT I/O. They do not cover all platform
memory types or all vector and interrupt combinations. The independent
vector memory/timer probe also passes all eight schedules again.

The pinned Supervisor 1.13/Sha fixture replays **93/93 → 93/93** on the
interrupt-enabled build with equal firmware and ELF hashes. This does
not change the advertised supervisor version of the default target.

The unchanged plain Linux, RVV Linux and KVM images also pass on one
simulator of this AMO/DMA RTL revision, including the guest's
`BUSYBOX-TEST-PASS` and the host's `KVM-GUEST-SMOKE-PASS`. The pinned
full-vector ACT4 replay on the same executable finishes 2,301/2,301
with exit code zero. This result is for the existing integrated
configuration and does not qualify the later discovery configuration.

### Opt-in Linux ISA discovery candidate

`EXPERIMENTAL_RVA23_DISCOVERY=1` is a separate simulator configuration
with the existing integration flags and 64-byte blocks. It exposes
`misa.V` on that configuration only and selects a matching standalone
Linux device tree. The DT describes V, F/D, Zba/Zbb/Zbs, Zicbom and
Zicboz, including the two 64-byte CBO size properties. It is not a full
RVA23S64 declaration. The standard, previous integration and DE0-CV
builds keep their existing behavior and metadata.

The directed smoke checks `misa`, vector status and `vlenb` on the
candidate and verifies that the baseline leaves V clear and traps the
vector CSR read. A separate DT check compares the recorded simulator
build flags, declared extensions and CBO geometry. It rejects a
candidate DT paired with the baseline, a mismatching block size, or a
missing required declaration. The new directed groups pass **38/38**
on the candidate and **29/29** on the baseline, including existing
vector memory or scalar regressions respectively. The fixed Supervisor
1.13/Sha ACT4 subset replays **93/93 → 93/93** on the candidate's
separate interrupt-enabled simulator. The same pinned full-V ELF corpus
replays **2,301/2,301** with exit code zero on the candidate with V
advertised. The [PMA ACT4 subset](#main-memory-and-trap-value-audit)
also replays **8/8** against the candidate using the same eight
verified test ELFs and boot ROM. The directed trap-value and
counter-access checks below pass on the normal candidate, which also
passes the **140/140**
combined directed cases. This reuses 139 unchanged ELFs and selects the
candidate-specific vector-configuration ELF that expects `misa.V` to be
set. The firmware and executable hashes are checked before and after.

The [scalar and vector timing probes](#scalar-zkt-timing-regression) pass
on the normal candidate without injected RAM delay. The scalar probe
covers 64 encodings with 64 operand pairs. The vector probe covers
223/227/231/159 encodings at SEW 8/16/32/64 with 16 operand pairs per
encoding. The widening add/sub control also passes. These are
comparisons of sampled retirement timing and not a full Zkt or Zvkt
guarantee.

The normal candidate does not instantiate the RAM delay shim.
Delay-specific runs use a separate build with `RAM_LATENCY_SHIM=1` and
require the simulator's startup log to report the requested schedule.
Merely passing the `+RAM_SHIM_*` options to the normal candidate does
not establish a result under delayed memory. A negative control runs an
otherwise passing LR.D case with delay options and the normal simulator;
the harness rejects it for the missing schedule marker.

With the separate shim build, the scalar and SEW 8/16/32/64 timing
probes match between operand streams under both tested latency schedules
(seeds 23 and 89, 5–28 cycles of extra response delay, up to seven cycles
of request backpressure and periodic wait windows). The widening
add/sub control also matches. Compared with the normal build, identical
fixed-stream scalar and SEW=8 binaries retire the same sequences at
later cycles, independently confirming that the delays reached the
tested memory path. All **43/43** directed base, trap-value, HPM,
virtual-timer and state-enable cases also pass on the shim build with
seed 89.

```sh
bash tools/setup-hardfloat.sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 EXPERIMENTAL_RVA23_DISCOVERY=1 \
  OBJ_DIR=build/isa-discovery/candidate/obj TEST_BUILD_DIR=build/isa-discovery/candidate/test \
  TEST_OUT=build/isa-discovery/candidate/results test-rva23-discovery test-rv64-vector-cfg

docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 OBJ_DIR=build/isa-discovery/baseline/obj TEST_BUILD_DIR=build/isa-discovery/baseline/test \
  TEST_OUT=build/isa-discovery/baseline/results test-rva23-discovery
```

The Linux comparison uses the **same** vector/CBO-enabled Linux 6.12
kernel on each side with separate DTs and initramfs. The candidate
checks the V HWCAP and V/B/Zicboz hwprobe results, runs representative
Zba/Zbb/Zbs operations, and verifies that a `cbo.zero` issued at an
interior address clears exactly 64 bytes without modifying adjacent
words. It then runs the ordinary RVV C, context and signal regression.
The baseline checks that Linux sees C but does not expose V, B or
Zicboz. Zicbom has a separate directed privilege test and is not
reported as a userspace hwprobe bit by this fixture.

```sh
RVV_DISCOVERY=1 RVV_TIMEOUT=7200 bash tools/test-linux-rvv.sh
```

Set `RVV_SIM` and `RVV_NEGATIVE_SIM` to reuse the two simulator binaries.
The monitor requires the expected capability marker in addition to the
usual RVV pass marker and verifies the input artifacts in each run.
Both Linux probes passed on the same kernel build. The candidate
reported the expected capabilities, zeroed exactly the measured block,
and completed the RVV workload including task context and signal
return. The baseline reported C but no V/B/Zicboz. Those checks boot
Linux directly, independently of the KVM check below.

#### Full KVM guest boot on the discovery candidate

After the guest cache-management exception and Zawrs timeout fixes,
the same pinned normal discovery executable completed all four replays:

| Replay | Result |
| --- | --- |
| Full-V ACT4 | **2,301/2,301** pinned ELFs |
| Standalone Linux/RVV | ISA discovery, C workload, task context and signal round trips PASS |
| Standalone Linux Supm | **61/61** upstream userspace cases |
| KVM | Host smoke, guest vector context, Linux guest and BusyBox PASS |

The three Linux replays used their previously saved ROM and RAM images.
The executable hashes matched across them, and the input hashes matched
before and after each replay. The full KVM run took 3 h 14 min in the
recorded environment.

The same candidate simulator executable also passes the full KVM smoke
run with the unchanged firmware and RAM image from the prior integrated
run. The runner checks the host API and MMIO path, switches between the
host and two guest vector contexts, and then boots a Linux 6.12 guest.
The guest completed the BusyBox file and command tests
(`BUSYBOX-TEST-PASS`), the host emitted `KVM-GUEST-SMOKE-PASS`, and the
run exited successfully. The simulator, ROM and RAM image hashes matched
before and after the run. This qualifies that saved single-hart fixture,
not the full hypervisor architecture or FPGA operation. See the
[replay command](LINUX_SETUP.md#replay-kvm-on-the-discovery-candidate).

#### Core ACT4 with the discovery reference

`rv64discoverycore` generates the I, M, Zicsr, Zicntr and Zifencei
fixtures with H and full V enabled in the Sail reference. It does not
reuse the older scalar-only fixtures, which assume H and V are absent
and can therefore expect different CSR values. The harness verifies that
every generated RV64I case is selected and rejects a simulator without
the discovery flag or 64-byte cache blocks.

Against the discovery simulator, the pinned corpus passes **73/73**
(51 I, 13 M, six Zicsr, two Zicntr and one Zifencei). All 73 generated
RV64I case names match the selected ELF list. This is a core subset, not
a substitute for the remaining scalar and supervisor coverage.

```sh
ACT4_PROFILE=rv64discoverycore \
  ACT4_SIM=build/isa-discovery/candidate/obj/sim \
  TEST_TIMEOUT=45 bash tools/run-act4.sh
```

#### Floating-point and atomic ACT4 with the discovery reference

`rv64discoveryfpatomic` uses the same Sail model as the core probe with
H and full V enabled. It generates the F, D, Zcd, Zaamo and Zalrsc suites
from the pinned upstream test plans and checks that every generated RV64
case was selected. The same discovery executable used for KVM passes
**226/226** on that corpus.

| Suite | Passed / selected |
| --- | ---: |
| F | 84 / 84 |
| D | 116 / 116 |
| Zcd | 4 / 4 |
| Zaamo | 18 / 18 |
| Zalrsc | 4 / 4 |

```sh
ACT4_PROFILE=rv64discoveryfpatomic \
  ACT4_SIM=build/isa-discovery/candidate/obj/sim \
  TEST_TIMEOUT=45 bash tools/run-act4.sh
```

The normal candidate also matches Spike on 28,521 FP result/flag pairs
per seed for two seeds, including 13,020 conversions per seed. The
second seed also passes when rerun on the separate shim build with the
verified seed-89 memory schedule. The complete **226/226** ACT4 corpus
also replays unchanged under that schedule on the shim build, including
all 18 Zaamo and four Zalrsc cases. These checks do not replace FP
context-switch coverage or prove LR/SC forward progress across the full
platform.

#### Privileged memory and counter ACT4 with the discovery reference

`rv64discoverypriv` uses the same H/V-enabled Sail reference as the core
and FP/atomic probes. It generates Svinval, Svnapot, Svpbmt, Sscofpmf
and Ssnpm tests. Of 123 generated sources, 26 explicitly require
Sv32, Sv48, Sv57 or a corresponding unsupported guest translation mode.
The selection audit reads those requirements from the source headers,
independently verifies that all 97 applicable cases have ELFs, and
records the inapplicable cases and reasons separately.

| Suite | Passed / applicable |
| --- | ---: |
| Svinval | 6 / 6 |
| Svnapot | 7 / 7 |
| Svpbmt | 6 / 6 |
| Sscofpmf | 26 / 26 |
| Ssnpm | 52 / 52 |
| Total | 97 / 97 |

The original result was 93/97. The four failures exercised VS/VU with
pointer masking disabled or set to 7 bits. The reference trace showed a
wrong exception class from cache management, not incorrect pointer
masking. The load/store unit now preserves guest-page faults when
converting the shared address-translation result to a cache-management
exception. The permission check is unchanged. The same 97 ELFs pass
with and without the verified seed-89 RAM delay. The five earlier
development cases and ten directed host/guest PBMT cases complement
the upstream corpus.

```sh
ACT4_PROFILE=rv64discoverypriv \
  ACT4_SIM=build/isa-discovery/candidate/obj/sim \
  TEST_TIMEOUT=45 bash tools/run-act4.sh
```

#### Additional scalar ACT4 suites on the combined reference

`rv64discoveryscalar` runs the compressed instruction and hint suites,
Zba/Zbb/Zbs, Zfhmin, Zfa, Zicond, Zimop/Zcmop and the cache-block
operations with the same H/V-enabled reference. All **190/190**
applicable ELFs pass. The independent manifest audit records 17 of
207 generated cases as inapplicable because their headers require full
Zfh or Zvfh, neither of which is implemented. The minimum half-precision
extensions are not excluded.

```sh
ACT4_PROFILE=rv64discoveryscalar \
  ACT4_SIM=build/isa-discovery/candidate/obj/sim \
  TEST_TIMEOUT=45 bash tools/run-act4.sh
```

#### Additional Supervisor 1.13 and exception checks

`rv64discoverysupervisor` extends the H/V-enabled fixture with the
Supervisor tests, the upstream Exceptions group, Sstvala, Ssu64xl,
Sscounterenw, Svade and Zawrs. The audit selects **54 of 60**
generated cases. The other six explicitly require Sv32, Sv48 or Sv57.
The interrupt-enabled candidate passes **54/54** after correcting
guest `WRS.NTO` timeout handling. Before the correction, the same
simulator configuration passed 53/54. The updated timeout keeps
machine TW precedence, applies VTW in VS and VU and leaves the
no-reservation completion and WRS.STO paths unchanged. The previous
Supervisor/Sha fixture also replays **93/93** on the updated,
separate IRQ build.

```sh
ACT4_PROFILE=rv64discoverysupervisor ACT4_EXT_IRQ=1 \
  ACT4_SIM=build/isa-discovery/irq/obj/sim \
  TEST_TIMEOUT=60 bash tools/run-act4.sh
```

Build the IRQ simulator with `EXPERIMENTAL_RVA23_DISCOVERY=1`, the
same cache configuration, and `ACT4_EXT_IRQ=1`. The normal Linux candidate does not use this test-only
interrupt injection path.

#### Supervisor and Sha architectural contracts

The Svade contract checks the page-table entry in memory before any
software repair, the exception class and the reported virtual
address and instruction PC, then requires a successful retry after
software sets A/D. For stores it also checks that the destination has
not changed before repair. These are tests on the opt-in discovery
simulator, not a new software-visible capability declaration.

| Case group | Checks |
| --- | --- |
| HS Sv39 | 4 fixtures: A-clear instruction fetch, A-clear load, D-clear store after a successful read, and A-clear store with D set. Ordinary page faults report the original address through the HS bank. |
| VS stage, delegated into VS | The same 4 access types through two-stage translation. The guest handler receives the VS page-fault class and exact guest virtual address, reads the unchanged leaf through its own mapping, repairs it, and retries. |
| Explicit G stage | The same 4 access types with the fault at the G-stage leaf. The HS handler checks the guest-page-fault class, the original guest virtual address and the shifted guest physical address. |
| Implicit G stage | 1 A-clear G-stage mapping for a VS page-table read. The HS handler checks the instruction guest-page fault, the guest physical address of the table entry and the implicit-read instruction indication. In the other guest cases the G mapping of the root table has D clear, stays unchanged, and permits table reads. |
| Direct traps | HS and VS trap-vector bases are at address offset 4 modulo 8. The fixtures check CSR readback and exercise actual trap delivery at those addresses. |
| State Enable | 2 fixtures retain the M/H denial cases and exercise independent writable H gates in all four banks, followed by legal HS and VS access to the S banks. The comparison limits the M/H writes to the supported shared controls. |

The discovery simulator passes **13/13 Svade** and **2/2 State
Enable** fixtures both with normal RAM and with the seed-89 delay.
The same ELFs pass **13/13** on the pinned Spike with `Svade` and
**2/2** with `Smstateen`. The existing guest translation suites
replay **15/15** nested G-stage and **4/4** VS-stage cases on each
simulator. As a checker control, changing only the expected HS fault
address caused the directed fixture to fail with its explicit failure
marker. The fixtures do not cover every supervisor exception class,
page size, or optional state controlled by State Enable.

```sh
make test-rv64-svade-contract test-rv64-sha-stateen \
  EXPERIMENTAL_RVA23_DISCOVERY=1 DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8
```

For an independent replay, the build-only targets are
`build-rv64-svade-contract-tests` and `build-rv64-sha-stateen-tests`.
Use the matching Spike configurations `rv64imach_zicsr_zifencei_svade`
or `rv64imach_zicsr_zifencei_smstateen`, `--priv=msu` and
`-m0x80000000:0x08000000`. The result is the `tohost` success value,
not merely a zero exit code from a simulator with an instruction
limit.

#### Memory trap values and live translation-mode changes

The `rv64-tval-memory` fixture runs six checks in each of six
contexts. HS, U, VS and VU exercise native or delegated supervisor
traps, with two additional cases routing VS and VU traps to HS.
Each context checks instruction, load and store access faults and
the original address from misaligned LR, SC and AMO instructions.
The allowed atomic fault classification can be address misaligned
or access fault, but the original address and saved PC must match.
A faulting operation must not overwrite its destination register.
The fixture also checks the nearby backing data, preservation of
the HS trap bank for traps delegated to VS, and SPV/GVA and zero
`htval` for these non-guest-page faults routed to HS.

The `rv64-translation-modes` fixture runs four scenarios: HS
`satp`, VS `satp` with G-stage Bare, HS-managed `hgatp`
with VS-stage Bare, and VS `satp` with an active G stage. The
same virtual address reaches different pre-initialized locations
as the mode changes. Each location has different data and a
different returning routine, so both a load and an instruction
fetch must observe the change, including after switching back.
There are no table changes or translation fences between the
`satp.MODE` transitions. The `hgatp` transitions use
`HFENCE.GVMA`.

Both suites pass **6/6** and **4/4**, respectively, on the normal
discovery simulator, its seed-89 delay build, and the pinned
Spike using the same ELFs. With C enabled, instruction addresses
have 16-bit alignment, so this fixture does not attempt an
instruction-address-misaligned case. The CPU has no hardware
debug-trigger module in this configuration. These results do
not cover all exceptions or every possible page-table geometry.

```sh
make test-rv64-tval-memory test-rv64-translation-modes \
  EXPERIMENTAL_RVA23_DISCOVERY=1 DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8
```

#### Candidate memory and timing evidence

A separate 64-byte-block UVM harness passes the **12/12** PMA scenarios
and **16/16** LR/SC scenarios with fixed or seeded RAM stalls. The
patched discovery simulator also replays the upstream PMA corpus
(**8/8**), the base ACT4 slice (**73/73**) and the FP/atomic slice
(**226/226**). The default simulator passes **28/28** directed cases.
The PMA results are checks of specific instruction reads, atomic
operations, reservations and interference schedules. They do not
establish coherence or progress for every platform agent or address.

The shim-enabled discovery build additionally matches sampled vector
retirement timestamps for e8/m1/VL=3, e32/m2/VL=3 and e64/m1/VL=2
(**223**, **231** and **159** encodings, 16 operand pairs each).
The first two layouts exercise tail data. All three use the same
verified seed-89 delay. The probes hold control inputs fixed across
each comparison and vary operand data. They are not a full Zkt/Zvkt
guarantee. The discovery DT is unchanged, and the checker rejects
an unexpected profile, Sha, Supm or timing guarantee declaration.

#### Discovery qualification follow-up

The four software replays above are the baseline. The simulator
executables were reused without rebuilding for the follow-up:

| Check | Result and scope |
| --- | --- |
| Scalar Zkt inventory and trace | **62** applicable RV64 I/M/C/Zbb mnemonics for this configuration plus both Zicond forms as supplemental checks. Each of the 64 encodings passed 64 operand-pair comparisons without injected delay and with each of two verified RAM delay schedules. The Zbb `zext.h` case covers the zero-`rs2` `packw` encoding only. Division, optional scalar crypto and generic PACKW are not part of this result. |
| Multiply completion | Yosys 0.33 checked the unmodified 64-bit iterative multiplier leaf over **70 steps** with a single request after reset. Two instances with independently arbitrary operands had the same validity schedule and asserted completion at the expected point. An intentionally wrong completion expectation was rejected. This is a bounded unit proof, not a pipeline or physical timing proof. |
| Added Zvkt samples | Compare, gather (including EI16), slide and move forms pass a fixed-data vs varied-data comparison at SEW 8/16/32/64 (**56, 56, 60, 60** forms, 16 pairs each). The matrix includes four tail/mask policy combinations, fixed control operands and FP slide forms where exercised at SEW 32/64. |
| Isolated Zvkt data | Separate `vadd.vv` runs change only a sampled tail element or masked element while holding active inputs fixed. The probe observes changes in both excluded inputs and checks the active result is 12 in both streams. Both 16-pair runs produce matching retirement schedules. |
| PMA window samples | **4/4** scratch windows pass with and without seed-89 delay. The tests exercise three misaligned widths across a cache-block boundary, aligned instruction fetch, aligned word/doubleword AMOs and a short LR/SC loop. |
| Directed privilege, memory and FP | **40/40** each on the normal and verified seed-89 builds. Includes cross-page scalar/FP accesses, trap-value reporting, HPM and guest-counter permissions, guest timers, cache maintenance, PBMT and FP state. The PBMT bus-trace check also passes on both builds. |
| Posted stores and FENCE.I | **6/6** hit/miss runs pass with no injected delay, a fixed 40-cycle delay and seed 89. Every run covers all 16 word offsets in a 64-byte block. In the four shim traces the post-fence refetch does not overtake the RAM write. The default 32-byte hit/miss binaries remain byte-for-byte unchanged. |

Checker controls reject altered cycles/opcodes, lost or unobserved
trace events, unvaried input checks, and a shim executable supplied as
the normal executable. The sampled timing comparisons do not establish
latency independence across all pipeline states, legal vector
configurations, physical timing, or the complete Zkt/Zvkt requirements.
The RAM tests are single-hart samples, not a proof for other agents or
for LR/SC progress under arbitrary interference.

Use the existing [discovery build flags](#opt-in-linux-isa-discovery-candidate)
with separate normal and `RAM_LATENCY_SHIM=1` build directories.
Inside the Verilator toolchain container, point the replay scripts at
those prebuilt executables and the bare-metal boot ROM. Use a ROM
matched to the simulator: the SHA-stateen ACT4 setup ROM is not the
default non-Sha ROM. The default scalar timing probe and the existing
e8 vector timing/widening probe both still pass with their matching
ROMs. The FENCE.I test also needs the pinned riscv-tests environment
used by the older posted-store test.

```sh
bash tools/replay-discovery-timing.sh NORMAL_SIM SHIM_SIM BOOTROM_HEX BUILD_OUT/timing
bash tools/replay-discovery-fence-i.sh NORMAL_SIM SHIM_SIM BOOTROM_HEX BUILD_OUT/fence
python3 tools/prove-mulunit-latency.py BUILD_OUT/mul-formal
```

The optional proof command uses Yosys. To run the memory-window fixture
alone, use `make test-rv64-pma-windows` with the normal discovery
configuration. None of these checks changes software-visible ISA
declarations or the DE0-CV configuration.

#### Pipeline and platform acceptance evidence

The new pipeline observer is simulation-only and records accepted
instruction positions and cycles, not operand or result data. It does
not change synthesis or the underlying CPU behavior. The existing
Linux/KVM/ACT4 baseline is kept pinned separately. With the observer
disabled, the ordinary discovery, scalar and vector directed suites
passed **78/78** on the new simulator. The pinned core and privileged
memory/counter ACT4 fixtures also replayed **73/73** and **97/97**.

- **Scalar Zkt** – all 64 sampled forms have identical ID, EX, MEM and
  retirement schedules with normal RAM and with verified seed-89 RAM
  stalls. This includes dependent consumers and the multiplier
  request/completion events. Additional tests vary destination aliases
  (first source, second source or x0 for the noncompressed forms) and
  use the largest immediate shift amounts.
- **Multiplier control proof** – Yosys induction on the production
  64-bit multiplier state machine proves the completion schedule for
  arbitrary operand and request sequences after reset. The independent
  countdown model includes requests arriving while busy. A cover
  witness reaches two completions, and the earlier bounded test still
  rejects the deliberately incorrect completion cycle. Both scalar and
  vector multiply use this leaf. This is not an inductive proof of
  either enclosing pipeline.
- **Vector Zvkt** – the combined probe inventory checks **279, 283,
  291 and 219** applicable masked/unmasked forms at SEW 8/16/32/64
  respectively. Matching accepted stages and retirement were observed
  for both streams in each sampled layout. An additional **44** runs
  cover six masked/unmasked forms at VL=1 and VLMAX for the **22**
  required integer/fractional SEW/LMUL pairs. The short-vector probe
  tests `vstart=1` and the reset of `vstart` after execution. Four
  arithmetic/logical forms also pass isolated tail and masked-data
  comparisons, with checked active results.
- **Main-memory PMA and hardware page-table reads** – **5/5** with
  normal RAM and **5/5** with seed-89 delay. At four RAM locations the
  fixture executes all nine word and doubleword AMOs, short word and
  doubleword LR/SC loops, cross-block scalar accesses, aligned
  instruction fetch and a hardware Sv39 walk whose root is in that
  location. The fifth checks two pairs of distinct locations separated
  by 64 MiB, for simultaneous data storage and instruction fetch.
- **Supervisor and Sha** – **49/49** directed guest mode, two-stage
  translation, pointer masking and state-enable cases pass on each of
  the normal and shim builds. The additional CSR contract test passes
  on both. It covers direct vector-base readback in both banks, Bare
  and Sv39/x4 mode readback, the four implemented HPM-enable bits, UXLEN
  and both supervisor execution-environment ECALL transitions. The five
  PMA ELFs and the original CSR contract ELF also passed unchanged on
  the separately pinned Spike 1.1.1-dev reference with the matching
  memory/ISA setup. The expanded CSR contract passes on discovery RAM
  with and without the seed-89 delay. It checks distinct host/guest
  vector bases and VS/G-stage root readback, initializes each of the
  candidate's four nonconstant HPM counters, checks their values from
  HS, and walks complementary bit patterns through both enable banks
  using CSR write, set and clear. The pinned Spike configuration does
  not reproduce the nonconstant counter requirement: its first
  `mhpmcounter3` write/read comparison differs. The expanded fixture is
  therefore not counted as a matching Spike result.

To reproduce with the matching simulator pair and bare-metal ROM:

```sh
bash tools/replay-discovery-stage-timing.sh NORMAL_SIM SHIM_SIM BOOTROM_HEX BUILD_OUT
python3 tools/prove-mulunit-latency.py BUILD_OUT/mul-formal --induct
```

Use the discovery build configuration with `test-rv64-pma-windows`
and `test-rv64-s64-csr-contract` for the additional architectural cases.

These results are sufficient to distinguish the completed replay
matrix from unresolved profile claims. The timing probes sample legal
encodings, operand pairs and public configurations; they do not
establish data-independent execution latency for all pipeline and
vector states. The memory results do not prove platform-wide coherence
or progress for other masters. The broader supervisor/guest
architectural scope also remains separate from the tested cases. No
new software-visible ISA claims are enabled.

#### Scalar timing with public frontend redirects

The redirect replay places an alternating conditional branch at the
end of a 64-byte instruction block, with both paths leading to the
operation in the next block. The loop counter, not operand data,
chooses the public branch outcome. For each of the 64 scalar forms
(62 applicable Zkt and two supplemental Zicond forms), it compares
32 operand pairs with dependent consumers. The checker verifies the
expected taken/fall-through address per occurrence and requires
real redirects, fetch requests, fetch-block and issue events. It
compares frontend control and cycles, the accepted pipeline stages
and retirement. The frontend comparison does not use raw fetch data.

| RAM configuration | Resolved public branches and EX redirects | Matching frontend events | Matching retirement timestamps |
| --- | --- | --- | --- |
| Normal | 2,048 branches, 709 redirects | 134,148 | 65,074 |
| Seed-89 delay | 2,048 branches, 709 redirects | 134,122 | 65,078 |

Each comparison also matched 6,464 accepted stage events. The
normal and delayed builds are compared against their own unchanged
memory schedule. These are end-to-end samples with fixed public
control, not an all-input Zkt proof or a physical timing claim.

```sh
bash tools/replay-discovery-stage-timing.sh NORMAL_SIM SHIM_SIM BOOTROM_HEX BUILD_OUT redirects
```

#### Inductive control and RAM contracts

The following Yosys proofs use live RTL extracted during lowering. They
add verification-only observation ports and do not change the simulator,
FPGA or software discovery. Each sequential contract passes temporal induction and
has a reachable cover witness. Operand values or bus backpressure are
symbolic where noted below.

| Contract | Property checked | Boundary of the result |
| --- | --- | --- |
| `multiply` | Actual scalar multiply wrapper and iterative multiplier match an independent completion countdown for arbitrary operands and request timing, including requests while busy. | Multiplication including W operations, not division or retirement. |
| `scalar-issue` | With the same public decode, dependency, trap and downstream inputs, changing operands cannot change EX issue/handoff, hazard or MDU control timing. | The extracted EX control does not cover fetch, redirects, result-dependent behavior outside EX or the full path to retirement. |
| `scalar-retire` | The live MEM/WB FIFOs, MEM handoff, integer retirement and architectural GPR write control match a two-slot scoreboard. Independent integer payloads do not change acceptance, retirement, GPR write timing or the selected destination. The witness reaches stall, flush, suppressed trap retirement and a GPR write with differing data. | The two runs share arbitrary upstream offers, decoded write/destination metadata, MEM stalls and trap/flush controls. Their production generation, FP writeback, memory responses and frontend are outside this proof. |
| `vector` | Within the modeled arithmetic classes, changing data operands cannot change lane/element progress, illegal/done timing, iterative lane-multiply timing, or the vector-register write events and destinations. | The actual scheduler, multiplier, and register-write control paths are used with abstract read snapshots. Division, compression, iterative FP, load/store, stored result bits and CPU-level retirement are outside this proof. |
| `arbiter` | CPU-priority RAM arbitration preserves accepted address, data and byte mask, allows one transaction in flight and returns each response only to its recorded owner, even as offers and hold change. | A local request/response contract, not cache coherence or RAM response progress. |
| `zaamo` | Between an accepted CPU Zaamo read and its corresponding write, the directly composed CPU atomic unit and RAM arbiter never accept a DMA write to the same eight-byte beat. The CPU write is to that beat. | Aligned RAM AMOs only. The proof does not verify their arithmetic, all SoC ordering, or eventual completion. |
| `lrsc` | The reservation clears after explicit invalidation or a DMA write event on its beat. With no new CPU request or invalidation, an idle reservation persists, including across a neighboring-beat write. | Local reservation behavior, with binary-state induction and a separate 12-step reset check with explicit undefined tracking. This is not an eventual SC-success proof. |

The separate `aligned-fetch` check uses SAT on the live 16-bit parcel,
32-bit word and compressed-length selectors. For an arbitrary 64-bit
FIFO beat, every naturally aligned parcel and word comes from the
corresponding bits of that one beat. Cover checks reach the last
compressed parcel and the upper naturally aligned word. A negative
control changing only the upper word selector in the generated RTL
fails. This begins at the fetch FIFO, so it does not prove how RAM or
cache refill formed the beat, or cover unaligned 32-bit instructions.

The `ram-map` SAT check uses the production decoder, RAM word-index
selection, load/store classification and fetch PMA predicate. It checks
the complete bounded 128 MiB discovery aperture, uniqueness of routed
RAM word indices, and the isolated test mailbox overlay. This audit
bounds the address-map claim, not ordering, cache coherence or progress.

The `vector` miter records the clock and destination selected at each
original register-write statement, including the bit index for a
single-bit destination. Holding the public vector configuration and
lane-enable bit fixed still allows independent data operand snapshots.
The `vslideup/down.vx` scalar offset is also shared as specified by
[Zvkt](https://docs.riscv.org/reference/isa/v20240411/unpriv/vector-crypto.html#_zvkt_vector_data_independent_execution_latency).
This does not couple the scalar data inserted by `vslide1up/down.vx`.
The check observes the write controls rather than storing or validating
the written bits. A negative control that makes a generated write
destination depend on a scalar data bit is rejected for `vadd.vx`.

Use sv2v v0.0.13 and Yosys 0.33. Lowering and proof can run separately,
for example if Yosys runs in a container. The output directory contains
the generated verification RTL and separate induction and cover logs.

```sh
for design in multiply scalar-issue scalar-retire aligned-fetch ram-map vector arbiter zaamo lrsc; do
    python3 tools/prove-discovery-controls.py lower "$design" "build/control-proof/$design"
    python3 tools/prove-discovery-controls.py prove "$design" "build/control-proof/$design"
done
```

Yosys cover checks look for a witness that falsifies “this event never
occurs,” so the cover log's `model found: FAIL` is the expected witness.
A passing induction result is required separately. A negative control
also produced a counterexample after changing only the expected CPU
response owner in the generated arbiter checker. The combination
strengthens the evidence without establishing complete Zkt, Zvkt,
platform PMAs or RVA23S64 conformance.

##### Connected timing-control checks

The `scalar-pipeline` miter uses the live decoder for ordinary
RV64 arithmetic, integer multiply (not divide), the actual issue
and dependency controls, the EX redirect classifier, and all three
pipeline FIFOs through the retirement and GPR write controls.
The 64-bit operands and results in the two paths are independent.
Induction checks their control schedules match. Covers reach an
occupied queue under a MEM hold, retirement with different integer
results, and acceptance of two multiplies with different operands.
Multiplier completion timing is also checked by the separate
multiplier leaf and scalar-issue proofs.

The `vector-pipeline` miter connects the live vector scheduler and
MEM completion logic to the three actual one-slot pipeline FIFOs.
Two copies see the same instructions, public configuration, mask
control, pipeline waits and redirects, but independent operand,
register-read and datapath-result values. Induction checks identical
admission, completion, retirement and integer write control. Covers
reach a filled upstream queue under a vector wait, an occupied
pipeline cleared by a MEM redirect, and simultaneous retirement
with different scalar results. These are control results. They do
not include I-cache, branch-predictor evolution or the concrete
vector register array.

```sh
for design in scalar-pipeline vector-pipeline; do
  python3 tools/prove-discovery-controls.py lower "$design" "build/control-proof/$design"
  python3 tools/prove-discovery-controls.py prove "$design" "build/control-proof/$design"
done
```

##### Live register producer/consumer timing

The separate register-chain replay exercises the full simulator, with
the actual scalar and vector register files and forwarding logic.
The scalar chain feeds signed multiply-high into add, rotate, XOR and
compressed add. The vector chain feeds masked add into multiply,
subtract and XOR at SEW 8, 16, 32 and 64. A compare changes `v0`, which
a subsequent merge consumes as data. This distinguishes the public
`v0.t` execution mask from an explicit mask data operand. Readback
also checks that seeded masked and tail lanes remain undisturbed.

For each RAM model, **160 scalar** and **768 vector** instruction
pairs have matching instruction and retirement traces when only the
input bytes differ. Each target has matching accepted ID, EX and MEM
events, including multiply accept/complete or vector completion as
applicable. Values from each chain match the independent fixture
calculation and agree with Sail 0.16. Sail is used for architectural
values, not as a timing model. The cases do not establish timing for
every instruction sequence, control schedule or physical target.

```sh
bash tools/replay-discovery-register-timing.sh NORMAL_SIM SHIM_SIM BOOTROM_HEX OUTPUT_DIR
```

Pass the pinned discovery `sail.json` as a fifth argument to enable
the Sail value check. Set `SAIL_RISCV_SIM` if needed.

A separate inductive miter uses two copies of the live integer vector
unit and the candidate decoder. It restricts the instruction sequence
to move, masked add, compare, merge and extract at SEW 32, LMUL 1 and
VL 3. It keeps five full register rows, asserts actual accesses stay
inside that projection and omits unrelated ALU cases. With independent
symbolic input operands and shared completion acceptance, the proof
checks completion, internal state and element-index timing. A cover
reaches different extracted values after completion backpressure. The
miter does not prove numerical results or cover the rest of the CPU.

```sh
python3 tools/prove-discovery-controls.py lower vector-register-chain build/control-proof/vector-register-chain
python3 tools/prove-discovery-controls.py prove vector-register-chain build/control-proof/vector-register-chain
```

##### Public gather and slide index edges

`replay-zvkt-matrix.py --public-edges` varies vector data while
sharing public gather indices and slide offsets between both runs.
It exercises in-range elements, the final valid index, out-of-range
indices, and maximum encodable indices. Across 22 geometries, the
vector-alignment candidate matches **3,328/3,328** target timing pairs
per RAM model, including normal and seed-177 delayed RAM. The stage
and register-chain timing replays pass on the same two builds. The
result tests independence from data at these public indices, not
independence from the indices themselves or all code paths.

```sh
python3 tools/replay-zvkt-matrix.py SIM BOOTROM OUTPUT_DIR --public-edges
```

#### Constrained LR/SC progress across the simulation RAM path

The `lrsc-progress` harness uses the production atomic unit, the I/D
request mux and response-owner register extracted from `top.sv`, the
MMIO controller's RAM route, and the CPU/DMA RAM arbiter and its live
handoff wiring. ABC property-directed reachability proves that, starting
from reset, the modeled LR/SC pair completes by the 56-clock deadline
and that a success response corresponds to exactly one accepted CPU
RAM write with the expected address, mask and bus payload. The
reservation is established by LR and no longer valid at completion.

The target and DMA beat are symbolic across the bounded 128 MiB
physical RAM window. The proof covers naturally aligned word accesses
in either lane and doubleword accesses. Fetch reads and non-overlapping
DMA writes can be offered every cycle, and same-beat DMA reads are
allowed. The pair presents SC after up to three extra gap cycles and
assumes no other CPU data operation, no new reset, no
reservation-clearing event and no DMA write to the reserved beat.
The RAM model accepts a continuously offered request within four
clocks and returns exactly one response within the next four clocks.
Covers reach a contended upper-lane word SC and doubleword SC, with
fetch, DMA and RAM wait observed in both. This is a proved deadline
for the **modeled bus path**, not a latency measurement of the
simulator or a guarantee for arbitrary backend starvation, D-cache,
MMU, additional harts or an FPGA board.

```sh
python3 tools/prove-discovery-controls.py lower lrsc-progress build/control-proof/lrsc-progress
python3 tools/prove-discovery-controls.py prove lrsc-progress build/control-proof/lrsc-progress
```

This proof also uses the `yosys-abc` executable from the Yosys toolchain.
The generated AIG, invariant result and both cover logs stay in the
output directory. In a negative control, shortening only the checker
deadline to two clocks produced a reachable failure.

##### Recovery after a finite overlapping DMA write

The `lrsc-retry` proof uses the same live atomic unit, I/D response owner,
MMIO RAM route and CPU/DMA arbiter. The checker allows one actual
overlapping DMA write after the first LR reply. The first SC must then
fail without issuing a RAM write. The next LR must observe the DMA
value, and its SC must succeed with exactly one RAM write, preserving
bytes outside the requested word. A control run without overlapping
DMA must succeed on its first SC. Both paths leave the reservation
cleared. The address is symbolic across all 128 MiB of main RAM,
and the model admits a low or high word lane or a doubleword.

The proof checks a per-phase deadline, not a measured latency. It
assumes the four-cycle RAM acceptance and four-cycle response contract,
no reset or reservation clear during the sequence, and a fixture
window without new instruction offers while the single overlapping
write is pending. Otherwise, fetches and non-overlapping DMA requests
can contend. Positive covers reach high-lane retry and doubleword
first success with observed contention and stalls. The harness does
not prove forward progress under unlimited overlapping DMA, include
the CPU pipeline or page walker, or cover every constrained program.

The additional `lrsc-repeated-retry` inductive check allows the DMA
overlap decision on every LR reply. With the same bounded service and
per-attempt DMA window, every overlapping attempt returns a failed SC
with no CPU write, and the first attempt without overlap succeeds with
one write at the checked address and byte mask. It checks control and
bus order, not data values. The cover reaches two failed attempts and
then success while also seeing fetches, non-overlapping DMA and wait
states. Another cover reaches the no-overlap first attempt. Progress
still depends on an attempt without overlap.

```sh
python3 tools/prove-discovery-controls.py lower lrsc-repeated-retry build/control-proof/lrsc-repeated-retry
python3 tools/prove-discovery-controls.py prove lrsc-repeated-retry build/control-proof/lrsc-repeated-retry
```

A separate full-CPU test starts a finite DMA burst before an actual
16-instruction constrained loop. The loop cannot pass unless it retries
a failed SC and preserves the other word lane. The six fixtures cross
doubleword, low word and high word with Bare and active VS plus
Sv39x4 mappings. The guest uses a virtual alias and invalidates its VS
translation before each attempt. Each fixture passes on the post-MXR
normal simulator and again with seed-177 delayed RAM. The delayed RAM
trace independently confirms the only target-beat write during the
failed attempt was the DMA write. The retry reads that value and
performs one CPU write at the correct physical address and mask.

```sh
python3 tools/prove-discovery-controls.py lower lrsc-retry build/control-proof/lrsc-retry
python3 tools/prove-discovery-controls.py prove lrsc-retry build/control-proof/lrsc-retry
make test-rv64-lrsc-dma-retry EXPERIMENTAL_RVA23_DISCOVERY=1 \
  DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8
```

For the write-trace check, build with `RAM_LATENCY_SHIM=1`, enable
`+TRACE_RETIRE` and set `+RAM_SHIM_TRACE0_LO` and
`+RAM_SHIM_TRACE0_HI` to the byte offsets of `dma_destination` and
`dma_destination + 127` relative to `0x80000000`. Run
`python3 tools/check_lrsc_dma_retry_trace.py WIDTH SYMBOLS TRACE`
with the ELF's `nm -n` output. Use width 0 for doubleword, 1 for the
low word and 2 for the high word. Add `--guest` for the VS alias.
See the [architectural progress rule](https://docs.riscv.org/reference/isa/v20240411/unpriv/a-st-ext.html#_eventual_success_of_store_conditional_instructions).

The `urgent-ram-service` proof checks the original I/D selector, response
owner, MMIO RAM route and RAM arbiter. A held urgent data read or write
offered anywhere in the symbolic RAM aperture receives its own reply
before the 28-clock monitor deadline. The test admits an older RAM
instruction fetch and repeated unrelated DMA offers, including a DMA
grant when MMIO captures the data request. It checks response ownership
and the single accepted request's byte address, operation, and write
payload/mask. Covers exercise a read with earlier fetch and accepted
DMA contention, and a write raised to urgent by fence drain. Removing
the fence-drain priority in generated verification RTL admits a
counterexample. The proof assumes the same four-plus-four RAM service
contract, no reset mid-transaction, and RAM-only routed CPU traffic.

Separately, `sim-ram-service` uses the actual normal simulator
`memory.sv` ready/response control. It proves immediate ready when
idle, read acknowledgement one cycle after acceptance, and write
acknowledgement two cycles after acceptance. The reply retains the
value sampled at acceptance, with array data left arbitrary. This
discharges the bus harness's backend timing bound for normal RAM,
not data-storage correctness or a bound for external memory.

```sh
for check in urgent-ram-service sim-ram-service; do
  python3 tools/prove-discovery-controls.py lower "$check" "build/control-proof/$check"
  python3 tools/prove-discovery-controls.py prove "$check" "build/control-proof/$check"
done
```

These two proofs do not compose all cache and translation control.
In particular they do not show that every qualifying upstream
sequence reaches and keeps an urgent offer through the live path.

The separate `dcache-atomic` proof checks the write-through D-cache at
the candidate's 512-line, 64-byte and eight-entry geometry. It proves
the transition from every in-scope binary state, not just the states
seen in one execution. If a valid atomic request is waiting in Idle,
the cache offers the oldest posted store with urgent priority and
dequeues exactly one entry per accepted handoff. It does not admit the
atomic request until the buffer is empty. The atomic request is then
passed through or held intact under backpressure, and the downstream
response is returned intact. Reset-based covers reach a full queue
drain, a held atomic request, and a response. Forcing low-priority
drain in a generated negative-control netlist produces a counterexample.

The proof substitutes arbitrary tag, valid, dirty and data snapshots
for the cache arrays. The cache controller and posted-store queue are
live. An uninterrupted atomic offer therefore drains at most eight
older entries before entering the bypass path, provided the downstream
services each offered transaction. This local argument does not prove
that a complete CPU always reaches that state or that its MMU and RAM
service always meet their contracts.

```sh
python3 tools/prove-discovery-controls.py lower dcache-atomic build/control-proof/dcache-atomic
python3 tools/prove-discovery-controls.py prove dcache-atomic build/control-proof/dcache-atomic
```

Complementary full-core checks on the discovery simulator use
`test-rv64-pma-windows`. At all four sampled RAM windows, the new
Sv39 S-mode loops verify low and high word and doubleword SC, with LR
at offset 60 of a 64-byte instruction block and SC in the next block.
The final 64-bit value is checked after each case. The four windows
and the distinct-address control pass **5/5** with normal RAM and
**5/5** each under two delay schedules (seeds 89 and 177). For seed 177,
the additional response delay was 25–68 cycles, ready gaps up to 17
cycles, and refresh-like stalls 24 cycles per 83. The same five ELFs
also pass on the pinned Spike with `Zicclsm` enabled. A separate repeat
of `UVM_MEMBUS_BLOCK_BYTES=64 bash tools/test-uvm-membus.sh lrsc`
passes **16/16** fixed/seeded quiet, disjoint, adjacent and overlapping
DMA cases using the UVM simulator configuration.

These checks cover the modeled RAM path and tested workloads in
different ways. They do not alone establish Ziccrse for the complete
execution environment or change the features advertised to software.

The window and guest PMA fixtures also run a store followed immediately
by LR/SC, without an intervening fence. They check that each of two word
lanes and the doubleword case increment the new value, not stale RAM
contents, while preserving nearby writes. They exercise all four scratch
windows through HS Sv39 and the VS/G-stage alias. On the 512-line,
64-byte-block discovery D-cache with eight store-buffer entries, all
eight ELFs pass with normal RAM and again with each of the seed-89 and
seed-177 delay schedules (**24/24** total). The same eight ELFs pass on
pinned Spike. A one-bit change to the expected doubleword result in a
separate test image is rejected by the simulator test. These are
full-core architectural outcome checks, not a proof that the store
buffer was occupied at every LR or that all possible schedules make
progress.

An additional replay of the 16 delayed HS/VS cases checks each of the
three pairs at the RAM interface (**48/48 pairs**). The trace checker
requires one predecessor store, the LR read, one SC write with the
correct byte mask, and final readback, in order. It checks the handoff
and response on both sides of the latency shim. This verifies the
observed transactions under those schedules, not arbitrary cache states.

The same four windows also exercise two [constrained LR/SC loops](https://docs.riscv.org/reference/isa/v20240411/unpriv/a-st-ext.html#_eventual_success_of_store_conditional_instructions)
with `C.ADDI` between the reservation and the conditional store. The
32-bit `LR.W` starts at byte 62 of an instruction-cache block and
straddles its end. The `SC.D` in the other loop starts at byte 2 of
the next block. The updated HS and VS fixtures pass **24/24** across
normal RAM and the two delay schedules, and all eight ELFs also pass on
pinned Spike. This exercises the compressed-instruction and block
crossing paths without assuming all execution schedules were covered.

##### Page-table reads through the write-through D-cache

`dcache-ptw-read` checks transitions on the live 512-line D-cache with
eight posted-store entries and eight refill beats. A blocked page-table
read drains older buffered writes in order at urgent priority. A hit
returns the sampled cache word. A refill starts at the requested word,
responds once on that critical word, and completes the seven remaining
beats. Ordered reads take the uncached path and keep the address stable
through backpressure. The proof checks each transition for arbitrary
in-scope register state, with arrays modeled as independent snapshots
and no cache invalidation or reset mid-request. Covers reach a drain,
hit, refill and uncached reply.

The read, refill and queue arguments still assume service at the data
interface. Together with the separate RAM-service and nested-walker
checks they narrow the remaining integration work, but do not prove
every constrained LR/SC loop under all qualifying schedules.

```sh
python3 tools/prove-discovery-controls.py lower dcache-ptw-read build/control-proof/dcache-ptw-read
python3 tools/prove-discovery-controls.py prove dcache-ptw-read build/control-proof/dcache-ptw-read
```

##### Cold two-stage LR/SC translation

The `translated-atomic-cache` proof composes the live MemUnit and the
512-line, 64-byte write-through D-cache. Starting from reset with one
aligned LR.D or SC.D, it checks that an implicit PTE read and the later
explicit atomic transaction cannot consume each other's responses. It
checks the translated address, atomic operation and ordering bits, SC
payload and byte enables, and delivery of the endpoint's reply once.
The bounded service model accepts a held request by its fourth offer
cycle and replies by its fourth pending cycle. Under those conditions
the transaction completes before the harness's 92-live-cycle deadline.
Reachability checks exercise a cacheable PTE miss followed by LR and an
ordered noncacheable PTE read followed by SC, with backpressure in both.

The scope excludes the page walker itself. The harness supplies one
successful page-table read and a translation to the upper 64 MiB of
the 128 MiB RAM aperture, with PMP permitting access. Cache-array
reads are symbolic. This proves transport, not PTE interpretation,
LR/SC reservation semantics, or eventual success for every constrained
loop. The live walker, backend acceptance and store-buffer contention
have separate checks.

`guest-walk-progress` proves progress in the live nested Sv39/Sv39x4
walker and both child page-table walkers. It proves a finite rank
decreases at every step except while waiting for a memory request or
response, and that the walker cannot return directly to idle without
reporting completion. The model allows symbolic PTEs and errors, one
outstanding PTE read and arbitrary memory backpressure. At most 15 PTE
requests are accepted for a walk. It also checks that the G-stage
walker samples MXR for explicit access only, and reaches both the explicit and implicit
states with the HS control set. The proof assumes no walk cancellation
and eventual service at the walker's memory interface. This is not an
end-to-end proof of arbitration, translation correctness, or SC success.

The `lrsc_wlo`, `lrsc_whi` and `lrsc_d` variants of the Sv39x4 suite
then check a constrained LR/SC pair through two cold 4 KiB translations.
The trace checker confirms the **15 PTE reads for LR and 15 for SC**,
in order, at the expected VS and G-stage addresses in each of the six
normal/delayed runs. These cases run both word lanes and the doubleword
width. The full suite passes **18/18** on normal RAM and again under
the seed-177 delay schedule. All three ELFs pass on pinned Spike.

The additional `lrsc_posted` fixture posts eight stores to a different
guest page before the cold doubleword pair. Both RAM models again
observe 15 PTE reads each for LR and SC. In the delayed trace, the
first PTE request follows retirement of all eight posted stores and
precedes the first of their RAM acknowledgements. All eight
acknowledgements then arrive in order before LR retires. The handler
checks the final SC value and all eight scratch words. The extended
suite passes **19/19** on each RAM model, and the new ELF passes on
pinned Sail. This exercises the cache, translation and RAM boundaries
together under one schedule. The `lrsc_long` variant also exercises a
maximum-length, 16-instruction retry loop. It crosses a 64-byte
instruction-cache block with eleven observed instructions between LR
and SC. Both RAM models again show 15 PTE reads for each atomic
instruction and a successful SC. The delayed run observes the same
overlap with eight older stores, and the identical ELF passes pinned
Sail. It is not a proof that all legal constrained loops progress.
[Constrained LR/SC rules](https://docs.riscv.org/reference/isa/v20240411/unpriv/a-st-ext.html#_eventual_success_of_store_conditional_instructions).

```sh
python3 tools/prove-discovery-controls.py lower translated-atomic-cache build/control-proof/translated-atomic-cache
python3 tools/prove-discovery-controls.py prove translated-atomic-cache build/control-proof/translated-atomic-cache
python3 tools/prove-discovery-controls.py lower guest-walk-progress build/control-proof/guest-walk-progress
python3 tools/prove-discovery-controls.py prove guest-walk-progress build/control-proof/guest-walk-progress
make test-rv64-h-g-sv39x4 EXPERIMENTAL_RVA23_DISCOVERY=1 DCACHE_LINE_COUNT=512 \
  DCACHE_STORE_BUFFER_DEPTH=8 TEST_ARGS='--sim-arg +TRACE_SV39 --sim-arg +TRACE_RETIRE'
```

Pass the simulator trace and `riscv64-unknown-elf-nm` output for the
same ELF to `tools/check_nested_lrsc.py`. Use `--width 4` for either
word fixture, add `--offset 4` for `lrsc_whi`, or use `--width 8` for
the doubleword fixture. For `lrsc_posted` add `--posted`. For
`lrsc_long` add `--posted --long-pair`. For the seed-177 delayed replay, also trace the physical byte offsets from
`page_alt - 0x80000000` through that value plus 56 with
`+RAM_SHIM_TRACE0_LO` and `+RAM_SHIM_TRACE0_HI`, and add
`--require-delayed-drain` to the checker.

```sh
make test-rv64-pma-windows test-rv64-guest-pma \
  EXPERIMENTAL_RVA23_DISCOVERY=1 DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8
```

To check a trace for `PMA_TEST_BASE=0x80040000`, run the fixture on the
discovery simulator built with `RAM_LATENCY_SHIM=1` and include
`+RAM_SHIM_TRACE0_LO=400c0 +RAM_SHIM_TRACE0_HI=400e7` in the simulator
arguments. Pass that run's stdout log to
`python3 tools/check_lrsc_store_trace.py LOG 0x80040000`. Use byte offsets
from `0x80000000` for the trace bounds, even for the VS fixture.

#### Candidate vector timing and memory-path acceptance

The vector timing replay samples all 22 supported SEW/LMUL combinations
for VLEN=128 and ELEN=64, with four tail/mask policies and distinct values
from `VL = 0, 1, floor(VLMAX/2), VLMAX`. Selected add, AND and multiply
cases also start at `vstart=1`. It checks legal effective LMUL for
widening, narrowing, extension and EI16 gather. Each paired test holds
the instruction stream, configuration, execution mask and gather indices
fixed while varying source data, including unused source lane data and
the explicit carry/borrow/merge mask data. It requires changing source
witnesses and one retirement per target instruction, then compares
accepted ID, EX, vector completion and MEM events, as well as the full
retirement schedule. It checks `vlenb=16` and the readback of each
requested vector length.

All **88,704/88,704** pairs match on normal RAM and again on the seed-89
delay build with a verified active wait schedule. The two RAM modes are
compared against their own unchanged baselines. This samples data and
controls for applicable arithmetic forms, including FP slide forms. It
does not prove the scheduler or complete CPU is independent of data in
all states, and does not measure physical timing.

A separate `--vector-mask-data` probe isolates the explicit `v0` data
operand for all 13 carry, borrow and merge encodings in scope. It keeps
ordinary operands and instruction encodings unchanged, requires an
observable result change for every tested encoding, and compares all
accepted stage and retirement timestamps. Each RAM model passes
**832 operand pairs** across e8/m1, e16/m1, e32/m2 and e64/m2 at VL=3.
The delayed run uses seed 177. This does not require timing independence
from the public `v0.t` execution mask.
[Vector DIEL rules](https://docs.riscv.org/reference/isa/v20240411/unpriv/vector-crypto.html#_zvkt_vector_data_independent_execution_latency).

The related full-core memory tests use the normal discovery simulator
and the separate active delay build.

| Test | Normal RAM | Seed-89 delayed RAM | Scope |
| --- | ---: | ---: | --- |
| Host PMA | 5/5 | 5/5 | Four RAM positions under Sv39, plus a distinct-address control |
| Guest PMA | 4/4 | 4/4 | Active VS and G stages, two GPAs aliasing the same PA. All nine AMOs at both widths, plus the three constrained LR/SC types |
| CBO/DMA | 3/3 | 3/3 | M, HS and VS in Bare translation. Software CBO handoff in both directions, then DMA reads an entire zeroed block without disturbing the neighbors |

The same nine host and guest PMA ELFs pass on pinned Spike. The CBO/DMA
test uses the simulator DMA MMIO device and verifies the software-managed
handoff. It does not demonstrate that DMA snoops CPU caches or prove
general coherence or progress for additional masters. Qualifying PMAs
remain scoped to the execution environment, not the RAM-size constant.

Replay using artifacts inside the mounted checkout and a matching
Verilator/toolchain container. Use timing-instrumented builds for the
first two commands. For Make targets use the normal or shim discovery
build and its separate output directories.

```sh
python3 tools/replay-zvkt-matrix.py ./NORMAL_TIMING_SIM BOOTROM_HEX build/zvkt/normal
python3 tools/replay-zvkt-matrix.py ./SHIM_TIMING_SIM BOOTROM_HEX build/zvkt/delayed \
  --sim-arg +RAM_SHIM_SEED=89 --sim-arg +RAM_SHIM_READY_MAX=7 \
  --sim-arg +RAM_SHIM_RSP_MIN=5 --sim-arg +RAM_SHIM_RSP_MAX=28 \
  --sim-arg +RAM_SHIM_REFRESH_PERIOD=211 --sim-arg +RAM_SHIM_REFRESH_LEN=12
make test-rv64-pma-windows test-rv64-guest-pma test-rv64-cbo-dma \
  EXPERIMENTAL_RVA23_DISCOVERY=1 DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8
```

The directed acceptance sweep separately passed **29/29 Make targets**
on each of the normal and delayed discovery builds. A fresh
`FENCE.I` replay passed all six hit/miss and RAM-schedule combinations.
Each comparison checked all 16 aligned word offsets in a 64-byte block
and retired the patched instruction exactly once. A separate 64-byte
block UVM harness with 1 MiB RAM passed **32/32** functional cases,
including concurrent DMA and aligned 16/32-bit instruction fetch,
and detected all **3/3** deliberate scoreboard negative controls.
Its geometry and bus observers provide complementary evidence, not a
full-core proof on the discovery binary.

#### Sv39 leaf sizes and translation maintenance

The same fixture passes on the normal and seed-89 delay simulators
and pinned Spike. It accesses both code and data in HS through 4 KiB,
2 MiB and 1 GiB Sv39 leaves. With those initial translations warmed,
it remaps the 4 KiB leaf using `SFENCE.VMA` and the 2 MiB leaf using
the ordered Svinval sequence. Subsequent accesses observe the new
backing data and code only for the changed map. No selective TLB
retention is required. This covers those three page sizes and two
maintenance paths in HS, not all permissions, guest page sizes, or
concurrent updates.

```sh
make test-rv64-sv39-leaf EXPERIMENTAL_RVA23_DISCOVERY=1 \
  DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8
```

#### Candidate acceptance replay

Existing ACT4 fixtures were replayed without regenerating the ELFs.
The normal discovery build passes **73/73** core, **226/226**
floating-point/atomic, **190/190** scalar extensions and **97/97**
privileged memory/counter tests, **8/8** PMA tests and **2,301/2,301**
full-V tests.
The separate interrupt-enabled
discovery simulator passes **93/93** selected Supervisor 1.13/Sha
tests and **54/54** additional Supervisor/exception tests. These
are scoped corpora, not a claim of full 1.13 or H support.

A separate `make test-rv64-div-rem` fixture runs 96 signed and
unsigned DIV/REM operations at XLEN and W width. It checks positive
and negative operands, zero divisors, signed overflow, upper input
bits ignored by W operations and sign extension of the W results.
The identical ELF passes on the normal simulator, delayed RAM and
pinned Spike.

The standalone Linux/RVV, Supm and KVM/Linux guest reports were
carried forward after verifying required markers and that each saved
simulator and boot/RAM image matches its recorded SHA-256. This is a
compatibility check against the frozen executable, not a new run.

```sh
python3 tools/check-rva23-linux-evidence.py DISCOVERY_SIM \
  --standalone STANDALONE_RUN_DIR --supm SUPM_RUN_DIR --kvm KVM_RUN_DIR
```

#### RVA23 qualification after the hedeleg fix

The CPU source for the following replays is `cccfbb5`. The
normal discovery build has no external-interrupt injector. The IRQ
build that ran the frozen ACT4 corpus and the seed-89 RAM-shim build
are separate executables. The session archives their hashes and the
build flags. The unmodified ACT4 result remains **3,223/3,224**.

- **VS WFI** — the new architectural fixture passes with normal and
  delayed RAM on the DUT. The same fixture independently passes on
  Sail 0.16 with the original policy (zero virtual-instruction
  traps) and with the diagnostic wait policy (four traps at the
  expected guest instruction). The fixture accepts only retirement or
  the correctly reported exception, then requires the guest to
  resume. This is separate from the signature-matching ACT4 result.
  A separate trace of the exact pinned failing ELF observes a VS
  virtual-instruction exception on WFI. The independently traced
  diagnostic ELF with the alternate reference policy passes. The
  raw verdict is measured separately without trace output.
- **Timing** — the scalar redirect replay matches 2,048 operand
  pairs on each RAM model. The vector matrix matches **88,704/88,704**
  pairs across its 22 geometries on both builds. The live
  `vector-handoff` proof adds the completion-to-MEM/WB boundary to
  the earlier scheduler and retirement checks. Arbitrary result data
  cannot change wait, handoff or commit under common controls. Covers
  reach busy, blocked completion, commit and trap suppression. The
  checker rejects removal of the MEM-ready gate in generated RTL.
  The live `scalar-ex-redirect` proof also checks that canonical
  arithmetic opcode groups cannot generate an EX redirect as a
  function of the ALU result. It admits an older MEM redirect and
  covers an actual control instruction taking the redirect path.
- **PMA** — the `ram-lanes` proof checks every alignment offset and
  scalar width on the live store masks, store data and load assembly.
  Its covers reach a split, a signed load and a last-lane byte, and
  removal of a split write mask is rejected. The aperture fixture
  separately samples **32,764 scratch pages** and **32,763 adjacent
  4 KiB boundaries**, skipping the initial four pages for its own
  code, mailbox and page tables. Both Bare and Sv39 (2 MiB leaves) pass
  on the normal discovery build and pinned Spike. Each sampled page
  checks aligned instruction fetch, both 32-bit lanes and 64-bit
  AMO/LR-SC, and adjacent-page doubleword data and guards. Separately,
  the host and guest PMA, CBO/DMA and scalar misalignment suites
  pass 13/13 with seed 89 and again with the heavier seed-177
  delay and backpressure schedule. With `PMA_APERTURE_CHUNKS=16`,
  each mode covers the same aperture through 16 independent
  runs. Every internal shard boundary is checked by the preceding
  shard. All 32 shards pass on the normal simulator, the seed-89
  delayed simulator and pinned Spike. The normal and delayed builds
  use byte-identical RAM images for each shard. An unsharded seed-89
  replay reached the wall-clock timeout without an architectural
  verdict. The sharded runs reset between pieces and are not a
  continuous replay.
- **Supervisor 1.13/Sha** — the normal executable passes the 17
  directed Make targets (88/88 cases) for delegation, state-enable, trap values,
  timers, HPM, two-stage translation and the companion memory tests.
  The pinned Damo interrupt ELF reports 37 passes and four
  GEILEN-dependent skips. The pinned TRET subset passes 19/19.
  The original IRQ-enabled ACT4 results stay tied to that binary.
- **Linux and KVM** — one rebuilt normal executable passes the
  standalone RVV workload, context and signal checks and all **61/61**
  upstream Supm userspace tests without skips. It also completes a fresh
  full KVM replay with separate host, vector-context, Linux 6.12 guest
  and BusyBox pass markers. The guest progressed through boot to
  `BUSYBOX-TEST-PASS` and `KVM-GUEST-SMOKE-PASS`, and the run exited
  successfully. The simulator, ROM and RAM image hashes matched before
  and after the replay. These are new runs on the post-fix executable,
  not carried-forward results or tests on the IRQ-enabled build.
  See the [replay command](LINUX_SETUP.md#replay-kvm-on-the-discovery-candidate).

These results do not cover all pipeline states, every possible
main-memory access sequence, or prove LR/SC progress through all
complete-core paths under every permitted interference schedule. No
profile, ISA-discovery or physical-board claim is changed.

```sh
make test-rv64-vs-wfi-outcome test-rv64-pma-aperture \
  EXPERIMENTAL_RVA23_DISCOVERY=1 DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8
python3 tools/act4/check_vs_wfi_outcomes.py VS_WFI_ELF PINNED_SAIL_JSON OUTPUT_DIR
python3 tools/prove-discovery-controls.py lower scalar-ex-redirect build/control-proof/scalar-ex-redirect
python3 tools/prove-discovery-controls.py prove scalar-ex-redirect build/control-proof/scalar-ex-redirect
python3 tools/prove-discovery-controls.py lower vector-handoff build/control-proof/vector-handoff
python3 tools/prove-discovery-controls.py prove vector-handoff build/control-proof/vector-handoff
python3 tools/prove-discovery-controls.py lower ram-lanes build/control-proof/ram-lanes
python3 tools/prove-discovery-controls.py prove ram-lanes build/control-proof/ram-lanes
```

### Upstream hypervisor interrupt tests

The [Damo `Hypervisor_Interrupts` suite](https://github.com/XUANTIE-RV/damo-rv-priv-ats/tree/3d7b83b79799f57f812da13b2a21b055e79b6c27/Hypervisor_Interrupts)
provides a separate check of virtual interrupt delivery, delegation and
priority. It reported **37 passed, 0 failed, 4 skipped** and **145/145**
passing assertions on the combined simulator with the frontend fix.
The four skips depend on guest external interrupt lines (`GEILEN=0`).
This result does not establish full H or RVA23 conformance.

The separate trap-return group (`TRET` only, not the complete Damo
exceptions suite) also passed **19/19** cases and **68/68** assertions
on the repaired combined simulator.

The frozen discovery candidate independently replayed both sets with
the same counts: **37 passed, 0 failed, 4 skipped** and **145/145**
interrupt assertions, plus **19/19** traps and **68/68** assertions
from the retained TRET fixture. The four GEILEN-dependent cases
remain out of scope for this configuration.

```sh
DAMO_H_IRQ_SIM=build/rv64-integration/obj/sim bash tools/test-damo-h-interrupts.sh
```

Use the repository-relative path of an H-enabled simulator with the
128 MiB simulation RAM map. The runner pins and checks the upstream
archive, adapts the platform console and RAM configuration, and leaves
upstream test cases unchanged. Build logs, the UART report, simulator
configuration and input hashes are kept in `build/damo-h-irq/`.

### Guest Svpbmt in two-stage translation

The experimental H and Svpbmt configuration enables page-based memory
types for G-stage translations through `menvcfg.PBMTE` and for VS-stage
translations through `henvcfg.PBMTE` when the machine bit is enabled.
Explicit accesses inherit the G-stage type unless a VS leaf overrides it.
An implicit VS page-table read uses the G-stage type of the page table
itself. The combined guest TLB retains the effective type along with the
physical address so a hit uses the same attributes as a fresh walk.
[RISC-V Svpbmt specification](https://docs.riscv.org/reference/isa/v20250508/_attachments/riscv-privileged.pdf#page=153).

The directed suite passes **10/10** in Verilator with and without the
combined guest TLB. The same ten ELFs pass in Spike and Sail 0.16. The
Verilator suite also passes **10/10** for each of three seeded RAM delay
schedules. Accepted bus requests are checked for the type on instruction
fetches, data loads and stores, and implicit VS PTE reads. The test checks
both fresh translations and actual TLB hits, and changes attributes at
both stages using the corresponding translation fences. The VS retag
test never leaves the guest before checking the new type. Disabled and
reserved encodings are checked for the expected fault and address.

Two additional tests change PBMTE with a live guest translation and no
page-table edits. The M-mode case uses `SFENCE.VMA` and `HFENCE.GVMA`
after changing `menvcfg.PBMTE`; the HS case uses `HFENCE.VVMA` after
changing `henvcfg.PBMTE`. Each checks the fault at the affected stage,
the saved PC and faulting virtual address, and successful retry after
re-enabling the field. The 12-case suite passes **12/12** on each of the
normal and seed-177 delayed discovery simulators. Both new ELFs also
pass on pinned Spike and Sail 0.16.
[Privileged ISA 1.13 translation synchronization rules](https://docs.riscv.org/reference/isa/v20250508/priv/hypervisor.html#_memory_management_fences).

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-h-svpbmt EXPERIMENTAL_H_G_TLB=1 EXPERIMENTAL_SVPBMT=1 \
  SIM_RAM_BOUNDED=1 OBJ_DIR=build/guest-svpbmt/obj \
  TEST_BUILD_DIR=build/guest-svpbmt/test TEST_OUT=build/guest-svpbmt/results
```

After the two-stage change, one combined Verilator binary also passed the
unmodified Linux 6.12 BusyBox, Linux RVV userspace, and KVM Linux-guest boot
fixtures described under [combined verification](#combined-rv64-verification).
The default and validated DE0-CV configurations do not enable this feature.
These results do not establish full H, Svpbmt or RVA23 conformance.

### Supervisor 1.13 scope

The [privileged 1.13 change list](https://docs.riscv.org/reference/isa/v20260120/priv/priv-preface.html)
and [RVA23 v1.0 requirements](https://docs.riscv.org/reference/rva23/v1.0/rva23-profiles.html)
are the audit references. The default ACT4 reference still declares
S 1.12. The separate `rv64sha113audit` selects S and Sm 1.13 for its
reference and passes **93/93** generated upstream ELFs: 51 H, 17 S,
8 Sstc, and 17 Sha component cases (including state-enable CSRs).
This extends the earlier **34/34** probe. It does not cover every
1.13 requirement or advertise an ISA profile.

The DUT and reference both use `VMIDLEN=0`. The base Sail template
defaults to 14 and rejected MiNTs' readback of `hgatp.VMID` until that
parameter was aligned. The
[H specification](https://docs.riscv.org/reference/isa/v20250508/priv/hypervisor.html#_hypervisor_guest_address_translation_and_protection_register_hgatp)
allows zero implemented VMID bits. No RTL or test assertion was changed
to resolve this difference.

```sh
ACT4_PROFILE=rv64sha113audit ACT4_EXT_IRQ=1 \
  ACT4_SIM=build/rv64-integration/obj-irq/sim TEST_TIMEOUT=45 bash tools/run-act4.sh
```

Build that separate `OBJ_DIR` with `EXPERIMENTAL_RVA23_INTEGRATION=1`
and `ACT4_EXT_IRQ=1`. The simple interrupt injector is only a Verilator
test device and is not present in the Linux or default configuration.

| Area | Covered or observed | Boundary |
|---|---|---|
| Effective widths | The directed `priv_xlen` case checks fixed RV64 MXL, SXL and UXL and ignored unsupported writes | No RV32 or mixed-width profile is asserted |
| Guest traps | VS page faults, nested faults, separation of VS and HS trap state, trap-return and WFI cases | Not exhaustive over all possible fault classes and interrupt combinations |
| Translation | Svade, HFENCE/HINVAL, single-stage and guest two-stage PBMT in directed cases | The DUT uses fault-on-clear A/D rather than Svadu. PBMT does not change which physical addresses the platform maps. |
| Counters and timers | [Guest HPM filters and interrupt priority](#guest-performance-counters), virtual timer gating and injection have directed tests | Full PMU virtualization and all interrupt combinations are not established |
| Vector discovery | Experimental Linux DT discovery and vector operation tests | The earlier integration build does not advertise V in `misa`. The opt-in discovery candidate does, and vector and timing coverage is still scoped |

The discovery `test-rv64-s64-csr-contract` additionally returns from HS
to U twice, with `SPIE` set and cleared in turn. It checks the saved
`SPP`, `SPIE` and `SIE` fields on each U-mode ECALL and verifies that the
subsequent HS ECALL reaches M with the expected saved mode. It sets
MPRV before returning from M to HS and checks it cleared. The portable
ELF and an ACLINT MSIP companion pass in the normal and seed-177
delayed discovery simulators. The portable ELF also passes in the
pinned Sail 0.16 profile. The tested Spike configuration does not
match this fixture's writable HPM precondition and exits before the
return checks.

The translation-mode fixture also checks that a write of a reserved
`satp.MODE` preserves the entire active `satp` value, including its
root address. It confirms the mapping with a load and instruction
fetch in HS and VS after the ignored write, with guest G-stage both
Bare and active. A separate guest guard test confirms that HS can
read and write `vsatp` while machine TVM is set. Both replay suites
pass on normal and seed-177 delayed RAM. All four translation-mode
ELFs also pass on pinned Sail. The tests distinguish the
guest's `satp` alias from the direct HS `vsatp` access. The G-stage
case writes both low PPN bits of `hgatp` as one, checks they read
back zero, and checks instruction and data translation through the
aligned root.
[Supervisor satp rules](https://docs.riscv.org/reference/isa/priv/supervisor.html#_supervisor_address_translation_and_protection_satp_register)
and [hypervisor vsatp rules](https://docs.riscv.org/reference/isa/priv/hypervisor.html#_virtual_supervisor_address_translation_and_protection_vsatp_register).

#### Svnapot contiguous range and remap

Six fixtures cover three translation stages and two scopes of
maintenance. HS and VS use `SFENCE.VMA`; VS runs with active Sv39x4.
The G-stage fixture runs a guest with VS-stage Bare. A machine handler
changes the G-stage table using `HFENCE.GVMA`. For each stage, one
fixture invalidates the whole address space and the other issues a
targeted fence for each of the sixteen 4 KiB slices.

The fixture warms the old 64 KiB mapping, invalidates all sixteen PTEs
and fences the range, installs a new aligned 64 KiB backing block, then
fences again. It reads distinct data at both ends of each slice, fetches
a function with a page-specific return value, and stores a marker.
Physical readback in M mode verifies all 32 markers across the two
backing blocks. This tests the functional remap, not a TLB hit-rate,
partial-overlap maintenance or simultaneous multi-hart operation.

All six ELFs pass on the post-MXR normal simulator and with seed-177
delayed RAM. The same ELFs pass Sail 0.16 with the pinned discovery
configuration. The reference run stops at the fixture's `halt` symbol
and checks that the `tohost` trace contains exactly one write of 1.
The frozen ACT4 suite separately checks malformed encodings and remains
unchanged. See the [Svnapot 1.0 rules](https://docs.riscv.org/reference/isa/v20240411/priv/svnapot.html).

```sh
make test-rv64-svnapot EXPERIMENTAL_RVA23_DISCOVERY=1 \
  DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8
```

#### Privileged 1.13 delta review

| Item | Applicability and evidence |
|---|---|
| Fixed XLEN and B/V discovery | The candidate is RV64 at all supported privilege levels. `priv_xlen` checks the fixed widths. The candidate advertises the implemented B and V extensions. |
| Trap codes and delegation | The separate 1.13 reference suite and `hedeleg` fixture cover CSR readback, including the allocated software-check and hardware-error delegation bits. This does not claim the optional features that generate those exceptions. |
| PBMTE and A/D | Live PBMTE synchronization has directed cases for both translation stages. The candidate uses mandatory Svade fault-on-clear A/D. Svadu and its hardware A/D updates are not claimed. |
| Misaligned atomicity granule | This is not required by the RVA23S64 profile. Scalar and, in the later correction, regular vector misaligned access to qualifying RAM are covered under Zicclsm. No stronger atomicity claim is made. |
| HPM, timers and MSIP | The 1.13/Sha tests and guest HPM/Sstc fixtures cover selected pending, priority and delegation behaviors. The ACLINT MSIP fixture verifies that only bit zero is writable and readable in a 32-bit access. The optional Shlcofideleg extension and exhaustive interrupt concurrency are not claimed. |
| MXR | The G-stage child receives MXR when translating an explicit access, but not for an implicit VS page-table read. The live nested-walker contract verifies the sampled control at that interface. |
| PBMT I/O ordering and the rest of H | The existing memory-path and directed privilege probes are scoped evidence. This review does not exhaust all legal instruction, cause, permission and ordering combinations. |

The ISA and profile requirements are distinct from the raw ACT4 result.
After the MXR change, a rebuild with the same discovery configuration
replayed all 3,224 pinned ACT4 ELFs. Their SHA-256 hashes and verdicts
matched the prior run case by case: 3,223 pass and the same VS WFI case
fails. No test was skipped or relabeled. The separate outcome-aware VS
WFI fixture also passes on the post-MXR executable and on pinned Sail
under both modeled wait policies. This does not change the ACT4 result.
Fresh standalone Linux RVV replay and all 61 Linux Supm userspace cases
pass on the post-MXR normal executable and again on the separately
identified `-O3` simulator build. Both builds also complete the
post-MXR KVM guest Linux/BusyBox replay, including host API and
vector-state checks. The normal and `-O3` replays record distinct
simulator executables, and their simulator and firmware SHA-256
checks pass. The results remain separate from the IRQ build used for
ACT4.
[Privileged 1.13 change list](https://docs.riscv.org/reference/isa/v20260120/priv/priv-preface.html),
[RVA23 v1.0](https://docs.riscv.org/reference/rva23/v1.0/rva23-profiles.html)
and [MXR clarification](https://github.com/riscv/riscv-isa-manual/pull/1543).

The later vector-alignment candidate replays **145/145 directed cases
per RAM model** across 21 targets, in addition to the WFI and
vector-alignment matrices. That replay covers all eight Sha components
through CSR-bank and trap-value invariants, Direct trap entry, Bare and
Sv39/Sv39x4 transitions, plus the H, timer, cache maintenance and
guest-interrupt exercises. This candidate has fixed 64-bit modes,
no guest external interrupt lines (GEILEN=0), hardware A/D updates
out of scope (Svade), and no debug address triggers. The direct-mode
trap vector, trap-value address and ordinary guest translation
requirements remain in scope. Page-selected I/O ordering has only
the scoped memory-path evidence above, not a complete ordering proof.

#### Discovery vector element alignment

`Zicclsm` covers ordinary misaligned vector as well as scalar memory
accesses in qualifying main memory. The discovery candidate previously
trapped all misaligned vector elements before their normal RAM access
could complete. Discovery now reuses the checked scalar split-access
path for those elements. Both beats must qualify for vector RAM access,
and a cross-page element must complete both translations and access
checks before either data beat is issued. The earlier aligned-only
experimental vector configuration is unchanged. This does not add
misaligned AMOs, vector I/O access, or atomic split loads and stores.

The new fixtures combine EEW 16, 32 and 64 with M/Bare, HS/Sv39, and
VS/Sv39 plus Sv39x4. They exchange distinct bytes using unit-stride,
strided, indexed, segmented and fault-only-first instructions, including
elements crossing a 2 MiB leaf boundary. They check the result bytes,
guard bytes, and the successful fault-only-first outcome. The old
discovery simulator fails all **9/9** cases. The corrected normal, delayed
(seed 177) and IRQ builds pass **9/9** each. The same ELFs pass **9/9**
on Sail 0.16. A separate boundary test passes with normal and delayed
RAM, checking that a split element cannot read or write beyond the
RAM aperture, and that the in-range bytes and load destination are
untouched.

```sh
make test-rv64-vector-zicclsm test-rv64-vector-zicclsm-boundary \
  EXPERIMENTAL_RVA23_DISCOVERY=1 DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8
```

[RVA23U64 requirements](https://docs.riscv.org/reference/rva23/v1.0/rva23-profiles.html)
and the [profile maintainers' Zicclsm clarification](https://github.com/riscv/riscv-profiles/issues/202).

#### Guest WFI controls and ACT4 disposition

`test-rv64-wfi-guest-controls` crosses VS/VU with all values of
`mstatus.TW` and `hstatus.VTW`. It checks the allowed completion or
exception, saved mode, PC and instruction value. The unconstrained
VS case pairs a locally enabled pending virtual timer with global
guest interrupts disabled. All eight combinations pass on normal,
delayed and ACT4 IRQ builds.

The pinned ACT4 VS WFI timeout binary expects no trap. The IRQ run
instead records a supervisor trap with the virtual-instruction
exception and the WFI instruction value. Immediate trapping in that
case is legal. `tools/act4/audit_rva23_replay.py` reconciles every
pinned ELF and preserves the raw failure while recording the separate
local disposition. It rejects other failures, an unexpected trap
diagnostic, or a missing independent matrix. This is not an upstream
waiver or a certification result.

```sh
make test-rv64-wfi-guest-controls \
  EXPERIMENTAL_RVA23_DISCOVERY=1 DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8
python3 tools/act4/audit_rva23_replay.py ACT_OUTPUT ACT_RUN IRQ_SIM BOOTROM \
  SAIL_JSON DIRECTED_IRQ_LOGS --act-revision 8885b81f0ec407feed6e17ec17da5f8728429357
```

[Hypervisor WFI rules](https://docs.riscv.org/reference/isa/v20240411/priv/hypervisor.html#_hypervisor_status_register_hstatus)
and [upstream test-plan discussion](https://github.com/riscv/riscv-arch-test/issues/2511).

### Instruction encodings in supervisor trap values

`test-rv64-priv-tval` passes **2/2** on the baseline and **5/5** on the
opt-in Linux ISA discovery candidate. The S/U cases compare `scause`,
`sepc` and `stval` to the actual 32-bit instruction or the original
16-bit compressed encoding. One H case checks HS `stval` and zero
`htval` for selected guest virtual-instruction and illegal-instruction
traps. Two additional cases delegate illegal-instruction traps from
VS/VU to VS. They check the exact instruction encoding in the guest
`stval` alias, verify the saved privilege and confirm that the HS
`stval` and `htval` were not changed. This complements the ACT4
page/access-fault fixtures and does not close all `Sstvala` or
`Shvstvala` requirements.

### Guest performance counters

The combined H and Sscofpmf configuration now applies separate VS/VU
filters to retired events and cycle events. VS can only see an overflow
bit in `scountovf` when both `mcounteren` and `hcounteren` allow it.

`test-rv64-h-hpm` passes **4/4** in Verilator. The cases check guest
retirement and cycle filtering, counter/overflow visibility, and host
overflow interrupt priority over a pending guest software interrupt.
The three portable fixtures pass in Sail 0.16. The cycle case uses a
MiNTs event selector and was evaluated in Verilator. The non-H HPM
suite also passes **3/3**.

`test-rv64-h-counter-access` passes **4/4** on the discovery candidate.
It checks writes to the four implemented HPM enable bits of
`scounteren` and `hcounteren` from HS. Across HS, U, VS and VU, it
checks all eight combinations of the corresponding `mcounteren`,
`hcounteren` and `scounteren` bits for counters 3–6, for 128 reads.
Each case checks the returned counter value or the expected exception
and confirms that a denied read leaves the destination register alone.
This covers the sampled `Sscounterenw`/`Shcounterenw` behavior, not
full PMU virtualization.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 EXPERIMENTAL_RVA23_INTEGRATION=1 \
    OBJ_DIR=build/rv64-integration/obj \
    test-rv64-priv-tval test-rv64-h-counter-access test-rv64-h-hpm
```

## Main-memory and trap-value audit

`ACT4_PROFILE=rv64pma` checks a bounded 128 MiB RV64IMAC simulator
against the selected main-memory and trap-value tests. The pinned ACT4
run passes **8/8**. It covers instruction fetch, a constrained LR/SC
loop, atomics, the reservation-size check, hardware Sv39 page-table reads
and three Sstvala files. The latter check S/U traps and page-fault
addresses. Za128rs is included in the reference configuration as the
upstream dependency of Za64rs, with no separate executable selected.

```sh
ACT4_PROFILE=rv64pma bash tools/run-act4.sh
```

#### Ssccptr at the edge of discovery RAM

The candidate's qualifying cacheable main memory for this check is the
128 MiB simulator RAM aperture, `0x80000000` through `0x87ffffff`.
Three new Sv39 fixtures rotate the root, middle and leaf page tables
through a low page, the midpoint and the last page of that RAM window.
The translation reads the last PTE slot of each table, including
the final eight-byte word of RAM when each level occupies the last
page. The fixtures verify a load, instruction fetch and store through
the same mapping, and read back the store at its physical destination.

All three pass on the post-MXR discovery simulator with normal RAM and
seed-177 delayed RAM. Sail 0.16 also agrees on all three identical ELFs.
This checks boundary address and level selection, not every page-table
location, and does not qualify MMIO or the FPGA memory map. See the
[profile requirement](https://docs.riscv.org/reference/rva23/v1.0/rva23-profiles.html#_rva23s64_mandatory_extensions).

```sh
make test-rv64-ssccptr EXPERIMENTAL_RVA23_DISCOVERY=1 \
  DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8
```

For either the Svnapot or Ssccptr ELF set, replay the reference with the
same generated `sail.json` used by the discovery certificate tests.
The checker requires a single successful `tohost` write rather than
inferring a pass from Sail's exit status.

```sh
python3 tools/act4/check_fixture_tohost.py PATH_TO_SAIL_JSON NEW_OUTPUT_DIR \
  build/test/rv64-ssccptr/*.elf
```

The [independent-DMA UVM tests](#aligned-fetch-and-amo-with-an-independent-dma-agent)
exercise selected concurrent cases outside that upstream fixture. Neither
fixture proves LR/SC progress under all allowed contention, a general
platform PMA contract, or Privileged Architecture 1.13 compliance.

## Historical architectural reference checks

Recorded simulator passes include 61,610,275 and 61,282,110 compared instructions
through the BusyBox autotest, from different checkpoints. The exact count is not
a required invariant. The integration compares architectural effects and
synchronizes timer/external interrupts and exceptions; it does not model FPGA
routing, board-level electrical timing or every asynchronous arrival schedule.

Whisper requires an external checkout/library and compatible Linux build
artifacts. It is not installed by the ordinary Linux rebuild. See
[Whisper integration](../tools/whisper_lockstep/README.md) and
[Linux baseline](LINUX_BASELINE.md).

## Not established by these tests

- General architectural certification or complete RVA23 compliance.
- Passing every RV64 architectural test. The legacy `rv64mi-p-breakpoint`
  failure and the remaining ACT4 failures are tracked in their respective suites.
- Long-duration board stability, 250 Hz board operation or a higher CPU clock.
- F/D or vector execution on FPGA, SMP/coherence or a production Linux distribution.
- SD boot, power-cycle/power-loss durability, networking or a Linux graphical console on the board.
- A current board benchmark score or an FPGA-versus-simulator speedup ratio.

Generated test logs and local development records remain outside Git. Published
results summarize configuration-specific evidence and its limits.
