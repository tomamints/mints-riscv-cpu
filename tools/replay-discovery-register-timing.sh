#!/usr/bin/env bash
# Compare full-core timing of scalar and vector register dependency chains.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 4 && $# != 5 ]]; then
    echo "usage: $0 NORMAL_SIM SHIM_SIM BOOTROM_HEX OUTPUT_DIR [SAIL_CONFIG]" >&2
    exit 2
fi
normal=$1 shim=$2 rom=$3 out=$4 sail_config=${5:-}
source tools/discovery-sim-pair.sh
require_discovery_sim_pair "$normal" "$shim"
mkdir -p "$out"
inputs=("$normal" "$shim" "$rom")
if [[ -n $sail_config ]]; then inputs+=("$sail_config"); fi
sha256sum "${inputs[@]}" > "$out/inputs.sha256"
delay=(--sim-arg +RAM_SHIM_SEED=177 --sim-arg +RAM_SHIM_RSP_MIN=7 --sim-arg +RAM_SHIM_RSP_MAX=56
       --sim-arg +RAM_SHIM_READY_MAX=13 --sim-arg +RAM_SHIM_REFRESH_PERIOD=173 --sim-arg +RAM_SHIM_REFRESH_LEN=19)
probe() {
    local sim=$1 name=$2 marker=$3
    shift 3
    python3 -B tools/test-zkt-timing.py "$sim" "$rom" "$out/$name" \
        --register-chain --stages --iterations 32 "$@" | tee "$out/$name.log"
    grep -q "^$marker:" "$out/$name.log"
}
for mode in normal shim; do
    sim=$normal args=()
    if [[ $mode == shim ]]; then
        sim=$shim args=("${delay[@]}")
    elif [[ -n $sail_config ]]; then
        args=(--sail-config "$sail_config" --sail "${SAIL_RISCV_SIM:-sail_riscv_sim}")
    fi
    probe "$sim" "$mode-scalar" ZKT_REGISTER_CHAIN_PASS --bitmanip "${args[@]}"
    for pair in 8:1 16:1 32:1 64:2; do
        IFS=: read -r sew lmul <<< "$pair"
        probe "$sim" "$mode-e$sew" ZVKT_REGISTER_CHAIN_PASS --vector-int \
            --vector-sew "$sew" --vector-lmul "$lmul" "${args[@]}"
    done
done
sha256sum -c "$out/inputs.sha256"
echo DISCOVERY_REGISTER_TIMING_PASS
