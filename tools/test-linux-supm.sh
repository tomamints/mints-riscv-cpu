#!/usr/bin/env bash
# Boot the stock Linux v6.13 pointer_masking kselftest on the opt-in Ssnpm simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SUPM_SIM:?Set SUPM_SIM to an F/D- and Ssnpm-enabled simulator inside the repo}"
: "${SUPM_OPENSBI_BIN:?Set SUPM_OPENSBI_BIN to a compatible fw_jump.bin inside the repo}"
test -x "$SUPM_SIM"
test -s "$SUPM_OPENSBI_BIN"
mkdir -p build/linux-supm
out=${SUPM_OUT:-}
if [[ -z $out ]]; then out=$(mktemp -d build/linux-supm/run.XXXXXX); fi
mkdir -p "$out"
if [[ -d /Applications/Docker.app/Contents/Resources/bin ]]; then
  export PATH="/Applications/Docker.app/Contents/Resources/bin:$PATH"
fi
echo "Linux Supm output $PWD/$out"
docker run --rm --init -i -v "$PWD:/repo" -v "${SOURCES_VOLUME:-mints-linux-sources}:/sources" -w /repo \
  "${DOCKER_IMAGE:-mints-linux-verilator:5.046}" bash -s -- \
  "$out" "$SUPM_SIM" "$SUPM_OPENSBI_BIN" "${SUPM_TIMEOUT:-7200}" "${JOBS:-5}" "${SUPM_REUSE_KERNEL:-0}" <<'CONTAINER'
set -euo pipefail
out=$1 sim=$2 fw=$3 limit=$4 jobs=$5 reuse=$6
src=/sources/linux-6.13
archive=$src.tar.xz
kernel=$(realpath "$out")/kernel
if [[ ! -f $src/Makefile ]]; then
    if [[ ! -s $archive ]]; then
        curl -fLsS --retry 2 --connect-timeout 15 -o "$archive.part" \
            https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.13.tar.xz
        mv "$archive.part" "$archive"
    fi
    echo "e79dcc6eb86695c6babfb07c2861912b635d5075c6cd1cd0567d1ea155f80d6e  $archive" | sha256sum -c -
    tar -xJf "$archive" -C /sources
fi
if [[ $reuse != 1 ]]; then
    export KBUILD_BUILD_USER=mints KBUILD_BUILD_HOST=verilator
    export KBUILD_BUILD_TIMESTAMP='2025-01-19 00:00:00 UTC' KBUILD_BUILD_VERSION=1
    mkdir -p "$kernel"
    k=(make -C "$src" O="$kernel" ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu-)
    (
        "${k[@]}" allnoconfig
        (cd "$kernel" && "$src/scripts/kconfig/merge_config.sh" -m .config /repo/platform/linux_minbringup.fragment)
        "$src/scripts/config" --file "$kernel/.config" --enable FPU --enable RISCV_ISA_SUPM --disable COMPAT
        "${k[@]}" olddefconfig
        "${k[@]}" -j"$jobs" Image
    ) > "$out/kernel-build.log" 2>&1 || { tail -30 "$out/kernel-build.log"; exit 1; }
    cp "$kernel/arch/riscv/boot/Image" "$out/Image"
    cp "$kernel/.config" "$out/linux.config"
fi
grep -qx 'CONFIG_RISCV_ISA_SUPM=y' "$out/linux.config"
grep -qx 'CONFIG_FPU=y' "$out/linux.config"
test -s "$out/Image"
test -x "$kernel/usr/gen_init_cpio"
test_source=$src/tools/testing/selftests/riscv/abi/pointer_masking.c
echo "e7e8284dbcf0842f6053defcdd4a1e02f79ce8e4ff3b2a02ea8fe6479ab3dc64  $test_source" | sha256sum -c -
riscv64-linux-gnu-gcc -O2 -static -I"$src/tools/include" -o "$out/pointer_masking" "$test_source"
riscv64-linux-gnu-gcc -O2 -static -Wall -Wextra -Werror -o "$out/init" tb/sw/linux/supm_init.c
cat > "$out/initramfs.list" <<LIST
dir /dev 0755 0 0
dir /proc 0555 0 0
nod /dev/console 0600 0 0 c 5 1
nod /dev/zero 0666 0 0 c 1 5
file /init $out/init 0755 0 0
file /pointer_masking $out/pointer_masking 0755 0 0
LIST
"$kernel/usr/gen_init_cpio" -t 1737244800 "$out/initramfs.list" > "$out/initramfs.cpio"
make -s linux-bootrom-build PLATFORM_BUILD_DIR="$out/platform" >/dev/null
dtc -i platform -I dts -O dtb -o "$out/platform/supm.dtb" tb/sw/linux/supm.dts
initrd_size=$(stat -c %s "$out/initramfs.cpio")
fdtput -t x "$out/platform/supm.dtb" /chosen linux,initrd-start 0 83000000
fdtput -t x "$out/platform/supm.dtb" /chosen linux,initrd-end 0 "$(printf %x "$((0x83000000 + initrd_size))")"
python3 tools/make_linux_ram_hex.py --payload "$fw" --dtb "$out/platform/supm.dtb" \
    --dtb-offset 0x7f00000 --size 0x8000000 --reserve 0x2200000:0x10000:opensbi-fdt-copy \
    --blob "0x200000:$out/Image" --blob "0x3000000:$out/initramfs.cpio" -o "$out/platform/opensbi_ram.hex"
sha256sum "$test_source" "$out"/{linux.config,Image,pointer_masking,initramfs.cpio} "$fw" "$sim" \
    "$out/platform/"{bootrom_linux.hex,supm.dtb,opensbi_ram.hex} > "$out/artifacts.sha256"

timeout --kill-after=5 "$limit" python3 -u - "$out" "$sim" <<'PY'
from pathlib import Path
import re
import subprocess
import sys

out = Path(sys.argv[1])
command = ["stdbuf", "-oL", sys.argv[2], out / "platform/bootrom_linux.hex",
           out / "platform/opensbi_ram.hex", "0"]
cases = set()
planned = False
with (out / "uart.log").open("w") as log, subprocess.Popen(
    command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace"
) as sim:
    try:
        for line in sim.stdout:
            log.write(line)
            log.flush()
            print(line, end="", flush=True)
            line = line.strip()
            if line.startswith(("not ok ", "SUPM-SELFTEST-FAIL", "Bail out!")) or "Kernel panic" in line:
                sys.exit(1)
            if line == "1..61":
                planned = True
            match = re.match(r"^ok (\d+) ", line)
            if match and "# SKIP" not in line:
                case = int(match[1])
                if case in cases:
                    sys.exit(f"Repeated upstream TAP result: {case}")
                cases.add(case)
            if line == "SUPM-SELFTEST-PASS":
                if not planned or cases != set(range(1, 62)):
                    sys.exit(f"Upstream TAP results incomplete or skipped: {sorted(cases)}")
                sys.exit(0)
        sys.exit("Simulation stopped without a passing Supm selftest")
    finally:
        if sim.poll() is None:
            sim.terminate()
            try:
                sim.wait(timeout=3)
            except subprocess.TimeoutExpired:
                sim.kill()
PY
CONTAINER
