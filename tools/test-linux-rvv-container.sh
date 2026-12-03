#!/usr/bin/env bash
# Invoked in the Linux toolchain image by test-linux-rvv.sh.
set -euo pipefail
: "${OUT:?Set OUT to an isolated run directory}"
out=$(realpath "$OUT")
jobs=${JOBS:-5}
sim=${RVV_SIM:-$out/obj/sim}
discovery=${RVV_DISCOVERY:-0}
case "$discovery" in
    0) march=rv64gc; candidate_cflags=(); sim_flags=(EXPERIMENTAL_VECTOR_FP=1); default_timeout=1800 ;;
    1) march=rv64gc_zba_zbb_zbs_zicboz; candidate_cflags=(-DMINTS_TEST_RVA23_DISCOVERY)
       sim_flags=(EXPERIMENTAL_RVA23_DISCOVERY=1); default_timeout=5400 ;;
    *) echo "RVV_DISCOVERY must be 0 or 1" >&2; exit 2 ;;
esac
baseline_sim=${RVV_NEGATIVE_SIM:-$out/baseline/obj/sim}
riscv64-linux-gnu-gcc -march="$march" "${candidate_cflags[@]}" -mabi=lp64d -O2 -Wall -Wextra -Werror \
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
        if [[ $discovery == 1 ]]; then
            "$src/scripts/config" --file "$kernel/.config" --enable RISCV_ISA_FALLBACK \
                --enable RISCV_ISA_ZICBOM --enable RISCV_ISA_ZICBOZ
        fi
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
            make -j"$jobs" build "${sim_flags[@]}" OBJ_DIR="$OUT/obj" \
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

# External initramfs keeps the kernel identical for the positive and negative runs.
prepare_fixture() {
    local dest=$1 init=$2 mode=$3
    local profile=(DTS=platform/riscv_cpu_rv64gcv.dts)
    if [[ $mode == candidate ]]; then profile=(EXPERIMENTAL_RVA23_DISCOVERY=1); fi
    if [[ $mode == baseline ]]; then profile=(DTS=platform/riscv_cpu.dts); fi
    mkdir -p "$dest"
    cat > "$dest/initramfs.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
file /init $init 0755 0 0
LIST
    "$out/kernel/usr/gen_init_cpio" -t 1731801600 "$dest/initramfs.list" > "$dest/initramfs.cpio"
    make linux-bootrom-build "$dest/platform/riscv_cpu.dtb" PLATFORM_PROFILE=legacy \
        PLATFORM_BUILD_DIR="$dest/platform" "${profile[@]}" > "$dest/image-build.log" 2>&1
    local dtb="$dest/platform/riscv_cpu.dtb" initrd_size
    initrd_size=$(stat -c %s "$dest/initramfs.cpio")
    if [[ $mode == baseline ]]; then
        # Equal RAM size and kernel, but no candidate ISA extensions.
        fdtput -t x "$dtb" /memory@80000000 reg 0 80000000 0 04000000
    fi
    fdtput -t x "$dtb" /chosen linux,initrd-start 0 83000000
    fdtput -t x "$dtb" /chosen linux,initrd-end 0 "$(printf %x "$((0x83000000 + initrd_size))")"
    python3 tools/make_linux_ram_hex.py --payload "$out/fw_jump.bin" --dtb "$dtb" \
        --dtb-offset 0x7f00000 --size 0x8000000 --reserve 0x2200000:0x10000:opensbi-fdt-copy \
        --blob "0x200000:$out/Image" --blob "0x3000000:$dest/initramfs.cpio" \
        -o "$dest/platform/opensbi_ram.hex" >> "$dest/image-build.log" 2>&1
}

run_fixture() {
    local dest=$1 exe=$2
    shift 2
    sha256sum "$out"/{Image,fw_jump.bin} "$dest/init" "$dest/initramfs.cpio" "$exe" \
        "$dest/platform"/{riscv_cpu.dtb,bootrom_linux.hex,opensbi_ram.hex} > "$dest/artifacts.sha256"
    timeout --kill-after=5 "${RVV_TIMEOUT:-$default_timeout}" python3 -u tools/run-h-kvm-smoke.py \
        "$@" --log "$dest/uart.log" -- \
        "$exe" "$dest/platform/bootrom_linux.hex" "$dest/platform/opensbi_ram.hex" 0
    sha256sum -c "$dest/artifacts.sha256" > "$dest/verified-artifacts.txt"
}

if [[ $discovery == 0 ]]; then
    prepare_fixture "$out" "$out/init" rvv
    echo "Booting the Linux RVV userspace test"
    run_fixture "$out" "$sim" --rvv-userspace
    exit
fi

for option in RISCV_ISA_V RISCV_ISA_FALLBACK RISCV_ISA_ZICBOM RISCV_ISA_ZICBOZ; do
    grep -qx "CONFIG_${option}=y" "$out/linux.config"
done
if [[ ! -x "$baseline_sim" && -z ${RVV_NEGATIVE_SIM:-} ]]; then
    make -j"$jobs" build OBJ_DIR="$out/baseline/obj" OPT_FAST=-O3 OPT_SLOW=-O2 \
        > "$out/baseline-simulator-build.log" 2>&1
fi
test -x "$baseline_sim"
mkdir -p "$out/baseline"
riscv64-linux-gnu-gcc -march=rv64imac_zicsr_zifencei -mabi=lp64 -O2 -Wall -Wextra -Werror \
    -ffreestanding -fno-stack-protector -msmall-data-limit=0 -mno-relax \
    -nostdlib -static -no-pie -Wl,-e,_start tb/sw/linux/rva23_discovery_negative.c -o "$out/baseline/init"
prepare_fixture "$out" "$out/init" candidate
prepare_fixture "$out/baseline" "$out/baseline/init" baseline
python3 tools/check-rva23-discovery.py "${sim%/*}/sim.cfg" "$out/platform/riscv_cpu.dtb" --expect 1
python3 tools/check-rva23-discovery.py "${baseline_sim%/*}/sim.cfg" "$out/baseline/platform/riscv_cpu.dtb" --expect 0

echo "Booting the same Linux kernel on the candidate and baseline simulators"
(run_fixture "$out" "$sim" --rvv-userspace --candidate-discovery) > "$out/run.log" 2>&1 &
candidate_job=$!
(run_fixture "$out/baseline" "$baseline_sim" --discovery-negative) > "$out/baseline/run.log" 2>&1 &
baseline_job=$!
code=0
wait "$candidate_job" || { tail -10 "$out/run.log"; code=1; }
wait "$baseline_job" || { tail -10 "$out/baseline/run.log"; code=1; }
if [[ $code == 0 ]]; then echo "RVA23 Linux discovery positive and negative PASS"; fi
exit "$code"
