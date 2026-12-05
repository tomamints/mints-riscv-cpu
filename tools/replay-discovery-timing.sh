#!/usr/bin/env bash
# Use prebuilt discovery simulators in the RISC-V/Verilator toolchain image.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 4 ]]; then
    echo "usage: $0 NORMAL_SIM SHIM_SIM BOOTROM_HEX OUTPUT_DIR" >&2
    exit 2
fi
normal=$1 shim=$2 rom=$3 out=$4
source tools/discovery-sim-pair.sh
require_discovery_sim_pair "$normal" "$shim"
mkdir -p "$out"
sha256sum "$normal" "$shim" "$rom" > "$out/inputs.sha256"

run() {
    local marker=$1 label=$2 seed=$3 sim
    shift 3
    local -a delay=()
    sim=$normal
    if [[ $seed != normal ]]; then
        sim=$shim
        delay=(--sim-arg "+RAM_SHIM_SEED=$seed" --sim-arg +RAM_SHIM_RSP_MIN=5 --sim-arg +RAM_SHIM_RSP_MAX=28
               --sim-arg +RAM_SHIM_READY_MAX=7 --sim-arg +RAM_SHIM_REFRESH_PERIOD=211 --sim-arg +RAM_SHIM_REFRESH_LEN=12)
    fi
    python3 -u tools/test-zkt-timing.py "$sim" "$rom" "$out/$label" "${delay[@]}" "$@" | tee "$out/$label.log"
    grep -q "^$marker:" "$out/$label.log"
}

for schedule in normal 23 89; do
    seed=$schedule
    if [[ $schedule == normal ]]; then seed=23; fi
    run ZKT_TIMING_PASS "scalar-$schedule" "$schedule" --bitmanip --operand-seed "$seed"
done

for spec in 8:1:3:tu:mu 16:1:3:ta:mu 32:2:3:tu:ma 64:2:3:ta:ma; do
    IFS=: read -r sew lmul vl tail mask <<< "$spec"
    run ZVKT_SLICE_TIMING_PASS "vector-e${sew}m${lmul}vl${vl}-$tail-$mask" 89 --vector-int --vector-supplement \
      --vector-sew "$sew" --vector-lmul "$lmul" --vector-vl "$vl" --vector-tail "$tail" --vector-mask "$mask" \
      --iterations 16 --operand-seed 127
done

run ZVKT_INACTIVE_TIMING_PASS vector-tail-only 89 --vector-int --vector-inactive-only tail \
    --vector-sew 8 --vector-lmul 1 --vector-vl 3 --vector-tail ta --iterations 16
run ZVKT_INACTIVE_TIMING_PASS vector-mask-only 89 --vector-int --vector-inactive-only mask \
    --vector-sew 32 --vector-lmul 2 --vector-vl 3 --vector-mask ma --iterations 16

sha256sum -c "$out/inputs.sha256"
echo DISCOVERY-TIMING-MATRIX-PASS
