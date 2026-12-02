#!/usr/bin/env bash
# Build the small Linux/HS and KVM userspace fixture in the Linux toolchain image.
set -euo pipefail
cd /repo
: "${JOBS:=4}"
: "${H_KVM_DIR:=build/h-kvm}"
: "${LINUX_SRC:=/sources/linux-6.12}"
: "${GUEST_IMAGE:=build/external/linux-out/Image-linux-6.12-riscv64-busybox-autotest-initramfs}"
: "${OPENSBI_BIN:=build/external/opensbi/build/platform/generic/firmware/fw_jump.bin}"
: "${H_KVM_HOST_ONLY:=0}"
: "${H_KVM_INTEGRATED:=0}"
export KBUILD_BUILD_USER=mints KBUILD_BUILD_HOST=verilator
export KBUILD_BUILD_TIMESTAMP='2024-11-17 00:00:00 UTC' KBUILD_BUILD_VERSION=1
out=$(realpath -m "$H_KVM_DIR")
fw=$(realpath "$OPENSBI_BIN")
test -f "$LINUX_SRC/Makefile"
test -s "$fw"
if [[ $H_KVM_HOST_ONLY != 1 ]]; then
    guest=$(realpath "$GUEST_IMAGE")
    test -s "$guest"
fi
mkdir -p "$out"
host_dts=tb/sw/kvm/host.dts
host_sources=(tb/sw/kvm/init.c)
host_config=()
boot_opts=()
if [[ $H_KVM_INTEGRATED == 1 ]]; then
    host_dts=tb/sw/kvm/host-rvv.dts
    host_sources+=(-DKVM_RVV -DRVV_LIBRARY tb/sw/kvm/vector_guest.S tb/sw/linux/rvv_context.S)
    host_config+=(-e FPU -e RISCV_ISA_V -e RISCV_ISA_V_DEFAULT_ENABLE -d RISCV_ISA_V_PREEMPTIVE)
    boot_opts+=(LINUX_BOOTROM_SRC=tb/sw/kvm/bootrom-rvv.S)
fi
riscv64-linux-gnu-gcc -O2 -march=rv64imac_zicsr_zifencei -mabi=lp64 -nostdlib -static \
  -fno-pie -no-pie -fno-stack-protector -ffreestanding -msmall-data-limit=0 -mno-relax \
  -Wl,-e,_start -Wl,--build-id=none -Wl,--no-relax \
  -Wall -Wextra -Werror -o "$out/init" "${host_sources[@]}"
dtc -i platform -i tb/sw/kvm -I dts -O dtb -o "$out/host.dtb" "$host_dts"

cat > "$out/initramfs.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
dir /tmp 0755 0 0
file /init $out/init 0755 0 0
LIST
if [[ $H_KVM_HOST_ONLY != 1 ]]; then
    dtc -I dts -O dtb -o "$out/guest.dtb" tb/sw/h-linux/guest.dts
    printf 'file /guest.Image %s 0644 0 0\nfile /guest.dtb %s 0644 0 0\n' "$guest" "$out/guest.dtb" >> "$out/initramfs.list"
fi

# The kernel output stays in the container's Linux filesystem for the build.
kernel_build=$(mktemp -d /tmp/mints-h-kvm-kernel.XXXXXX)
trap 'rm -rf "$kernel_build"' EXIT
kmake=(make -C "$LINUX_SRC" O="$kernel_build" ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu-)
"${kmake[@]}" allnoconfig
(cd "$kernel_build" && "$LINUX_SRC/scripts/kconfig/merge_config.sh" -m .config /repo/platform/linux_minbringup.fragment)
"$LINUX_SRC/scripts/config" --file "$kernel_build/.config" \
  -e VIRTUALIZATION -e KVM -d INITRAMFS_COMPRESSION_GZIP -e INITRAMFS_COMPRESSION_NONE \
  --set-str INITRAMFS_SOURCE "$out/initramfs.list" "${host_config[@]}"
"${kmake[@]}" olddefconfig
grep -qx CONFIG_KVM=y "$kernel_build/.config"
if [[ $H_KVM_INTEGRATED == 1 ]]; then
    grep -qx CONFIG_RISCV_ISA_V=y "$kernel_build/.config"
fi
"${kmake[@]}" -j"$JOBS" Image
cp "$kernel_build/arch/riscv/boot/Image" "$out/host.Image"
cp "$kernel_build/.config" "$out/host.config"
cp "$kernel_build/System.map" "$out/host.System.map"
make linux-bootrom-build PLATFORM_BUILD_DIR="$out/platform" "${boot_opts[@]}"
python3 tools/make_linux_ram_hex.py --payload "$fw" --dtb "$out/host.dtb" \
  --dtb-offset 0x7f00000 --size 0x8000000 --reserve 0x2200000:0x10000:opensbi-fdt-copy \
  --blob "0x200000:$out/host.Image" -o "$out/host-ram.hex"
