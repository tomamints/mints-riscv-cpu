#!/usr/bin/env bash
# Compare naturally aligned 32- and 64-byte blocks in both cache RAM styles.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -d /Applications/Docker.app/Contents/Resources/bin ]]; then
    export PATH="/Applications/Docker.app/Contents/Resources/bin:$PATH"
fi
mkdir -p build/test
out=$(mktemp -d build/test/cache-block-size.XXXXXX)
echo "Cache block test output $PWD/$out"
docker run --rm --init -v "$PWD:/repo" -w /repo "${DOCKER_IMAGE:-mints-linux-verilator:5.046}" bash -ec '
    out=$1
    for bytes in 32 64; do
        for style in 0 1; do
            tag=b${bytes}_s${style}
            verilator --binary -j 4 --timing --assert -Wno-fatal --top-module tb_icache_sync \
                -GSTYLE="$style" -GLINE_BYTES="$bytes" --Mdir "$out/i_$tag" -o sim \
                src/eei.sv fpga/de0-cv/mem_probe/rtl/ram_1r1w_be64.sv rtl/cache/icache.sv \
                tb/unit/sdram/tb_icache_sync.sv > "$out/i_$tag.build.log" 2>&1
            "$out/i_$tag/sim" > "$out/i_$tag.log" 2>&1
            grep "^ICACHE_REDIRECT_PENDING_PASS" "$out/i_$tag.log"
            grep "^ICACHE_SYNC_PASS" "$out/i_$tag.log"
            verilator --binary -j 4 --timing --assert -Wno-fatal --top-module tb_dcache \
                -GSTYLE="$style" -GLINE_BYTES="$bytes" --Mdir "$out/d_$tag" -o sim \
                -f tb/unit/cache/dcache_tb.f > "$out/d_$tag.build.log" 2>&1
            "$out/d_$tag/sim" +trace="$out/d_$tag.trace" > "$out/d_$tag.log" 2>&1
            grep -E "^\[T\] cold miss:|^DCACHE_TB_PASS" "$out/d_$tag.log"
        done
        cmp "$out/d_b${bytes}_s0.trace" "$out/d_b${bytes}_s1.trace"
    done
' cache-block-test "$out"
