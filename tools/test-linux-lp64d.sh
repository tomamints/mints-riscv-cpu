#!/usr/bin/env bash
# Isolated Linux/LP64D test in the experimental RV64GC simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
image=${DOCKER_IMAGE:-mints-linux-verilator:5.046}
sources=${SOURCES_VOLUME:-mints-linux-sources}

bash tools/setup-hardfloat.sh
if ! docker image inspect "$image" >/dev/null 2>&1; then
    docker build -f Dockerfile.linux -t "$image" .
fi
mkdir -p build/linux-lp64d
out=$(mktemp -d build/linux-lp64d/run.XXXXXX)
echo "Linux LP64D output $PWD/$out"
git rev-parse HEAD > "$out/mints-revision"
docker image inspect --format '{{.Id}}' "$image" > "$out/container-image"
docker run --rm --init -v "$PWD:/repo" -v "$sources:/sources" \
    -e OUT="$out" -e JOBS="${JOBS:-4}" -e LP64D_TIMEOUT="${LP64D_TIMEOUT:-1200}" \
    -e LP64D_SIM="${LP64D_SIM:-}" \
    -w /repo "$image" bash tools/test-linux-lp64d-container.sh
