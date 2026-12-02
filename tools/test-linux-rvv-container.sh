#!/usr/bin/env bash
# Invoked in the Linux toolchain image by test-linux-rvv.sh.
set -euo pipefail
: "${OUT:?Set OUT to an isolated run directory}"
out=$(realpath "$OUT")
jobs=${JOBS:-5}
sim=${RVV_SIM:-$out/obj/sim}
riscv64-linux-gnu-gcc -march=rv64gc -mabi=lp64d -O2 -Wall -Wextra -Werror \
    -ffreestanding -fno-stack-protector -msmall-data-limit=0 -mno-relax \
    -nostdlib -static -no-pie -Wl,-e,_start \
    tb/sw/linux/rvv_context.c tb/sw/linux/rvv_context.S "$out/rv64-vector-c/workload.o" -o "$out/init"
riscv64-linux-gnu-readelf -h -A "$out/init" > "$out/init-elf.txt"

if [[ ${1:-} == --reuse-build ]]; then
    test -s "$out/Image" && test -s "$out/fw_jump.bin" &&
        test -x "$sim" && test -x "$out/kernel/usr/gen_init_cpio"
else
    src=/sources/linux-6.12
    work=$(mktemp -d /tmp/mints-rvv.XXXXXX)
    trap 'rm -rf -- "$work"' EXIT

    if [[ ! -f "$src/Makefile" ]]; then
        archive=/sources/linux-6.12.tar.xz
        if [[ ! -f "$archive" ]]; then
            curl -fL --retry 3 https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.12.tar.xz -o "$work/linux.tar.xz"
            mv "$work/linux.tar.xz" "$archive"
        fi
        echo "b1a2562be56e42afb3f8489d4c2a7ac472ac23098f1ef1c1e40da601f54625eb  $archive" | sha256sum -c -
        tar -xJf "$archive" -C /sources
    fi

    echo "Building Linux 6.12 with its vector userspace support"
    (
        export KBUILD_BUILD_USER=mints KBUILD_BUILD_HOST=verilator
        export KBUILD_BUILD_TIMESTAMP='2024-11-17 00:00:00 UTC' KBUILD_BUILD_VERSION=1
        kernel=$out/kernel
        mkdir -p "$kernel"
        k=(make -C "$src" O="$kernel" ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu-)
        "${k[@]}" allnoconfig
        (cd "$kernel" && "$src/scripts/kconfig/merge_config.sh" -m .config /repo/platform/linux_minbringup.fragment)
        "$src/scripts/config" --file "$kernel/.config" --enable FPU --enable RISCV_ISA_V \
            --enable RISCV_ISA_V_DEFAULT_ENABLE --disable RISCV_ISA_V_PREEMPTIVE
        "${k[@]}" olddefconfig
        grep -qx 'CONFIG_RISCV_ISA_V=y' "$kernel/.config"
        cp "$kernel/.config" "$out/linux.config"
        "${k[@]}" -j"$jobs" Image
        cp "$kernel/arch/riscv/boot/Image" "$out/Image"
    ) > "$out/kernel-build.log" 2>&1 &
    kernel_job=$!

    echo "Building OpenSBI and the experimental vector simulator"
    (
        opensbi_rev=057eb10b6d523540012e6947d5c9f63e95244e94 # v1.3.1
        git init -q "$work/opensbi"
        git -C "$work/opensbi" fetch -q --depth=1 https://github.com/riscv-software-src/opensbi.git "$opensbi_rev"
        git -C "$work/opensbi" checkout -q --detach FETCH_HEAD
        make -C "$work/opensbi" PLATFORM=generic CROSS_COMPILE=riscv64-unknown-elf- -j"$jobs"
        cp "$work/opensbi/build/platform/generic/firmware/"fw_jump.{bin,elf} "$out/"
        if [[ -z ${RVV_SIM:-} ]]; then
            make -j"$jobs" build EXPERIMENTAL_VECTOR_FP=1 OBJ_DIR="$OUT/obj" \
                DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8 OPT_FAST=-O3 OPT_SLOW=-O2
        else
            test -x "$sim"
        fi
    ) > "$out/simulator-build.log" 2>&1 &
    sim_job=$!

    build_status=0
    wait "$kernel_job" || build_status=1
    wait "$sim_job" || build_status=1
    if (( build_status != 0 )); then
        echo "Build failed. See $out/kernel-build.log and $out/simulator-build.log" >&2
        exit 1
    fi
fi

# Separate external initramfs so changing an assertion does not require
# modifying or relinking the kernel. The test DT exposes 64 MiB of RAM.
cat > "$out/initramfs.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
file /init $out/init 0755 0 0
LIST
"$out/kernel/usr/gen_init_cpio" -t 1731801600 "$out/initramfs.list" > "$out/initramfs.cpio"
make linux-bootrom-build "$OUT/platform/riscv_cpu.dtb" PLATFORM_PROFILE=legacy \
    PLATFORM_BUILD_DIR="$OUT/platform" DTS=platform/riscv_cpu_rv64gcv.dts > "$out/image-build.log" 2>&1
dtb=$out/platform/riscv_cpu.dtb
initrd_size=$(stat -c %s "$out/initramfs.cpio")
fdtput -t x "$dtb" /chosen linux,initrd-start 0 83000000
fdtput -t x "$dtb" /chosen linux,initrd-end 0 "$(printf %x "$((0x83000000 + initrd_size))")"
python3 tools/make_linux_ram_hex.py --payload "$out/fw_jump.bin" --dtb "$dtb" \
    --dtb-offset 0x7f00000 --size 0x8000000 --reserve 0x2200000:0x10000:opensbi-fdt-copy \
    --blob "0x200000:$out/Image" --blob "0x3000000:$out/initramfs.cpio" \
    -o "$out/platform/opensbi_ram.hex" >> "$out/image-build.log" 2>&1
sha256sum "$out"/{Image,init,initramfs.cpio,fw_jump.bin} "$dtb" "$sim" > "$out/artifacts.sha256"

echo "Booting the Linux RVV userspace test"
timeout --kill-after=5 "${RVV_TIMEOUT:-1800}" python3 -u - "$out" "$sim" <<'PY'
from pathlib import Path
import subprocess
import sys

out = Path(sys.argv[1])
cmd = [sys.argv[2], out / "platform/bootrom_linux.hex", out / "platform/opensbi_ram.hex", "0"]
expected = {
    b"RVV-DISCOVERY-PASS vlenb=16",
    b"RVV-C-WORKLOAD-PASS lengths=12",
    b"RVV-CONTEXT-PASS tasks=2 rounds_per_task=8 registers=32 csrs=4",
    b"RVV-SIGNAL-PASS deliveries=8 registers=32 csrs=4",
}
with (out / "uart.log").open("wb") as log, subprocess.Popen(
    cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT
) as proc:
    try:
        for line in proc.stdout:
            log.write(line)
            log.flush()
            sys.stdout.buffer.write(line)
            marker = line.strip()
            expected.discard(marker)
            if marker == b"RVV-TEST-PASS":
                if expected:
                    sys.exit(f"Missing RVV subtest markers: {sorted(expected)!r}")
                sys.exit(0)
            if marker.startswith(b"RVV-TEST-FAIL") or b"Kernel panic - not syncing" in marker:
                sys.exit(1)
        sys.exit("Simulation stopped without RVV-TEST-PASS")
    finally:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
PY
