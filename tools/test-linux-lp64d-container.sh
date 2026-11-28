#!/usr/bin/env bash
# Invoked by tools/test-linux-lp64d.sh.
set -euo pipefail
cd /repo
: "${OUT:?Set OUT to an isolated run directory}"
out=$(realpath "$OUT")
jobs=${JOBS:-4}
work=$(mktemp -d /tmp/mints-lp64d.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
src=/sources/linux-6.12

if [[ ! -f "$src/Makefile" ]]; then
    archive=/sources/linux-6.12.tar.xz
    if [[ ! -f "$archive" ]]; then
        curl -fL --retry 3 https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.12.tar.xz -o "$work/linux.tar.xz"
        mv "$work/linux.tar.xz" "$archive"
    fi
    echo "b1a2562be56e42afb3f8489d4c2a7ac472ac23098f1ef1c1e40da601f54625eb  $archive" | sha256sum -c -
    tar -xJf "$archive" -C /sources
fi

riscv64-linux-gnu-gcc -march=rv64gc -mabi=lp64d -O2 -Wall -Wextra -Werror \
    -ffreestanding -fno-stack-protector -msmall-data-limit=0 -mno-relax \
    -nostdlib -static -no-pie -Wl,-e,_start \
    tb/sw/linux/fp_context.c tb/sw/linux/fp_context.S -o "$out/init"
riscv64-linux-gnu-readelf -h -A "$out/init" > "$out/init-elf.txt"
grep -q 'double-float ABI' "$out/init-elf.txt"
cat > "$out/initramfs.list" <<EOF
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
file /init $out/init 0755 0 0
EOF

echo "Building Linux 6.12 with FPU and the LP64D initramfs"
(
    export KBUILD_BUILD_USER=mints KBUILD_BUILD_HOST=verilator
    export KBUILD_BUILD_TIMESTAMP='2024-11-17 00:00:00 UTC' KBUILD_BUILD_VERSION=1
    kernel=$work/linux
    mkdir -p "$kernel"
    make -C "$src" O="$kernel" ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- allnoconfig
    (cd "$kernel" && "$src/scripts/kconfig/merge_config.sh" -m .config /repo/platform/linux_minbringup.fragment)
    "$src/scripts/config" --file "$kernel/.config" --enable FPU \
        --set-str INITRAMFS_SOURCE "$out/initramfs.list"
    make -C "$src" O="$kernel" ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- olddefconfig
    grep -qx 'CONFIG_FPU=y' "$kernel/.config"
    cp "$kernel/.config" "$out/linux.config"
    make -C "$src" O="$kernel" ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- -j"$jobs" Image
    cp "$kernel/arch/riscv/boot/Image" "$out/Image"
) > "$out/kernel-build.log" 2>&1 &
kernel_job=$!
echo "Building OpenSBI and the RV64GC simulator"
(
    opensbi_rev=057eb10b6d523540012e6947d5c9f63e95244e94 # v1.3.1
    git init -q "$work/opensbi"
    git -C "$work/opensbi" fetch -q --depth=1 https://github.com/riscv-software-src/opensbi.git "$opensbi_rev"
    git -C "$work/opensbi" checkout -q --detach FETCH_HEAD
    make -C "$work/opensbi" PLATFORM=generic CROSS_COMPILE=riscv64-unknown-elf- -j"$jobs"
    cp "$work/opensbi/build/platform/generic/firmware/fw_jump.bin" "$out/"
    cp "$work/opensbi/build/platform/generic/firmware/fw_jump.elf" "$out/"
    # Relative OBJ_DIR so the generated Verilator Makefile can find its C++ harness.
    # Optimize host C++ for a full kernel boot. This does not change RTL timing.
    make -j"$jobs" build EXPERIMENTAL_RV64GC=1 OBJ_DIR="$OUT/obj" \
        DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8 OPT_FAST=-O3 OPT_SLOW=-O2
) > "$out/simulator-build.log" 2>&1 &
sim_job=$!

build_status=0
wait "$kernel_job" || build_status=1
wait "$sim_job" || build_status=1
if (( build_status != 0 )); then
    echo "Build failed. See $out/kernel-build.log and $out/simulator-build.log" >&2
    exit 1
fi

make opensbi-ram-image linux-bootrom-build PLATFORM_PROFILE=legacy \
    PLATFORM_BUILD_DIR="$OUT/platform" DTS=platform/riscv_cpu_rv64gc.dts \
    OPENSBI_BIN="$out/fw_jump.bin" LINUX_IMAGE_BIN="$out/Image" > "$out/image-build.log" 2>&1

echo "Booting the LP64D context-switch test"
timeout --kill-after=5 "${LP64D_TIMEOUT:-1200}" python3 -u - "$out" <<'PY'
from pathlib import Path
import subprocess
import sys

out = Path(sys.argv[1])
cmd = [out / "obj/sim", out / "platform/bootrom_linux.hex", out / "platform/opensbi_ram.hex", "0"]
abi_ok = context_ok = False
with (out / "uart.log").open("wb") as log, subprocess.Popen(
    cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT
) as proc:
    try:
        for line in proc.stdout:
            log.write(line)
            log.flush()
            sys.stdout.buffer.write(line)
            marker = line.strip()
            abi_ok |= marker == b"LP64D-ABI-PASS"
            context_ok |= marker == b"LP64D-CONTEXT-PASS tasks=2 rounds_per_task=64 fprs_per_task=32 fcsr=checked"
            if marker == b"LP64D-TEST-PASS" and abi_ok and context_ok:
                sys.exit(0)
            if marker.startswith(b"LP64D-TEST-FAIL") or b"Kernel panic - not syncing" in marker:
                sys.exit(1)
        sys.exit("Simulation ended without a verified LP64D pass marker")
    finally:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
PY
