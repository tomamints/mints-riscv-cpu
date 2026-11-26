#!/usr/bin/env bash
# Compare a standalone seeded RV64 ELF on MiNTs, Sail, and optionally Spike.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# -ge 1 && $# -le 2 ]] || { echo "Usage: $0 ACT4_RUN_DIR [seed]" >&2; exit 2; }
config=$(cd "$1/config" && pwd)
seed=${2:-20261126}
count=${RV64_DIFF_COUNT:-128}
image=${VERILATOR_IMAGE:-mints-linux-verilator:5.046}
sail=${ACT4_IMAGE:-ghcr.io/riscv/act4-build@sha256:7f91dd68ceca47300dc59e320797a86998b8c94062b011bf6de9a3ba3ad57a03}
mkdir -p build/act4
out=$(mktemp -d "$PWD/build/act4/differential.XXXXXX")
echo "Differential output $out (seed $seed)"
python3 tools/act4/mixed_workload.py generate "$seed" "$count" > "$out/workload.S"
printf '%s\n' "$seed" > "$out/seed"
printf '%s\n' "$count" > "$out/requested-operations"
cp "$config/sail.json" "$out/sail.json"
git rev-parse HEAD > "$out/mints-revision"
docker image inspect "$image" --format '{{.Id}}' > "$out/simulator-image"
# Allow for traps, divides, and cold misses without forcing every run to be long.
cycle_limit=$((200000 + 512 * 10#$count))
inst_limit=$((20000 + 8 * 10#$count))
docker run --rm --init -e OUT="${out#"$PWD"/}" -e SIM="${RV64_DIFF_SIM:-}" -e CYCLES="$cycle_limit" \
    -v "$PWD:/repo" -w /repo "$image" bash -ec '
    if [[ -z "$SIM" ]]; then
        make -j4 build OBJ_DIR="$OUT/obj" > "$OUT/build.log" 2>&1
        SIM=$OUT/obj/sim
    fi
    make bootrom-build TEST_BUILD_DIR="$OUT"
    riscv64-unknown-elf-gcc -march=rv64imac_zicsr -mabi=lp64 -nostdlib -mno-relax \
        -T tb/sw/directed/rv64_arch.ld "$OUT/workload.S" -o "$OUT/workload.elf"
    riscv64-unknown-elf-objcopy -O binary "$OUT/workload.elf" "$OUT/workload.bin"
    python3 tools/bin2hex.py 8 "$OUT/workload.bin" > "$OUT/workload.bin.hex"
    riscv64-unknown-elf-nm "$OUT/workload.elf" > "$OUT/symbols"
    DBG_ADDR=0x$(awk "\$3 == \"tohost\" { print \$1 }" "$OUT/symbols") \
        "$SIM" "$OUT/bootrom.hex" "$OUT/workload.bin.hex" "$CYCLES" +TRACE_RETIRE > "$OUT/mints.trace"
    grep -q "test success!" "$OUT/mints.trace"
'
docker run --rm --init -v "$out:/run:ro" "$sail" sail_riscv_sim \
    --config /run/sail.json --inst-limit "$inst_limit" --trace-instr --trace-gpr --trace-mem /run/workload.elf \
    > "$out/sail.trace" 2>&1
docker image inspect "$sail" --format '{{.Id}}' > "$out/sail-image"
shasum -a 256 "$out/workload.elf" > "$out/workload.sha256"
end=$(awk '$3 == "trace_end" { print $1 }' "$out/symbols")
set --
if [[ -n ${SPIKE_BIN:-} ]]; then
    spike_dir=$(cd "$(dirname "$SPIKE_BIN")" && pwd)
    spike_name=$(basename "$SPIKE_BIN")
    docker run --rm --init -v "$out:/run:ro" -v "$spike_dir:/reference:ro" "$image" \
        timeout 120 "/reference/$spike_name" --isa=RV64IMAC_Zicsr_Zifencei --priv=MSU \
        -m0x80000000:0x100000 -l --log-commits /run/workload.elf \
        > "$out/spike.trace" 2>&1
    shasum -a 256 "$spike_dir/$spike_name" | awk '{ print $1 }' > "$out/spike.sha256"
    set -- --spike "$out/spike.trace"
fi
python3 tools/act4/mixed_workload.py compare "$out/sail.trace" "$out/mints.trace" "$end" "$@"
