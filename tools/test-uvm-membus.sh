#!/usr/bin/env bash
# Run the CPU/RAM Membus UVM checks with the existing Verilator Docker image.
set -euo pipefail
cd "$(dirname "$0")/.."
case_name=${1:-all}
case "$case_name" in
    all|fixed40-hit|fixed40-miss|seeded-hit|seeded-miss|missing-response|flipped-read|response-timeout) ;;
    *) echo "Unknown test case: $case_name" >&2; exit 2 ;;
esac
if [[ $# -gt 1 ]]; then
    echo "Usage: $0 [all|fixed40-hit|fixed40-miss|seeded-hit|seeded-miss|missing-response|flipped-read|response-timeout]" >&2
    exit 2
fi
if [[ -d /Applications/Docker.app/Contents/Resources/bin ]]; then
    export PATH="/Applications/Docker.app/Contents/Resources/bin:$PATH"
fi
if [[ ! -f build/riscv-tests/env/p/riscv_test.h || ! -f build/riscv-tests/isa/macros/scalar/test_macros.h ]]; then
    bash tools/setup-riscv-tests.sh
fi
mkdir -p build/uvm-membus
out=$(mktemp -d build/uvm-membus/run.XXXXXX)
echo "UVM Membus results: $out"
docker run --rm --init -i -v "$PWD:/repo" -w /repo "${DOCKER_IMAGE:-mints-linux-verilator:5.046}" bash -s -- \
    "$out" "$case_name" "${JOBS:-4}" "${UVM_MEMBUS_SEED:-17}" "${UVM_MEMBUS_TIMEOUT:-90}" <<'CONTAINER'
set -euo pipefail
out=$1 case_name=$2 jobs=$3 seed=$4 limit=$5
export LC_ALL=C
# UVM 2020-3.1 with Verilator compatibility patches, the same revision
# for every run. The upstream library is not vendored into MiNTs.
revision=656f20d087370a7c742e00188d20bbf30fa95339
archive_sha=b4ee44f92380208f6382c880483fbd7b22ac5278820121895a883548543fc878
base=build/uvm-membus
deps="$base/deps"
uvm="$deps/$revision"
mkdir -p "$deps"
if [[ ! -f "$uvm/src/uvm_pkg.sv" ]]; then
    curl --fail --silent --show-error --location --retry 2 \
        "https://codeload.github.com/chipsalliance/uvm-verilator/tar.gz/$revision" -o "$out/uvm.tar.gz"
    printf '%s  %s\n' "$archive_sha" "$out/uvm.tar.gz" | sha256sum -c -
    unarchive=$(mktemp -d "$deps/extract.XXXXXX")
    tar -xf "$out/uvm.tar.gz" --strip-components=1 -C "$unarchive"
    mv -T "$unarchive" "$uvm"
fi
verilator --version > "$out/versions.txt"
printf 'uvm-verilator=%s\nuvm-archive-sha256=%s\nUVM_MEMBUS_SEED=%s\n' "$revision" "$archive_sha" "$seed" >> "$out/versions.txt"
if [[ -f build/riscv-tests/versions.txt ]]; then
    cat build/riscv-tests/versions.txt >> "$out/versions.txt"
fi
sha256sum build/riscv-tests/{env/encoding.h,env/p/riscv_test.h,env/p/link.ld,isa/macros/scalar/test_macros.h} \
    > "$out/test-env.sha256"
verilator --binary --timing --assert --timescale 1ns/1ps --top-module tb_membus_uvm \
    -Wno-fatal -j "$jobs" --Mdir "$base/obj" -o sim +define+UVM_NO_DPI \
    +incdir+"$uvm/src" "$uvm/src/uvm_pkg.sv" \
    -DSVCPU_RAM_LATENCY_SHIM -DSVCPU_RAM_SIZE_BYTES=1048576 -DSVCPU_DCACHE_LINE_COUNT=32 \
    -f core.f tb/model/membus_latency_shim.sv tb/uvm/membus_tap.sv tb/uvm/membus_uvm_pkg.sv \
    tb/uvm/tb_membus_uvm.sv "$PWD/tb/uvm/memory_env.cpp" > "$out/build.log" 2>&1 || {
        tail -n 45 "$out/build.log" >&2
        exit 1
    }
sim="$base/obj/sim"
make -s bootrom-build TEST_BUILD_DIR="$out/boot"
envdir=build/riscv-tests/env/p
macros=build/riscv-tests/isa/macros/scalar
for hitmiss in miss hit; do
    flags=()
    if [[ $hitmiss == hit ]]; then flags+=(-DFENCE_I_HIT); fi
    elf="$out/$hitmiss.elf"
    riscv64-unknown-elf-gcc -march=rv64imac_zicsr_zifencei -mabi=lp64 -mcmodel=medany \
        -mno-relax -static -nostdlib -nostartfiles -fvisibility=hidden "${flags[@]}" \
        -I"$envdir" -I"$macros" -T "$envdir/link.ld" tb/sw/directed/fence_i_posted_store.S -o "$elf"
    riscv64-unknown-elf-objcopy -O binary "$elf" "$elf.bin"
    python3 tools/bin2hex.py 8 "$elf.bin" > "$elf.hex"
    riscv64-unknown-elf-nm "$elf" | awk '$3 ~ /^(patch_[0-9]+|markers|tohost)$/ {print $1, $3}' > "$elf.symbols"
    awk '$2 != "tohost"' "$elf.symbols" > "$elf.trace-symbols"
done
sha256sum "$sim" "$out/boot/bootrom.hex" "$out/"{hit,miss}.elf{,.hex} > "$out/artifacts.sha256"

run() {
    local name=$1 type=$2 profile=$3 expected=${4:-} perturbation=${5:-}
    local elf="$out/$type.elf" offset status=0
    local schedule=()
    offset=$(awk '$2 == "tohost" {print $1}' "$elf.symbols")
    [[ $offset =~ ^[[:xdigit:]]{16}$ ]]
    offset=$(printf %x "$((0x$offset - 0x80000000))")
    case "$profile" in
        fixed40) schedule=(+RAM_SHIM_READY_MAX=0 +RAM_SHIM_RSP_MIN=40 +RAM_SHIM_RSP_MAX=40 +RAM_SHIM_REFRESH_PERIOD=0) ;;
        seeded) schedule=(+RAM_SHIM_READY_MAX=7 +RAM_SHIM_RSP_MIN=3 +RAM_SHIM_RSP_MAX=48 +RAM_SHIM_REFRESH_PERIOD=211 +RAM_SHIM_REFRESH_LEN=12) ;;
        timeout) schedule=(+RAM_SHIM_READY_MAX=0 +RAM_SHIM_RSP_MIN=600 +RAM_SHIM_RSP_MAX=600 +RAM_SHIM_REFRESH_PERIOD=0) ;;
    esac
    local mark first last
    mark=$(awk '$2 == "markers" {print $1}' "$elf.symbols")
    first=$(awk '$2 == "patch_0" {print $1}' "$elf.symbols")
    last=$(awk '$2 == "patch_15" {print $1}' "$elf.symbols")
    local trace=(+TRACE_RETIRE +RAM_SHIM_TRACE_FENCE
        "+RAM_SHIM_TRACE0_LO=$(printf %x "$((0x$mark - 0x80000000))")"
        "+RAM_SHIM_TRACE0_HI=$(printf %x "$((0x$mark - 0x80000000 + 127))")"
        "+RAM_SHIM_TRACE1_LO=$(printf %x "$((0x$first - 0x80000000))")"
        "+RAM_SHIM_TRACE1_HI=$(printf %x "$((0x$last - 0x80000000 + 7))")")
    local log="$out/$name.log"
    local cmd=(timeout --kill-after=5 "$limit" "$sim" "+TOHOST_OFFSET=$offset"
        "+RAM_SHIM_SEED=$seed" "${schedule[@]}" "${trace[@]}")
    if [[ -n $perturbation ]]; then cmd+=("$perturbation"); fi
    export ROM_FILE_PATH="$out/boot/bootrom.hex" RAM_FILE_PATH="$elf.hex"
    printf '%q ' "${cmd[@]}" > "$out/$name.command"
    printf '\n' >> "$out/$name.command"
    (ulimit -c 0; "${cmd[@]}") > "$log" 2>&1 || status=$?
    if [[ -n $expected ]]; then
        # UVM reports a fatal via $finish, which can return 0 in Verilator.
        if [[ $status -eq 0 ]] && grep -q "UVM_FATAL .*\[$expected\]" "$log" &&
            grep -Eq '^UVM_FATAL[[:space:]]*:[[:space:]]+1$' "$log" &&
            { [[ -z $perturbation ]] || grep -q "\[MEMBUS_CONTROL\]" "$log"; } &&
            ! grep -qx UVM-MEMBUS-PASS "$log"; then
            echo "EXPECTED-FAIL $name ($expected)"
            return 0
        fi
    elif [[ $status -eq 0 ]] && grep -qx UVM-MEMBUS-PASS "$log" &&
        grep -Eq '^UVM_ERROR[[:space:]]*:[[:space:]]+0$' "$log" &&
        grep -Eq '^UVM_FATAL[[:space:]]*:[[:space:]]+0$' "$log" &&
        python3 tools/analyze-fence-i-trace.py "$log" "$elf.trace-symbols" 1 > "$out/$name.fence.txt" &&
        grep -q '^PASS all 16 patches' "$out/$name.fence.txt"; then
        echo "PASS $name ($(grep -o 'checked=.*' "$log"))"
        return 0
    fi
    echo "FAIL $name (simulator exit $status; see $log)" >&2
    return 1
}

selected() {
    if [[ $case_name == all || $case_name == "$1" ]]; then run "$@"; fi
}
selected fixed40-miss miss fixed40
selected fixed40-hit hit fixed40
selected seeded-miss miss seeded
selected seeded-hit hit seeded
selected missing-response miss fixed40 CPU_MISSING_RESPONSE +UVM_DROP_RESPONSE
selected flipped-read miss fixed40 CPU_READ_DATA +UVM_FLIP_READ_DATA
selected response-timeout miss timeout CPU_RESPONSE_TIMEOUT
CONTAINER
