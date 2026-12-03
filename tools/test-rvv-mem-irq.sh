#!/usr/bin/env bash
# Run vector memory / timer overlap checks on the unified RV64 development profile.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -d /Applications/Docker.app/Contents/Resources/bin ]]; then
    export PATH="/Applications/Docker.app/Contents/Resources/bin:$PATH"
fi
mkdir -p build/vector-mem-irq
out=$(mktemp -d build/vector-mem-irq/run.XXXXXX)
echo "RVV memory IRQ results: $out"
git rev-parse HEAD > "$out/rtl-revision"
docker run --rm --init -i -v "$PWD:/repo" -w /repo "${DOCKER_IMAGE:-mints-linux-verilator:5.046}" \
    bash -s -- "$out" "${JOBS:-4}" <<'CONTAINER'
set -euo pipefail
out=$1 jobs=$2
ulimit -c 0
base=build/vector-mem-irq
filelist=$base/probe.f
{ cat core.f; printf '%s\n' tb/probe/rvv_irq_probe.sv; } > "$out/probe.f"
if ! cmp -s "$out/probe.f" "$filelist"; then cp "$out/probe.f" "$filelist"; fi
make -j"$jobs" "$base/probed/sim" EXPERIMENTAL_RVA23_INTEGRATION=1 \
    DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8 RAM_LATENCY_SHIM=1 \
    OPT_FAST="-O3 -march=native" FILELIST="$filelist" OBJ_DIR="$base/probed" \
    > "$out/build.log" 2>&1 || { tail -n 25 "$out/build.log"; exit 1; }
sim=$base/probed/sim
make -s bootrom-build TEST_BUILD_DIR="$out/boot"
cp "$base/probed/sim.cfg" "$out/simulator.cfg"
verilator --version > "$out/toolchain.txt"
riscv64-unknown-elf-gcc --version >> "$out/toolchain.txt"
sha256sum "$sim" "$out/boot/bootrom.hex" > "$out/artifacts.sha256"

for op in load store; do
    flags=()
    # Store issue can complete earlier than a series of cold cache-line reads.
    if [[ $op == store ]]; then flags+=(-DTEST_STORE -DIRQ_LEAD=160); fi
    elf="$out/$op.elf"
    riscv64-unknown-elf-gcc -march=rv64imacv_zicsr -mabi=lp64 -mcmodel=medany \
        -nostdlib -mno-relax -T tb/sw/directed/rv64_arch.ld "${flags[@]}" tb/sw/directed/rv64_vector_mem_irq.S -o "$elf"
    riscv64-unknown-elf-nm "$elf" > "$elf.nm"
    riscv64-unknown-elf-objcopy -O binary "$elf" "$elf.bin"
    python3 tools/bin2hex.py 8 "$elf.bin" > "$elf.hex"
    sha256sum "$elf" "$elf.hex" >> "$out/artifacts.sha256"
    pc=$(awk '$3=="vector_access"{print $1}' "$elf.nm")
    done_addr=$(awk '$3=="tohost"{print "0x" $1}' "$elf.nm")
    dst=$(awk '$3=="destination"{print $1}' "$elf.nm")
    dst_lo=$(printf '%x' "$((0x$dst - 0x80000000))")
    dst_hi=$(printf '%x' "$((0x$dst - 0x80000000 + 1023))")
    for test in fixed seed1 seed17 seed42; do
        case "$test" in
            fixed) schedule=(+RAM_SHIM_READY_MAX=0 +RAM_SHIM_RSP_MIN=40 +RAM_SHIM_RSP_MAX=40 +RAM_SHIM_REFRESH_PERIOD=0) ;;
            seed*) schedule=("+RAM_SHIM_SEED=${test#seed}" +RAM_SHIM_READY_MAX=7 +RAM_SHIM_RSP_MIN=3
                +RAM_SHIM_RSP_MAX=48 +RAM_SHIM_REFRESH_PERIOD=211 +RAM_SHIM_REFRESH_LEN=12) ;;
        esac
        log="$out/$op-$test.log"
        cmd=(timeout --kill-after=5 90 "$sim" "$out/boot/bootrom.hex" "$elf.hex" 100000
            "+RVV_IRQ_PC=$pc" +TRACE_RETIRE "+RAM_SHIM_TRACE0_LO=$dst_lo" "+RAM_SHIM_TRACE0_HI=$dst_hi"
            "${schedule[@]}")
        printf '%q ' "DBG_ADDR=$done_addr" "${cmd[@]}" > "$out/$op-$test.command"
        printf '\n' >> "$out/$op-$test.command"
        DBG_ADDR="$done_addr" "${cmd[@]}" > "$log" 2>&1 || {
            tail -n 12 "$log"
            exit 1
        }
        python3 tools/check-rvv-mem-irq.py "$op" "$elf.nm" "$log" | tee "$out/$op-$test.result"
    done
done
CONTAINER
