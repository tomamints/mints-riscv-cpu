#!/usr/bin/env bash
# Compare pinned upstream integer workloads using identical ELFs on both models.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
if [[ $# -gt 1 ]]; then echo "Usage: $0 [path-to-riscv-tests-checkout]" >&2; exit 2; fi
mode=${BENCHMARK_MODE:-profiles}
case "$mode" in
    profiles|cache-block|cache-sweep) ;;
    *) echo "BENCHMARK_MODE must be profiles, cache-block, or cache-sweep" >&2; exit 2 ;;
esac
source=${1:-"$repo/local/riscv-tests"}
if [[ $# -eq 0 && ! -d $source/.git ]]; then
    bash "$repo/tools/setup-riscv-tests.sh"
fi
source=$(cd "$source" && pwd)
cd "$repo"
revision=3df703cd52d5f0d8224e3c50bf03c6cb70efff98
env_revision=6de71edb142be36319e380ce782c3d1830c65d68
[[ $(git -C "$source" rev-parse HEAD) == "$revision" ]]
[[ $(git -C "$source/env" rev-parse HEAD) == "$env_revision" ]]
image=${VERILATOR_IMAGE:-mints-linux-verilator:5.046}
mkdir -p build/benchmarks
out=$(mktemp -d "$repo/build/benchmarks/run.XXXXXX")
echo "Benchmark output $out"
if [[ $mode == cache-sweep ]]; then
    python3 tools/benchmark_results.py cache-plan "${BENCHMARK_CAPACITIES_KIB:-1,2,4,8,16}" \
        "${BENCHMARK_DELAYS:-0,12,24,48}" > "$out/cache-plan.tsv"
elif [[ $mode == cache-block ]]; then
    printf "32\t128\t0,12\n64\t128\t0,12\n64\t64\t0,12\n" > "$out/cache-plan.tsv"
fi
mkdir -p "$out/upstream/env"
git -C "$source" archive "$revision" benchmarks LICENSE | tar -x -C "$out/upstream"
git -C "$source/env" archive "$env_revision" encoding.h | tar -x -C "$out/upstream/env"
printf '%s\n' "$revision" "$env_revision" > "$out/benchmark-revisions"
git rev-parse HEAD > "$out/mints-revision"
git status --short --untracked-files=normal > "$out/mints-status"
docker image inspect "$image" --format '{{.Id}}' > "$out/simulator-image"
docker run --rm --init -e OUT="${out#"$repo"/}" -e JOBS="${JOBS:-4}" -e BENCHMARK_MODE="$mode" \
    -v "$repo:/repo" -w /repo "$image" bash -ec '
    riscv64-unknown-elf-gcc --version > "$OUT/compiler"
    flags=(-O2 -march=rv64imac_zicsr -mabi=lp64 -mcmodel=medany -mno-relax
           -msmall-data-limit=0 -ffreestanding -fno-builtin -nostdlib -DPREALLOCATE=0)
    printf "%s\n" "${flags[@]}" > "$OUT/compiler-flags"
    for name in median multiply vvadd; do
        src=$OUT/upstream/benchmarks
        elf=$OUT/$name.elf
        riscv64-unknown-elf-gcc "${flags[@]}" -I "$src/common" -I "$OUT/upstream/env" \
            -T tb/sw/benchmark/rv64.ld tb/sw/benchmark/rv64.S "$src/$name/"*.c -o "$elf"
        riscv64-unknown-elf-nm "$elf" > "$OUT/$name.symbols"
        riscv64-unknown-elf-objcopy -O binary "$elf" "$OUT/$name.bin"
        python3 tools/bin2hex.py 8 "$OUT/$name.bin" > "$OUT/$name.hex"
    done
    make bootrom-build TEST_BUILD_DIR="$OUT" > "$OUT/bootrom.log" 2>&1
    if [[ $BENCHMARK_MODE != profiles ]]; then
        while read -r block lines delay_list; do
            obj=$OUT/b${block}-l${lines}
            mkdir -p "$obj"
            make -j"$JOBS" build OBJ_DIR="$obj" PLATFORM_PROFILE=legacy RAM_BACKEND=sim \
                CACHE_BLOCK_BYTES="$block" ICACHE_LINE_COUNT="$lines" DCACHE_LINE_COUNT="$lines" \
                RAM_LATENCY_SHIM=1 > "$obj/build.log" 2>&1
            IFS=, read -ra delays <<< "$delay_list"
            for delay in "${delays[@]}"; do
                for name in median multiply vvadd; do
                    address=$(awk "\$3 == \"tohost\" { print \$1 }" "$OUT/$name.symbols")
                    test -n "$address"
                    for i in 1 2; do
                        DBG_ADDR=0x$address timeout 60 "$obj/sim" "$OUT/bootrom.hex" "$OUT/$name.hex" \
                            2000000 +TRACE_RETIRE +PERF_SUMMARY +RAM_SHIM_SEED=1 \
                            +RAM_SHIM_RSP_MIN="$delay" +RAM_SHIM_RSP_MAX="$delay" \
                            +RAM_SHIM_READY_MAX=0 +RAM_SHIM_REFRESH_PERIOD=0 \
                            > "$obj/$name.d$delay.$i.trace" 2>&1
                    done
                done
            done
        done < "$OUT/cache-plan.tsv"
        exit
    fi
    for profile in large board-sized; do
        obj=$OUT/$profile
        mkdir -p "$obj"
        if [[ $profile == large ]]; then
            params=(PLATFORM_PROFILE=legacy DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8
                    ICACHE_LINE_COUNT=128 BP_ENABLE=1 BP_PHT_ENTRIES=128 BP_BTB_ENTRIES=32
                    BP_RAS_ENTRIES=8 TLB_ENTRIES=8 PMP_CARRY_COMPARE=0)
        else
            params=(PLATFORM_PROFILE=de0cv64 DCACHE_LINE_COUNT=32 DCACHE_STORE_BUFFER_DEPTH=4
                    ICACHE_LINE_COUNT=32 DCACHE_DATA_RAM_STYLE=1 ICACHE_DATA_RAM_STYLE=1
                    BP_ENABLE=0 BP_PHT_ENTRIES=32 BP_BTB_ENTRIES=4 BP_RAS_ENTRIES=4
                    TLB_ENTRIES=2 PMP_CARRY_COMPARE=1)
        fi
        make -j"$JOBS" build OBJ_DIR="$obj" RAM_BACKEND=sim DCACHE_WRITE_BACK=0 \
            "${params[@]}" > "$obj/build.log" 2>&1
        for name in median multiply vvadd; do
            address=$(awk "\$3 == \"tohost\" { print \$1 }" "$OUT/$name.symbols")
            test -n "$address"
            for i in 1 2; do
                DBG_ADDR=0x$address timeout 60 "$obj/sim" "$OUT/bootrom.hex" "$OUT/$name.hex" \
                    2000000 +TRACE_RETIRE > "$obj/$name.$i.trace" 2>&1
            done
        done
    done
'
if [[ $mode != profiles ]]; then
    python3 tools/benchmark_results.py cache-block "$out"
else
    python3 tools/benchmark_results.py summarize "$out"
fi
