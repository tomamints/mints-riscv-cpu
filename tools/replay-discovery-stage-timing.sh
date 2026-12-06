#!/usr/bin/env bash
# Compare accepted pipeline events on two prebuilt discovery simulators.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 4 && $# != 5 ]]; then
    echo "usage: $0 NORMAL_SIM SHIM_SIM BOOTROM_HEX OUTPUT_DIR [stages|geometry|redirects|all]" >&2
    exit 2
fi
normal=$1 shim=$2 rom=$3 out=$4 mode=${5:-all}
case "$mode" in stages|geometry|redirects|all) ;; *) exit 2 ;; esac
source tools/discovery-sim-pair.sh
require_discovery_sim_pair "$normal" "$shim"
mkdir -p "$out"
sha256sum "$normal" "$shim" "$rom" > "$out/inputs.sha256"
delay=(--sim-arg +RAM_SHIM_SEED=89 --sim-arg +RAM_SHIM_RSP_MIN=5 --sim-arg +RAM_SHIM_RSP_MAX=28
       --sim-arg +RAM_SHIM_READY_MAX=7 --sim-arg +RAM_SHIM_REFRESH_PERIOD=211 --sim-arg +RAM_SHIM_REFRESH_LEN=12)

probe() {
    local sim=$1 name=$2
    shift 2
    python3 -u tools/test-zkt-timing.py "$sim" "$rom" "$out/$name" --stages "$@" | tee "$out/$name.log"
    grep -q '^TIMING_STAGES_PASS:' "$out/$name.log"
}

if [[ $mode == all || $mode == stages ]]; then
    for memory in normal shim; do
        sim=$normal; flags=()
        if [[ $memory == shim ]]; then sim=$shim; flags=("${delay[@]}"); fi
        probe "$sim" "$memory-independent" --bitmanip "${flags[@]}"
        probe "$sim" "$memory-dependent" --bitmanip --scalar-dependencies --operand-seed 91 "${flags[@]}"
    done
    for regs in source1 source2 discard; do
        probe "$shim" "scalar-$regs" --bitmanip --scalar-dependencies --scalar-registers "$regs" \
          --scalar-max-shifts --operand-seed 137 "${delay[@]}"
    done
    for spec in 8:1 16:1 32:2 64:2; do
        IFS=: read -r sew lmul <<< "$spec"
        cfg=(--vector-int --vector-sew "$sew" --vector-lmul "$lmul" --vector-vl 3 --iterations 16 "${delay[@]}")
        probe "$shim" "e$sew-forms" "${cfg[@]}"
        probe "$shim" "e$sew-supplement" --vector-supplement --vector-tail ta --vector-mask ma "${cfg[@]}"
        probe "$shim" "e$sew-restart" --vector-restart "${cfg[@]}"
    done
    for memory in normal shim; do
        sim=$normal; flags=()
        if [[ $memory == shim ]]; then
            sim=$shim
            flags=(--sim-arg +RAM_SHIM_SEED=177 --sim-arg +RAM_SHIM_RSP_MIN=7 --sim-arg +RAM_SHIM_RSP_MAX=56
                   --sim-arg +RAM_SHIM_READY_MAX=13 --sim-arg +RAM_SHIM_REFRESH_PERIOD=173 --sim-arg +RAM_SHIM_REFRESH_LEN=19)
        fi
        for spec in 8:1 16:1 32:2 64:2; do
            IFS=: read -r sew lmul <<< "$spec"
            probe "$sim" "$memory-e$sew-mask-data" --vector-int --vector-mask-data \
                --vector-sew "$sew" --vector-lmul "$lmul" --vector-vl 3 --iterations 16 "${flags[@]}"
        done
    done
    for inactive in tail mask; do
        probe "$shim" "e32-$inactive-only" --vector-int --vector-inactive-only "$inactive"               --vector-sew 32 --vector-lmul 2 --vector-vl 3 --vector-tail ta --vector-mask ma               --iterations 16 "${delay[@]}"
    done
fi

if [[ $mode == all || $mode == redirects ]]; then
    for memory in normal shim; do
        sim=$normal; flags=()
        if [[ $memory == shim ]]; then sim=$shim; flags=("${delay[@]}"); fi
        probe "$sim" "$memory-redirects" --bitmanip --scalar-dependencies --scalar-redirects \
          --operand-seed 91 --iterations 32 "${flags[@]}"
        grep -q '^PUBLIC_REDIRECT_TIMING_PASS:' "$out/$memory-redirects.log"
    done
fi

if [[ $mode == all || $mode == geometry ]]; then
    for spec in '8:mf8 mf4 mf2 1 2 4 8' '16:mf4 mf2 1 2 4 8' '32:mf2 1 2 4 8' '64:1 2 4 8'; do
        IFS=: read -r sew groups <<< "$spec"
        # Four independent workers at most: one per element width.
        (
            read -r -a lmuls <<< "$groups"
            for lmul in "${lmuls[@]}"; do
                cfg=(--vector-int --vector-geometry --vector-sew "$sew" --vector-lmul "$lmul" --iterations 16 "${delay[@]}")
                probe "$shim" "e$sew-g$lmul-vl1" --vector-vl 1 --vector-tail ta --vector-mask ma "${cfg[@]}"
                probe "$shim" "e$sew-g$lmul-vlmax" "${cfg[@]}"
            done
        ) > "$out/geometry-e$sew.log" 2>&1 &
        workers+=("$!")
    done
    failed=0
    for worker in "${workers[@]}"; do wait "$worker" || failed=1; done
    for sew in 8 16 32 64; do cat "$out/geometry-e$sew.log"; done
    test "$failed" = 0
fi

sha256sum -c "$out/inputs.sha256"
echo DISCOVERY-STAGE-TIMING-PASS
