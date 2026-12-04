#!/usr/bin/env bash
# Run one ACT4 generation directory in the MiNTs RISC-V/Verilator image.
set -euo pipefail
out=${ACT4_OUT:?Set ACT4_OUT to a generation run directory}
elfs=$out/generated/mints-rv64/elfs
find "$elfs" -type f -name '*.elf' -print | sort > "$out/elf-list"
if [[ ! -s "$out/elf-list" ]]; then
    echo "No ACT4 ELFs in $elfs" >&2
    exit 1
fi
while IFS= read -r elf; do
    sha256sum "$elf"
    riscv64-unknown-elf-objcopy -O binary "$elf" "$elf.bin"
    python3 tools/bin2hex.py 8 "$elf.bin" > "$elf.bin.hex"
done < "$out/elf-list" > "$out/elf.sha256"
if [[ -z ${ACT4_SIM:-} ]]; then
    fp=0 bitmanip=0 zfhmin=0 zfa=0 mop=0 rva23dev=0 rva23extra=0 pma=0 vector_ldst=0 vector_fp=0 hypervisor=0
    case ${ACT4_PROFILE:-rv64imac} in
        rv64gc) fp=1 ;;
        rv64zfhmin) zfhmin=1 ;;
        rv64zfa) zfa=1 ;;
        rv64b) bitmanip=1 ;;
        rv64mop) mop=1 ;;
        rv64scalar) fp=1; bitmanip=1; zfhmin=1; zfa=1; mop=1 ;;
        rv64rva23dev) rva23dev=1 ;;
        rv64rva23scalar) fp=1; bitmanip=1; zfhmin=1; zfa=1; mop=1; rva23dev=1; rva23extra=1 ;;
        rv64pma) pma=1 ;;
        rv64zvbbprobe|rv64vls32probe|rv64vls32audit|rv64vlsaudit|rv64vfixedprobe|rv64vwideprobe|rv64vx32audit|rv64vxaudit) vector_ldst=1 ;;
        rv64zvfhminprobe|rv64vopsprobe|rv64vregmoveprobe|rv64vfwideprobe|rv64vfaudit|rv64vx64fullvprobe) vector_fp=1 ;;
        rv64hprobe) hypervisor=1 ;;
        rv64imac) ;;
        *) echo "Unknown ACT4_PROFILE=$ACT4_PROFILE" >&2; exit 2 ;;
    esac
    svpbmt=${ACT4_SVPBMT:-0}
    svinval=$rva23dev
    if [[ $hypervisor == 1 ]]; then svinval=1; fi
    bounded=$rva23extra
    if [[ $svpbmt == 1 || $pma == 1 ]]; then bounded=1; fi
    make -j"${ACT4_JOBS:-4}" build OBJ_DIR="$out/obj" EXPERIMENTAL_RV64GC="$fp" EXPERIMENTAL_VECTOR_LDST="$vector_ldst" \
        EXPERIMENTAL_VECTOR_FP="$vector_fp" EXPERIMENTAL_H_VMEM="$hypervisor" EXPERIMENTAL_H_G_TLB="$hypervisor" \
        EXPERIMENTAL_BITMANIP="$bitmanip" EXPERIMENTAL_ZFHMIN="$zfhmin" EXPERIMENTAL_ZFA="$zfa" \
        EXPERIMENTAL_MOP="$mop" EXPERIMENTAL_ZICBOZ="$rva23dev" EXPERIMENTAL_SSTC="$rva23dev" \
        EXPERIMENTAL_SVINVAL="$svinval" EXPERIMENTAL_ZICBOM="$rva23dev" \
        EXPERIMENTAL_SVNAPOT="$rva23dev" EXPERIMENTAL_ZAWRS="$rva23extra" \
        EXPERIMENTAL_SSNPM="$rva23extra" EXPERIMENTAL_SVPBMT="$svpbmt" EXPERIMENTAL_SSCOFPMF="${ACT4_SSCOFPMF:-0}" \
        EXPERIMENTAL_ZICCLSM="${ACT4_ZICCLSM:-0}" SIM_RAM_BOUNDED="$bounded" ACT4_EXT_IRQ="${ACT4_EXT_IRQ:-0}" > "$out/rtl-build.log" 2>&1
fi
sim=${ACT4_SIM:-$out/obj/sim}
sha256sum "$sim" > "$out/simulator.sha256"
if [[ -f ${sim%/*}/sim.cfg ]]; then
    cp "${sim%/*}/sim.cfg" "$out/simulator.cfg"
    if [[ ${ACT4_EXT_IRQ:-0} == 1 ]] &&
       ! grep -Fq ' -DSVCPU_ACT4_EXT_IRQ=1 ' "$out/simulator.cfg"; then
        echo "This ACT4 fixture requires a simulator built with ACT4_EXT_IRQ=1." >&2
        exit 2
    fi
fi
if [[ ${ACT4_PROFILE:-} == rv64discoverycore ]]; then
    cfg=$out/simulator.cfg
    for define in SVCPU_EXPERIMENTAL_RVA23_DISCOVERY=1 SVCPU_CACHE_BLOCK_BYTES=64; do
        if [[ ! -s $cfg ]] || ! grep -Fq " -D$define " "$cfg"; then
            printf '%s requires a discovery simulator with %s.\n' "$ACT4_PROFILE" "$define" >&2
            exit 2
        fi
    done
    if [[ ${ACT4_EXT_IRQ:-0} == 0 ]] && grep -Fq ' -DSVCPU_ACT4_EXT_IRQ=1 ' "$cfg"; then
        echo "Use ACT4_EXT_IRQ=1 with the IRQ-enabled discovery simulator." >&2
        exit 2
    fi
fi
boot_flags=()
if [[ -f $out/simulator.cfg ]] && grep -Fq ' -DSVCPU_EXPERIMENTAL_SHA_STATEEN=1 ' "$out/simulator.cfg"; then
    boot_flags+=('RISCV_CFLAGS=-march=rv64ima_zicsr -mabi=lp64 -mcmodel=medany -nostdlib -nostartfiles -DACT4_BOOT_SHA_STATEEN')
fi
make bootrom-build TEST_BUILD_DIR="$out/boot" "${boot_flags[@]}"
python3 -u tools/run_riscv_tests.py "$sim" "$elfs" -r \
    --rom "$out/boot/bootrom.hex" -o "$out/results" -t "${TEST_TIMEOUT:-10}" \
    --jobs "${ACT4_JOBS:-4}" --require-pass-marker
