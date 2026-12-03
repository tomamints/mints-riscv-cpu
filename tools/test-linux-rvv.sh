#!/usr/bin/env bash
# Isolated Linux 6.12 userspace test on the experimental vector simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -d /Applications/Docker.app/Contents/Resources/bin ]]; then
    export PATH="/Applications/Docker.app/Contents/Resources/bin:$PATH"
fi
image=${DOCKER_IMAGE:-mints-linux-verilator:5.046}
compiler=${RVV_COMPILER_IMAGE:-mints-act4:sail-0.16}
sources=${SOURCES_VOLUME:-mints-linux-sources}
discovery=${RVV_DISCOVERY:-0}
case "$discovery" in
    0) default_timeout=1800 ;;
    1) default_timeout=5400 ;;
    *) echo "RVV_DISCOVERY must be 0 or 1" >&2; exit 2 ;;
esac

bash tools/setup-hardfloat.sh
if ! docker image inspect "$image" >/dev/null 2>&1; then
    docker build -f Dockerfile.linux -t "$image" .
fi
if ! docker image inspect "$compiler" >/dev/null 2>&1; then
    docker build -t "$compiler" tools/act4
fi
mkdir -p build/linux-rvv
out=$(mktemp -d build/linux-rvv/run.XXXXXX)
echo "Linux RVV output $PWD/$out"
git rev-parse HEAD > "$out/mints-revision"
docker image inspect --format '{{.Id}}' "$image" > "$out/container-image"
docker image inspect --format '{{.Id}}' "$compiler" > "$out/compiler-image"
docker run --rm --init -v "$PWD:/repo" -w /repo --entrypoint bash "$compiler" \
    -ec 'riscv64-unknown-elf-gcc --version; make build-rv64-vector-c-object TEST_BUILD_DIR="$1"' \
    bash "$out" > "$out/workload-build.log" 2>&1 || {
    echo "Workload build failed. See $out/workload-build.log" >&2
    exit 1
}
docker run --rm --init -v "$PWD:/repo" -v "$sources:/sources" -w /repo \
    -e OUT="$out" -e JOBS="${JOBS:-5}" -e RVV_TIMEOUT="${RVV_TIMEOUT:-$default_timeout}" \
    -e RVV_DISCOVERY="$discovery" -e RVV_NEGATIVE_SIM="${RVV_NEGATIVE_SIM:-}" \
    -e RVV_SIM="${RVV_SIM:-}" \
    "$image" bash tools/test-linux-rvv-container.sh
