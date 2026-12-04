#!/usr/bin/env bash
# Compare the same bare-metal ELF in Spike and the opt-in RTL simulator.
# Run where the simulator and Spike binaries are executable.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SPIKE_BIN:?Set SPIKE_BIN to a Spike binary with RV64 F/D support}"
seed=${1:-20261128}
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
mkdir -p build/fp-arith
out=$(mktemp -d build/fp-arith/run.XXXXXX)
printf 'FP arithmetic output %s (seed %s)\n' "$out" "$seed"

sim=${FP_ARITH_SIM:-}
if [[ -z "$sim" ]]; then
    sim=$out/obj/sim
    make -j"${JOBS:-4}" test-rv64-fp-state EXPERIMENTAL_FP_ARITH=1 \
        RISCV_PREFIX="$prefix" OBJ_DIR="$out/obj" TEST_BUILD_DIR="$out/directed" \
        TEST_OUT="$out/results" > "$out/build.log" 2>&1
else
    make bootrom-build RISCV_PREFIX="$prefix" TEST_BUILD_DIR="$out/directed"
fi

python3 tools/act4/fp_arith_workload.py generate "$seed" > "$out/ops.S"
"${prefix}gcc" -march=rv64imafdc_zicsr -mabi=lp64 -nostdlib -mno-relax \
    -T tb/sw/directed/rv64_arch.ld "$out/ops.S" -o "$out/ops.elf"
"${prefix}objcopy" -O binary "$out/ops.elf" "$out/ops.bin"
python3 tools/bin2hex.py 8 "$out/ops.bin" > "$out/ops.hex"
"${prefix}nm" "$out/ops.elf" > "$out/symbols"

# The parser only needs committed states. Buffer their writes over the
# container pipe instead of sending each unbuffered log call to the mount.
timeout 120 "$SPIKE_BIN" --isa=RV64IMAFDC_Zicsr_Zifencei --priv=MSU \
    -m0x80000000:0x100000 --log-commits "$out/ops.elf" 2>&1 | cat > "$out/spike.trace"

end=$(awk '$3 == "trace_end" { print $1 }' "$out/symbols")
cvt_start=$(awk '$3 == "trace_cvt_start" { print $1 }' "$out/symbols")
tohost=$(awk '$3 == "tohost" { print $1 }' "$out/symbols")
DBG_ADDR=0x$tohost timeout 120 "$sim" "$out/directed/bootrom.hex" "$out/ops.hex" \
    4000000 +TRACE_RETIRE "${@:2}" > "$out/mints.trace" 2>&1
grep -q "test success!" "$out/mints.trace"
python3 tools/ram_shim_evidence.py "$out/mints.trace" "${@:2}"
python3 tools/act4/fp_arith_workload.py compare "$out/spike.trace" "$out/mints.trace" "$cvt_start" "$end"
