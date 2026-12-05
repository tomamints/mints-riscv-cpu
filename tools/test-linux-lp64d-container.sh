#!/usr/bin/env bash
# Invoked by tools/test-linux-lp64d.sh.
set -euo pipefail
cd /repo
: "${OUT:?Set OUT to an isolated run directory}"
out=$(realpath "$OUT")
if [[ -n ${LP64D_SIM:-} && ! -x $LP64D_SIM ]]; then
    echo "LP64D_SIM is not executable inside the container: $LP64D_SIM" >&2
    exit 2
fi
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
if [[ -n ${LP64D_SIM:-} ]]; then
    echo "Building OpenSBI and using simulator $LP64D_SIM"
else
    echo "Building OpenSBI and the RV64GC simulator"
fi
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
    if [[ -z ${LP64D_SIM:-} ]]; then
        make -j"$jobs" build EXPERIMENTAL_RV64GC=1 OBJ_DIR="$OUT/obj" \
            DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8 OPT_FAST=-O3 OPT_SLOW=-O2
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

make opensbi-ram-image linux-bootrom-build PLATFORM_PROFILE=legacy \
    PLATFORM_BUILD_DIR="$OUT/platform" DTS=platform/riscv_cpu_rv64gc.dts \
    OPENSBI_BIN="$out/fw_jump.bin" LINUX_IMAGE_BIN="$out/Image" > "$out/image-build.log" 2>&1

echo "Booting the LP64D context-switch test"
sim=${LP64D_SIM:-"$out/obj/sim"}
sha256sum "$sim" "$out/platform/bootrom_linux.hex" "$out/platform/opensbi_ram.hex" > "$out/replay-inputs.sha256"
timeout --kill-after=5 "${LP64D_TIMEOUT:-1200}" python3 -u tools/run-linux-lp64d.py --require-mixed \
    "$sim" "$out/platform/bootrom_linux.hex" "$out/platform/opensbi_ram.hex" "$out/uart.log"
sha256sum -c "$out/replay-inputs.sha256"
