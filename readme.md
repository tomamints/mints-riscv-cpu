# MiNTs-CPU

**MiNTs-CPU is an experimental RV64IMAC RISC-V CPU and SoC written in SystemVerilog.**
It implements an in-order CPU with M/S/U privilege modes, Sv39 virtual memory,
PMP, instruction and data caches, a store buffer, branch prediction, interrupt
controllers and a UART. It builds on the
[cpu.kanataso.net teaching CPU material](https://cpu.kanataso.net/).

The design is developed and evaluated using Verilator, Linux workloads,
architectural lockstep and performance counters. It also boots Linux on a
physical DE0-CV FPGA as one implementation of the configurable CPU.

Highlights from the simulation environment:

- OpenSBI, Linux 6.12 and BusyBox boot through the autotest.
- A historical BusyBox autotest passed lockstep against Whisper for 61,610,275
  committed instructions.
- A separate historical Linux command-loop run measured CPI 2.376 over
  100 million simulated cycles, including boot. This is a workload-specific
  simulation checkpoint, not a result for the DE0-CV profile.

## Architecture

The diagram shows the shared in-order pipeline, its memory paths and the
simulator platform. Instruction-side translation, the I-cache and branch
prediction sit in IF; the integer ALU, branch unit and multiplier/divider in EX;
and the load/store unit, data-side translation, PMP data check and CSR unit in
MEM. Each side has its own TLB and Sv39 page-table walker, and every walker read
is PMP-checked. CPU loads and stores pass through the write-through D-cache and
store buffer and the AMO unit. They then share one request bus with instruction
fetches at the I/D arbiter. Behind the MMIO controller, CPU and DMA traffic
meet at the RAM arbiter. Buses, handshakes and arbitration are simplified.

Amber dashed units are opt-in RTL that is off by default: scalar F/D, vector
execution, hypervisor state with two-stage translation (VS-stage Sv39 and
G-stage Sv39x4) and bit manipulation. The opt-in discovery simulation build
(`EXPERIMENTAL_RVA23_DISCOVERY=1`) enables them together. This is not a complete
RVA23S64 implementation, and none of these units are in the FPGA build.

![MiNTs-CPU architecture: Verilator SoC with the opt-in discovery units](Docs/images/architecture_simulation.svg)

The table at the bottom of the diagram separates the plain Makefile defaults,
the historical Linux simulator rebuild, the discovery simulation build and the
DE0-CV board profile. The DE0-CV build uses the same core RTL without the opt-in
units; see [FPGA implementation](#fpga-implementation). Both diagrams can be
regenerated with `python3 tools/draw-architecture.py`. For source organization,
see [RTL layout](Docs/RTL_LAYOUT.md).

| Component | Role |
|---|---|
| CPU pipeline | In-order IF, ID, EX, MEM and WB stages; integer, multiply/divide, atomic and compressed instructions |
| Frontend | Fetch and issue FIFOs, RVC expansion, and PHT, BTB and return-address-stack prediction when enabled |
| Memory system | Configurable I/D caches, a write-through D-cache with store buffer, an AMO unit and an I/D request arbiter |
| Virtual memory | Separate instruction and data TLBs, each with an Sv39 page-table walker |
| Privileged architecture | M/S/U modes, CSRs, traps, interrupts and eight PMP entries checked on fetch, data and page-table accesses |
| SoC platform | MMIO decode, boot ROM, ACLINT timer/software interrupts, PLIC-compatible external interrupts, UART, DMA and a CPU-priority RAM arbiter |
| Opt-in (simulation) | Scalar F/D, vector execution, H with VS/G-stage translation, and bit manipulation; experimental, not in the default or FPGA builds |

These are configurable implementation features; see the diagram and profile
table below for the settings used by the two Linux environments.

## Verification

The [v0.1.0-rc.1 source release candidate](Docs/releases/v0.1.0-rc.1.md) records
the final regression for the opt-in Verilator configuration, including
standalone Linux/RVV, a Linux KVM guest through BusyBox, and **3,223/3,224**
fixed ACT4 cases. The known WFI failure remains in that count. This is
not a full RVA23S64 or FPGA qualification.

- **Linux simulation:** Verilator boots OpenSBI, Linux and BusyBox through
  `BUSYBOX-TEST-PASS`.
- **RV64 architectural tests:** ACT4 and seeded Sail/Spike comparisons run in Verilator.
  The tested configuration, pass counts, and reproduction steps are documented
  in [test status](Docs/TEST_STATUS.md#rv64-act4-sail-and-spike).
- **Architectural comparison:** historical Whisper lockstep runs compared over
  61 million committed instructions through the BusyBox autotest. This was a
  simulation configuration, not the final FPGA profile.
- **DE0-CV hardware:** Linux and BusyBox run at 20 MHz with 64 MiB SDRAM;
  UART interaction, file operations, CPU load and sleep/resume were exercised.

These are prototype results, not a claim of complete RISC-V certification or
production readiness. See [verification results and limitations](Docs/TEST_STATUS.md).
The [RVA23S64 requirements audit](Docs/CURRENT_STATUS.md#rva23s64-readiness) tracks the gap to that profile.

## Performance checkpoint

A historical Verilator run of the Linux BusyBox command-loop workload measured
**CPI 2.376** (IPC approximately 0.420): 42,079,566 instructions retired over
100 million simulated cycles. This window includes Linux boot and uses a 16 KiB
write-through D-cache with an 8-entry store buffer. An earlier checkpoint under
the same workload recorded CPI 2.393. These are simulation measurements for
comparing changes, not results for the DE0-CV FPGA configuration.

See [Linux performance baseline](Docs/LINUX_BASELINE.md) for the workload,
configuration and measurement limits, and [performance counters](Docs/PERFORMANCE_COUNTERS.md)
for simulator instrumentation.

## Simulator and FPGA profiles

The table compares the Linux simulator rebuild profile with the validated board
profile. They are selected configurations, not the maximum capacities of the RTL.

| Parameter | Linux simulator rebuild | DE0-CV FPGA |
|---|---:|---:|
| RAM | 128 MiB simulated | 64 MiB SDRAM |
| I-cache / D-cache | 4 KiB / 16 KiB | 1 KiB / 1 KiB |
| Cache line | 32 B | 32 B |
| Store buffer | 8 entries | 4 entries |
| ITLB / DTLB | 8 entries each | 2 entries each |
| Branch prediction | Enabled | Disabled |
| D-cache policy | Write-through | Write-through |
| Hardware timer timebase | 50 MHz | 20 MHz |
| Linux userspace | BusyBox autotest | Interactive BusyBox shell |

The plain Makefile defaults differ from the Linux simulator rebuild profile.
The opt-in discovery simulation build is a third configuration with 64-byte
cache blocks; the architecture diagram's profile table lists all four.
A separate [bare-metal benchmark comparison](Docs/PERFORMANCE_COUNTERS.md#controlled-bare-metal-comparison)
compares these CPU configurations in Verilator using identical ELFs and
simulated RAM. No physical-board performance comparison is claimed. See
[current status](Docs/CURRENT_STATUS.md) for details.

## Run in Verilator

With Docker Desktop running on Apple Silicon:

```sh
bash tools/rebuild-linux.sh all
bash tools/run-linux.sh
```

The first command builds the required artifacts; the second runs the simulation.
See [clean rebuild and dependencies](Docs/REBUILD_FROM_CLEAN.md).

## FPGA implementation

The DE0-CV profile uses 1 KiB instruction and data caches, two entries per TLB,
and disabled branch prediction. Its physical implementation passed timing at
20 MHz and used 17,269 / 18,480 ALMs. The tested build passed setup, hold,
recovery and removal checks at all four timing corners, with worst setup slack
of +2.168 ns. This is a validated operating point, not a measured maximum frequency.

The board build keeps the shared pipeline and core_top, including the D-cache,
AMO unit, MMIO controller, DMA engine and RAM arbiter. It leaves out the opt-in
FP, vector, hypervisor and bit-manipulation RTL, and the branch predictor is
present but disabled. The board-specific parts replace the simulator's UART
console, debug window and RAM model with a physical UART, a board I/O window
(GPIO, VGA text queue and microSD SPI host) and a RAM port. Outside core_top, a
JTAG loader owns that port until it has written and verified the image. The SDRAM
adapter, bridge and controller then connect it to 64 MiB of SDRAM. The diagram
uses the simulator view's layout so the shared and board-specific parts line up.

![MiNTs-CPU architecture: DE0-CV FPGA build](Docs/images/architecture_fpga.svg)

VGA command acknowledgement and microSD file read/write were exercised; VGA
monitor output, SD boot and long-duration stability remain unverified.

[**DE0-CV Linux guide →**](fpga/de0-cv/soc/README.md)

Additional details: [current status and profile comparison](Docs/CURRENT_STATUS.md),
[MiNTs Life](examples/life/README.md), [GPIO](examples/boardctl/README.md),
[VGA](fpga/de0-cv/vga/README.md), and [microSD](fpga/de0-cv/sd/README.md).

## Scope and limitations

The baseline simulator and the validated DE0-CV profile run static RV64IMAC /
LP64 userspace. Floating-point F/D, vector execution and hypervisor support
are exercised separately in [opt-in Verilator configurations](Docs/TEST_STATUS.md#opt-in-linux-isa-discovery-candidate),
not in the default simulator or the FPGA profile. SMP, cache coherence and full
RVA23S64 compliance are not claimed.

The board root filesystem is a RAM-based initramfs. microSD is additional
storage. Long-duration stability and 250 Hz board operation are not established.
Experimental write-back cache support is outside the validated board profile.

## Documentation and license

- [Documentation index](Docs/README.md)
- [Linux setup](Docs/LINUX_SETUP.md) and [clean rebuild](Docs/REBUILD_FROM_CLEAN.md)
- [Performance counters](Docs/PERFORMANCE_COUNTERS.md) and [simulation baseline](Docs/LINUX_BASELINE.md)
- [BSD 3-Clause license](LICENSE) and [copyright / third-party notices](NOTICE)

Copyright (c) 2026, MiNTs Co., Ltd. The project's original
contributions are available under the [BSD 3-Clause license](LICENSE), except
where a file or component specifies otherwise. Textbook-derived portions retain
Kanata Abe's copyright notice and BSD 3-Clause terms.
`tools/prepare-board-linux.py` remains GPL-2.0-only; external dependencies and
other third-party material retain their respective licenses. See [NOTICE](NOTICE).

[Tenstorrent Whisper](https://github.com/tenstorrent/whisper) is an optional
architectural reference licensed under Apache 2.0. External source trees retain
their own licenses. Proprietary Quartus installers, build outputs and local
development records are not distributed in this repository.
