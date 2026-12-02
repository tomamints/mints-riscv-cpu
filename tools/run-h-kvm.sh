#!/usr/bin/env bash
# Build and boot the Linux KVM smoke fixture on the experimental simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${DOCKER_IMAGE:=mints-linux-verilator:5.046}"
: "${SOURCES_VOLUME:=mints-linux-sources}"
: "${H_KVM_DIR:=build/h-kvm}"
: "${JOBS:=4}"
: "${GUEST_IMAGE:=build/external/linux-out/Image-linux-6.12-riscv64-busybox-autotest-initramfs}"
: "${OPENSBI_BIN:=build/external/opensbi/build/platform/generic/firmware/fw_jump.bin}"
: "${H_KVM_CYCLES:=2200000000}"
: "${H_KVM_HOST_ONLY:=0}"
: "${H_KVM_SKIP_BUILD:=0}"
docker run --rm --init -v "$PWD:/repo" -v "$SOURCES_VOLUME:/sources:ro" -w /repo \
  -e H_KVM_DIR="$H_KVM_DIR" -e JOBS="$JOBS" -e GUEST_IMAGE="$GUEST_IMAGE" -e OPENSBI_BIN="$OPENSBI_BIN" \
  -e H_KVM_CYCLES="$H_KVM_CYCLES" -e H_KVM_HOST_ONLY="$H_KVM_HOST_ONLY" -e H_KVM_SKIP_BUILD="$H_KVM_SKIP_BUILD" \
  "$DOCKER_IMAGE" bash -ec '
    if [[ $H_KVM_SKIP_BUILD != 1 ]]; then
      bash tools/build-h-kvm-container.sh
      make -j"$JOBS" EXPERIMENTAL_H_KVM=1 DCACHE_LINE_COUNT=512 DCACHE_STORE_BUFFER_DEPTH=8 \
        OPT_FAST="-O3 -march=native" build OBJ_DIR="$H_KVM_DIR/obj"
    fi
    args=()
    if [[ $H_KVM_HOST_ONLY == 1 ]]; then args+=(--host-only); fi
    exec python3 tools/run-h-kvm-smoke.py --log "$H_KVM_DIR/uart.log" "${args[@]}" -- \
      "$H_KVM_DIR/obj/sim" "$H_KVM_DIR/platform/bootrom_linux.hex" "$H_KVM_DIR/host-ram.hex" "$H_KVM_CYCLES"
  '
