#!/usr/bin/env bash
# Replay the pinned upstream Hypervisor_Interrupts suite on a MiNTs H simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${DAMO_H_IRQ_SIM:?Set DAMO_H_IRQ_SIM to a repository-relative H simulator executable}"
if [[ ! -x $DAMO_H_IRQ_SIM ]]; then
  echo "Simulator is not executable: $DAMO_H_IRQ_SIM" >&2
  exit 2
fi
if [[ -d /Applications/Docker.app/Contents/Resources/bin ]]; then
  export PATH="/Applications/Docker.app/Contents/Resources/bin:$PATH"
fi

revision=3d7b83b79799f57f812da13b2a21b055e79b6c27
archive_sha256=8ff87e4da52899aa75b47909cb5d6cab4100939ef960f2f8c72dc69cbf73e457
mkdir -p build/damo-h-irq
out=$(mktemp -d build/damo-h-irq/run.XXXXXX)
echo "Damo interrupt results: $out"
curl --fail --silent --show-error --location --retry 2 \
  "https://codeload.github.com/XUANTIE-RV/damo-rv-priv-ats/tar.gz/$revision" \
  -o "$out/upstream.tar.gz"

docker run --rm --init -i -v "$PWD:/repo" -w /repo \
  "${DOCKER_IMAGE:-mints-linux-verilator:5.046}" \
  bash -s -- "$out" "$archive_sha256" "$DAMO_H_IRQ_SIM" "${DAMO_H_IRQ_TIMEOUT:-180}" <<'CONTAINER'
set -euo pipefail
out=$1 archive_sha256=$2 sim=$3 timeout=$4
printf '%s  %s\n' "$archive_sha256" "$out/upstream.tar.gz" | sha256sum -c -
src=$out/src
mkdir -p "$src"
tar -xf "$out/upstream.tar.gz" -C "$src" --strip-components=1
cp -R "$src/config/sail-rv64-max" "$src/config/mints"
header=$src/config/mints/platform_config.h
# Keep upstream tohost completion. Only adapt console and RAM size to MiNTs.
sed -i -e 's/^#define PLATFORM_UART_TYPE *1$/#define PLATFORM_UART_TYPE 0/' \
  -e 's/^#define PLATFORM_MEM_SIZE *0x10000000UL.*/#define PLATFORM_MEM_SIZE 0x08000000UL/' \
  -e 's/^#define CONFIG_NAME .*/#define CONFIG_NAME "MiNTs Verilator fixture"/' "$header"
suite=$src/Hypervisor_Interrupts
if ! make -C "$suite" -j4 CONFIG=mints > "$out/build.log" 2>&1; then
  tail -n 30 "$out/build.log" >&2
  exit 1
fi
elf=$suite/hypervisor_interrupts_test.elf
riscv64-unknown-elf-objcopy -O binary "$elf" "$elf.bin"
python3 tools/bin2hex.py 8 "$elf.bin" > "$elf.bin.hex"
make -s bootrom-build TEST_BUILD_DIR="$out/boot"
sha256sum "$sim" "$elf" "$out/boot/bootrom.hex" > "$out/inputs.sha256"
if [[ -f ${sim%/*}/sim.cfg ]]; then cp "${sim%/*}/sim.cfg" "$out/simulator.cfg"; fi
python3 tools/run_riscv_tests.py "$sim" "$suite" hypervisor_interrupts_test \
  --rom "$out/boot/bootrom.hex" -o "$out/results" -t "$timeout" --require-pass-marker
# Report the suite's case counts, not just the successful ELF exit status.
grep -E '^[[:space:]]*(Total|Passed|Failed|Skipped|Assertions):' "$out/results/"*hex.txt | tr -d '\r'
grep -Eq '^[[:space:]]*Failed:[[:space:]]+0[[:space:]]*$' "$out/results/"*hex.txt
CONTAINER
