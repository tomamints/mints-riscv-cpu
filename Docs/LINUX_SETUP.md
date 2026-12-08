# Linux Setup

MiNTs-CPU has two standard Linux targets. Both use OpenSBI v1.3.1, Linux 6.12 and a
statically linked BusyBox 1.36.1 initramfs for RV64IMAC / LP64. Prebuilt
riscv64 floating-point ABI userspace is not suitable for this CPU.

## Choose the platform

| Item | `legacy` (default) | `de0cv64` |
|---|---|---|
| Execution target | Verilator | Physical DE0-CV |
| RAM | 128 MiB at `0x80000000` | 64 MiB at `0x80000000` |
| Linux address | `0x80200000` | `0x80200000` |
| DTB load address | `0x87f00000` | `0x83f00000` |
| DTS | `platform/riscv_cpu.dts` | `platform/riscv_cpu_de0cv64.dts` |
| DTB hardware timebase | 50 MHz | 20 MHz |
| Default init | BusyBox autotest | Interactive BusyBox shell |
| Kernel fragments | `linux_minbringup.fragment` | Minimum fragment plus `linux_de0cv.fragment` |
| Generated platform directory | `build/platform/` | `build/platform/de0cv64/` |

The board profile also enables `CONFIG_UIO` and `CONFIG_UIO_PDRV_GENIRQ`. Its
DTS binds `mints,de0cv-gpio` to the built-in UIO driver using the board boot
argument, producing `/dev/uio0` for `boardctl` and `life --board`. The eight-byte
register requires the GPIO-enabled FPGA image. See [GPIO setup](../examples/boardctl/README.md).

The board kernel uses 100 Hz periodic scheduler ticks, with NO_HZ_IDLE and
HIGH_RES_TIMERS disabled, while retaining `riscv_clocksource`. The hardware
counter and CPU both run at 20 MHz. The board DTS includes explicit ISA base
and extension properties for Linux configurations without deprecated ISA-string
fallback. Do not substitute the legacy DTS or kernel for the board defaults.

## Build and run in Verilator

With Docker Desktop running, execute from the repository root:

```sh
bash tools/rebuild-linux.sh all
bash tools/run-linux.sh
```

The build wrapper prepares dependencies and a Linux executable simulator.
The run wrapper executes it in Docker; no FPGA is required. Expected result:

```text
BUSYBOX-TEST-BEGIN
...
BUSYBOX-TEST-PASS
```

The autotest ends in a sleep loop, not an interactive shell. The wrapper uses
a 300-million-cycle limit. Use `OPENSBI_CYCLES=0 bash tools/run-linux.sh` for
an unlimited run. Linux build dependencies and separate stages are described
in [Rebuild from clean](REBUILD_FROM_CLEAN.md).

## Experimental VS Linux smoke test

This separate Verilator fixture boots the legacy Linux 6.12 BusyBox
autotest kernel in VS mode with hardware VS-stage Sv39 and G-stage
Sv39x4. A single-hart test monitor supplies the SBI timer and maps RAM
and the UART for the guest. It is not a host Linux/KVM setup. The
normal simulator and DE0-CV boot targets are unchanged.

After building the legacy autotest kernel as above, run:

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 test-rv64-h-linux EXPERIMENTAL_H_VMEM=1 EXPERIMENTAL_H_G_TLB=1 \
  OBJ_DIR=build/h-linux-smoke/obj TEST_BUILD_DIR=build/h-linux-smoke/test \
  H_LINUX_DIR=build/h-linux-smoke \
  LINUX_IMAGE_BIN=build/external/linux-out/Image-linux-6.12-riscv64-busybox-autotest-initramfs
```

The command saves `build/h-linux-smoke/uart.log` and succeeds only after
the monitor reports VS entry and virtual timer injection, Linux switches
to `riscv_clocksource`, and the guest prints `BUSYBOX-TEST-PASS`. It then prints `H-LINUX-SMOKE-PASS` and stops
the simulator. For the kernel entry ABI, see the
[Linux RISC-V boot requirements](https://docs.kernel.org/arch/riscv/boot.html).

## Experimental Linux KVM smoke test

The KVM fixture boots OpenSBI and a Linux 6.12 host on the Verilator
model. The simulator-only `EXPERIMENTAL_H_KVM=1` configuration exposes H
in `misa` and enables the guest translation cache. The normal simulator
and FPGA profiles do not change.

Build the legacy OpenSBI and BusyBox autotest kernel as above, then run:

```sh
bash tools/run-h-kvm.sh
```

The host `/init` uses the Linux KVM ABI to open `/dev/kvm`, make a VM
and run four RV64 probe instructions. The expected guest UART write
through `KVM_EXIT_MMIO` produces `KVM-HOST-SMOKE-PASS`. With
`H_KVM_HOST_ONLY=1` the runner stops there. Otherwise the same init
starts a fresh VM with the BusyBox autotest Linux image and a polling
UART, and requires both the guest's `BUSYBOX-TEST-PASS` and the host
runner's `KVM-GUEST-SMOKE-PASS`.

Verified in Verilator with Linux 6.12 both as the KVM host and as the
guest. The host selected Sv39x4, the guest used `riscv_clocksource`,
and BusyBox completed the command and temporary-file tests. One
independently rebuilt boot image originally failed before the pass marker.
That image now also passes with the frontend prediction-recovery fix.
The ROM and RAM image hashes and the simulator configuration matched in
the before/after comparison. See the
[frontend regression results](TEST_STATUS.md#combined-rv64-verification)
for the scope of the controlled tests.

Build output and the UART transcript are isolated under `build/h-kvm/`.
The run records SHA-256 hashes of the simulator, ROM image and RAM image.
With the same toolchain and the same guest and firmware binaries, two
fresh host builds in separate directories produced identical host
kernel and RAM images.
`H_KVM_SKIP_BUILD=1` reruns the existing bit-exact images. To reuse
existing input binaries when building, set `OPENSBI_BIN` and
`GUEST_IMAGE` to paths inside the repository. The
[KVM ABI documentation](https://www.kernel.org/doc/html/v6.12/virt/kvm/api.html)
describes the VM, vCPU, memory-slot and MMIO interfaces.

This fixture is single-hart and uses no virtual disk or interrupt
controller. It is not full hypervisor conformance or FPGA signoff.

The GitHub workflow runs the short API/MMIO probe for changes and the
full guest boot on its weekly schedule or when manually dispatched. A
fresh host-only build does not require a guest kernel image.
The [full GitHub Actions run](https://github.com/tomamints/mints-riscv-cpu/actions/runs/47965218004)
built the Linux host and guest from source on a GitHub-hosted Ubuntu
runner and reached both `BUSYBOX-TEST-PASS` and `KVM-GUEST-SMOKE-PASS`.
That run used the H-only Verilator profile. The vector and discovery
configurations below have separate verification results.

### KVM and RVV on the same simulator

The combined test first switches between two vCPUs in separate VMs. They
load different patterns into all 32 vector registers, pause, and read
back their registers plus four vector CSRs on resumption. A concurrent
host Linux process keeps a third pattern live without making a system
call. It checks its own state after the guest switches. The one physical
hart still runs only one context at a time.

```sh
bash tools/setup-hardfloat.sh
H_KVM_DIR=build/h-kvm-rvv H_KVM_INTEGRATED=1 bash tools/run-h-kvm.sh
```

The runner requires `KVM-VECTOR-CONTEXT-PASS` before the Linux guest
boot markers. After the frontend prediction-recovery fix, the combined
Verilator run passed the host and two-guest vector context check, then
booted a Linux guest and completed its BusyBox autotest. Ordinary Linux
and the standalone Linux RVV workload passed on that same simulator
executable. To run just the API/MMIO and vector tests without a
Linux guest image, also set `H_KVM_HOST_ONLY=1`. Test-only DT
properties expose V and H to the host Linux kernel. The fixture boot
ROM grants the supporting state-enable permissions before starting
OpenSBI v1.3.1. The regular and FPGA boot ROMs keep their existing behavior.

`H_KVM_SIM=build/.../sim` reuses an existing combined simulator inside
the checkout, with its SHA-256 recorded in the run directory. See
[combined RV64 verification](TEST_STATUS.md#combined-rv64-verification).

#### Replay KVM on the discovery candidate

Build the separate candidate, then point the runner at the saved full
integrated KVM fixture. The example uses the output directory from the
preceding integrated build. Keep its ROM and RAM images unchanged to
compare runs.

```sh
bash tools/setup-hardfloat.sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 \
  make -j4 EXPERIMENTAL_RVA23_DISCOVERY=1 DCACHE_LINE_COUNT=512 \
    DCACHE_STORE_BUFFER_DEPTH=8 OPT_FAST="-O3 -march=native" \
    OBJ_DIR=build/isa-discovery/candidate/obj build

H_KVM_DIR=build/h-kvm-rvv H_KVM_INTEGRATED=1 H_KVM_SKIP_BUILD=1 \
  H_KVM_SIM=build/isa-discovery/candidate/obj/sim bash tools/run-h-kvm.sh
```

The [discovery candidate test](TEST_STATUS.md#full-kvm-guest-boot-on-the-discovery-candidate)
passed the host, vector context and Linux guest checks. The full
cycle-accurate run can take several hours.

For a diagnostic Verilator invocation, `+TRACE_RECENT_TRAP_PC=<hex>`
dumps up to 256 recent writeback records on the first trap at the
specified PC. `+TRACE_MEM_WATCH_ADDR=<hex>` records retired memory
accesses to a selected virtual address with both address views and
the transfer data. `+TRACE_WINDOW_BEGIN=<cycle> +TRACE_WINDOW_END=<cycle>`
limits retirement output to an inclusive decimal cycle range.
These options are simulation-only.

To boot ordinary, non-virtualized BusyBox Linux on the discovery
simulator, first build the candidate executable above and the legacy
Linux and OpenSBI inputs from [Build and run in Verilator](#build-and-run-in-verilator).
This check uses the legacy device tree and does not require the KVM
replay to have finished.

```sh
docker run --rm --init -v "$PWD:/repo" -w /repo mints-linux-verilator:5.046 bash -ec '
  sim=build/isa-discovery/candidate/obj/sim
  d=build/isa-discovery/candidate/plain-linux
  test -x "$sim" || { echo "Build the discovery candidate executable first." >&2; exit 1; }
  make opensbi-ram-image linux-bootrom-build PLATFORM_PROFILE=legacy PLATFORM_BUILD_DIR="$d" \
    OPENSBI_BIN=build/external/opensbi/build/platform/generic/firmware/fw_jump.bin \
    LINUX_IMAGE_BIN=build/external/linux-out/Image-linux-6.12-riscv64-busybox-autotest-initramfs
  exec python3 tools/run-h-kvm-smoke.py --plain-linux --log "$d/uart.log" -- \
    "$sim" "$d/bootrom_linux.hex" "$d/opensbi_ram.hex" 2200000000
'
```

To replay already-built standalone RVV images, use the same smoke
monitor with `--rvv-userspace`. It requires discovery, the compiled C
workload, Linux context switching and signal handling before
`RVV-TEST-PASS`.

```sh
# Inside the Linux/Verilator container, using saved RVV input images.
sha256sum -c "$fixture_manifest"
python3 tools/run-h-kvm-smoke.py --rvv-userspace --log "$output/rvv-uart.log" -- \
  "$sim" "$bootrom" "$ram" 2200000000
sha256sum -c "$fixture_manifest"
```

Use a manifest created from the simulator and original boot ROM and RAM
images when pinning a replay. Run ordinary Linux, RVV userspace and KVM
with the same executable but their own boot images and UART logs.

## Build for DE0-CV

```sh
PLATFORM_PROFILE=de0cv64 bash tools/rebuild-linux.sh all
```

This produces the interactive board RAM image, including the static
[MiNTs Life C application](../examples/life/README.md) as `/bin/life`, plus the GPIO client `/bin/boardctl`. It does not build Quartus
hardware or program the FPGA. Follow the [board guide](../fpga/de0-cv/soc/README.md)
for prerequisites, wiring, synthesis, timing signoff, SRAM programming and UART.

With existing dependencies, rebuild only the kernel and RAM image:

```sh
PLATFORM_PROFILE=de0cv64 bash tools/rebuild-linux.sh kernel
PLATFORM_PROFILE=de0cv64 bash tools/rebuild-linux.sh image
```

`KERNEL_INIT_MODE` can explicitly select an initramfs mode supported by
`tools/build-busybox-initramfs.sh`. Defaults are `autotest` for `legacy` and
`default` for `de0cv64`. Changing this variable requires rebuilding the kernel
before generating the RAM image.

## Generated artifacts

| Artifact | Path |
|---|---|
| OpenSBI firmware | `build/external/opensbi/build/platform/generic/firmware/fw_jump.bin` |
| OpenSBI symbols for lockstep | Same directory, `fw_jump.elf` |
| Legacy DTB / RAM image | `build/platform/riscv_cpu.dtb`, `opensbi_ram.hex` |
| Board DTB / RAM image | `build/platform/de0cv64/riscv_cpu.dtb`, `opensbi_ram.hex` |
| Legacy autotest kernel | `build/external/linux-out/Image-linux-6.12-riscv64-busybox-autotest-initramfs` |
| Board interactive kernel | `build/external/linux-out/Image-linux-6.12-riscv64-busybox-default-initramfs-de0cv64` |
| Board kernel config / symbols | `build/linux-build-busybox-default-de0cv64/` |

Linux sources reside in Docker volume `mints-linux-sources`, avoiding macOS
case-insensitive filename collisions. Generated artifacts and Linux compiler
executables reside in `build/`; those executables run inside the container.
The board kernel's `-de0cv64` suffix keeps it separate from legacy output.

Whisper lockstep is a separate workflow with additional prerequisites; the
normal Linux rebuild does not install the reference model. See
[the reference integration guide](../tools/whisper_lockstep/README.md) and
[test status](TEST_STATUS.md).
