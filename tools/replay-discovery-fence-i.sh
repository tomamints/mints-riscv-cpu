#!/usr/bin/env bash
# Run inside the RISC-V/Verilator toolchain image, using prebuilt discovery simulators.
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
for variant in miss hit; do
    opts=()
    if [[ $variant == hit ]]; then opts+=(-DFENCE_I_HIT); fi
    elf="$out/fence_$variant.elf"
    env=build/riscv-tests/env/p
    riscv64-unknown-elf-gcc -march=rv64imac_zicsr_zifencei -mabi=lp64 -mno-relax -static \
        -mcmodel=medany -nostdlib -nostartfiles -DFENCE_I_BLOCK_BYTES=64 "${opts[@]}" \
        -I"$env" -Ibuild/riscv-tests/isa/macros/scalar -T"$env/link.ld" \
        tb/sw/directed/fence_i_posted_store.S -o "$elf"
    riscv64-unknown-elf-objcopy -O binary "$elf" "$elf.bin"
    python3 tools/bin2hex.py 8 "$elf.bin" > "$elf.bin.hex"
    riscv64-unknown-elf-nm "$elf" | awk '$3 ~ /^(patch_[0-9]+|markers)$/ {print $1, $3}' > "$elf.syms"
    read -r lo hi plo phi < <(python3 - "$elf.syms" <<'PY'
from pathlib import Path
import sys
s = {name: int(addr, 16) for addr, name in map(str.split, Path(sys.argv[1]).read_text().splitlines())}
patches = [s[f"patch_{i}"] for i in range(16)]
if {pc % 64 for pc in patches} != set(range(0, 64, 4)):
    sys.exit("fence.i fixture does not cover all 16 word offsets")
base = 0x80000000
print(*(f"{addr-base:x}" for addr in (s["markers"], s["markers"]+127, min(patches), max(patches)+7)))
PY
    )
    for mode in normal fixed40 seed89; do
        trace=1
        args=()
        case "$mode" in
            normal) sim=$normal; trace=0 ;;
            fixed40) sim=$shim; args=(+RAM_SHIM_READY_MAX=0 +RAM_SHIM_RSP_MIN=40 +RAM_SHIM_RSP_MAX=40 +RAM_SHIM_REFRESH_PERIOD=0) ;;
            seed89) sim=$shim; args=(+RAM_SHIM_SEED=89 +RAM_SHIM_READY_MAX=7 +RAM_SHIM_RSP_MIN=5 +RAM_SHIM_RSP_MAX=28
                                      +RAM_SHIM_REFRESH_PERIOD=211 +RAM_SHIM_REFRESH_LEN=12) ;;
        esac
        simargs=(--sim-arg +TRACE_RETIRE)
        if [[ $trace == 1 ]]; then
            args+=(+RAM_SHIM_TRACE_FENCE "+RAM_SHIM_TRACE0_LO=$lo" "+RAM_SHIM_TRACE0_HI=$hi"
                   "+RAM_SHIM_TRACE1_LO=$plo" "+RAM_SHIM_TRACE1_HI=$phi")
        fi
        for arg in "${args[@]}"; do simargs+=(--sim-arg "$arg"); done
        result="$out/$variant-$mode"
        python3 -u tools/run_riscv_tests.py "$sim" "$out" "fence_$variant" --rom "$rom" \
            -o "$result" -t 45 --jobs 1 --require-pass-marker "${simargs[@]}" > "$result.log"
        logfile=("$result"/*fence_*.txt)
        test "${#logfile[@]}" = 1
        python3 tools/analyze-fence-i-trace.py "${logfile[0]}" "$elf.syms" "$trace" 64 > "$result.order"
        grep -q '^PASS ' "$result.order"
        printf '%s %s\n' "$variant-$mode" "$(head -1 "$result.order")"
    done
done
sha256sum -c "$out/inputs.sha256"
echo DISCOVERY-FENCE-I-PASS
