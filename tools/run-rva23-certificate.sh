#!/usr/bin/env bash
# Local assessment using the upstream RVA23 selection. Does not submit a report.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 0 ]]; then
    echo "Usage: $0" >&2
    exit 2
fi
if [[ -d /Applications/Docker.app/Contents/Resources/bin ]]; then
    export PATH="/Applications/Docker.app/Contents/Resources/bin:$PATH"
fi
act_revision=8885b81f0ec407feed6e17ec17da5f8728429357
generator=${ACT4_IMAGE:-mints-act4:sail-0.16}
verilator=${VERILATOR_IMAGE:-mints-linux-verilator:5.046}
jobs=${JOBS:-6}
timeout=${TEST_TIMEOUT:-90}
if ! docker image inspect "$generator" >/dev/null 2>&1 && [[ -z ${ACT4_IMAGE:-} ]]; then
    docker build -t "$generator" tools/act4
fi
if ! docker image inspect "$verilator" >/dev/null 2>&1 && [[ -z ${VERILATOR_IMAGE:-} ]]; then
    docker build -t "$verilator" -f Dockerfile.linux .
fi
docker image inspect "$verilator" >/dev/null
bash tools/setup-hardfloat.sh

mkdir -p build/rva23-discovery
out=$(mktemp -d build/rva23-discovery/certificate.XXXXXX)
printf 'RVA23 assessment files at %s\n' "$out"
git rev-parse HEAD > "$out/verification-revision"
git status --short > "$out/source-status"
git diff --binary HEAD -- src rtl core.f Makefile tb/tb_verilator.cpp > "$out/dut.diff"
docker image inspect --format '{{.Id}}' "$generator" > "$out/generator-image.id"
docker image inspect --format '{{.Id}}' "$verilator" > "$out/verilator-image.id"

git init -q "$out/upstream"
git -C "$out/upstream" fetch -q --depth=1 https://github.com/riscv/riscv-arch-test.git "$act_revision"
git -C "$out/upstream" checkout -q --detach FETCH_HEAD
git -C "$out/upstream" rev-parse HEAD > "$out/act4-revision"
python3 tools/act4/prepare_rva23_certificate.py "$out/upstream" "$out/config"
shasum -a 256 "$out/config/"* > "$out/config.sha256"

docker run --rm --init -v "$PWD:/repo" -w /repo "$verilator" \
    make -j"$jobs" build bootrom-build EXPERIMENTAL_RVA23_DISCOVERY=1 ACT4_EXT_IRQ=1 \
    DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8 OBJ_DIR="$out/obj" \
    TEST_BUILD_DIR="$out/boot" OPT_FAST=-O3 OPT_SLOW=-O2 > "$out/build-sim.log" 2>&1
shasum -a 256 "$out/obj/sim" "$out/obj/sim.cfg" "$out/boot/bootrom.hex" > "$out/candidate.sha256"

generation=0
docker run --rm --init -e MISE_TRUSTED_CONFIG_PATHS=/act4 \
    -v "$PWD/$out/upstream:/act4" -v "$PWD/$out/config:/cfg:ro" -v "$PWD/$out:/evidence" -w /act4 \
    "$generator" bash -ec '
        sail_riscv_sim --version
        riscv64-unknown-elf-gcc --version | head -1
        make CONFIG_FILES=/cfg/test_config.yaml CERTIFICATE=RVA23 WORKDIR=/evidence/generated JOBS="$1"
    ' bash "$jobs" > "$out/generate.log" 2>&1 || generation=$?
printf '%s\n' "$generation" > "$out/generate.exit"
if [[ ! -s "$out/generated/mints-rv64/test_list.md" ]]; then
    echo "ACT4 did not finish suite selection. See $out/generate.log" >&2
    exit 1
fi

simulation=0
docker run --rm --init -v "$PWD:/repo" -w /repo "$verilator" \
    python3 -u tools/act4/run_rva23_certificate.py "$out/generated/mints-rv64" "$out/obj/sim" \
    "$out/boot/bootrom.hex" "$out/results" --jobs "$jobs" --timeout "$timeout" \
    > "$out/simulation.log" 2>&1 || simulation=$?
printf '%s\n' "$simulation" > "$out/simulation.exit"
tail -1 "$out/simulation.log"
shasum -a 256 -c "$out/config.sha256" "$out/candidate.sha256"
(( generation == 0 && simulation == 0 ))
