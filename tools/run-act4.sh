#!/usr/bin/env bash
# Generate RV64 ACT4 tests with Sail and run the self-checking ELFs in Verilator.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=$PWD
revision=${ACT4_REVISION:-98a1ec7b0ae0373e25b015cb0f4bf8b0dd5f9924}
simulator=${VERILATOR_IMAGE:-mints-linux-verilator:5.046}
jobs=${JOBS:-4}
timeout=${TEST_TIMEOUT:-10}
sim_override=
if [[ -n ${ACT4_SIM:-} ]]; then
    sim_path=$(realpath "$ACT4_SIM")
    if [[ $sim_path != "$repo/"* || ! -x $sim_path ]]; then
        echo "ACT4_SIM must point to an executable simulator inside this checkout." >&2
        exit 2
    fi
    sim_override=${sim_path#"$repo/"}
fi

replay=
if [[ $# -eq 2 && $1 == --replay ]]; then
    replay=$(cd "$2" && pwd)
    if [[ -z ${TEST_TIMEOUT:-} && -s "$replay/test-timeout" ]]; then
        timeout=$(<"$replay/test-timeout")
    fi
elif [[ $# -gt 1 || ${1:-} == --replay ]]; then
    echo "Usage: $0 [path-to-act4-checkout] | --replay ACT4_RUN_DIR" >&2
    exit 2
fi
source=
if [[ -z $replay && $# -eq 1 ]]; then
    source=$(cd "$1" && pwd -P)
    source_root=$(git -C "$source" rev-parse --show-toplevel 2>/dev/null) || source_root=
    if [[ -z $source_root || $(cd "$source_root" && pwd -P) != "$source" ]]; then
        echo "Pass the root of an ACT4 Git checkout, or use --replay for a generated run." >&2
        exit 2
    fi
    if [[ ! -f "$source/framework/src/act/select_tests.py" ]]; then
        echo "ACT4 framework not found in the supplied checkout." >&2
        exit 2
    fi
fi
profile=${ACT4_PROFILE:-rv64imac}
if [[ -n $replay ]]; then
    fixture_profile=rv64imac
    if [[ -f "$replay/profile" ]]; then
        fixture_profile=$(cat "$replay/profile")
    fi
    if [[ -n ${ACT4_PROFILE:-} && $profile != "$fixture_profile" ]]; then
        echo "ACT4_PROFILE=$profile disagrees with the fixture profile $fixture_profile" >&2
        exit 2
    fi
    profile=$fixture_profile
fi
fixture_flag() {
    local variable=$1 file=$2 value fixture
    value=${!variable:-0}
    if [[ -n $replay ]]; then
        fixture=0
        if [[ -f "$replay/$file" ]]; then fixture=$(cat "$replay/$file"); fi
        if [[ -n ${!variable:-} && $value != "$fixture" ]]; then
            echo "$variable=$value disagrees with the fixture value $fixture" >&2
            return 2
        fi
        value=$fixture
    fi
    case "$value" in
        0|1) printf '%s\n' "$value" ;;
        *) echo "$variable must be 0 or 1" >&2; return 2 ;;
    esac
}
external_irq=$(fixture_flag ACT4_EXT_IRQ external-irq)
svpbmt=$(fixture_flag ACT4_SVPBMT svpbmt)
sscofpmf=$(fixture_flag ACT4_SSCOFPMF sscofpmf)
zicclsm=$(fixture_flag ACT4_ZICCLSM zicclsm)
if [[ $profile == rv64hprobe ]]; then zicclsm=1; fi
if [[ $profile == rv64sha113* || $profile == rv64discovery* ]]; then
    zicclsm=1
    sscofpmf=1
    svpbmt=1
    if [[ -z $sim_override ]]; then
        echo "$profile requires ACT4_SIM from the corresponding opt-in build." >&2
        exit 2
    fi
fi
if [[ $profile == rv64vfullaudit && -z $sim_override ]]; then
    echo "rv64vfullaudit requires ACT4_SIM from EXPERIMENTAL_RVA23_INTEGRATION=1." >&2
    exit 2
fi

default_cache_block_bytes=32
case "$profile" in
    rv64scalar|rv64rva23dev|rv64rva23scalar|rv64sha113*|rv64vfullaudit|rv64discovery*) default_cache_block_bytes=64 ;;
esac
cache_block_bytes=${CACHE_BLOCK_BYTES:-$default_cache_block_bytes}
if [[ -n $replay && -z ${CACHE_BLOCK_BYTES:-} && -f "$replay/cache-block-bytes" ]]; then
    cache_block_bytes=$(cat "$replay/cache-block-bytes")
fi
case "$cache_block_bytes" in
    32|64) ;;
    *) echo "CACHE_BLOCK_BYTES must be 32 or 64" >&2; exit 2 ;;
esac
fixed_suites=
case "$profile" in
    rv64imac) default_suites=all ;;
    rv64hprobe) fixed_suites=Sv,Svinval ;;
    rv64discoverycore) fixed_suites=I,M,Zicsr,Zicntr,Zifencei ;;
    rv64discoveryfpatomic) fixed_suites=F,D,Zcd,Zaamo,Zalrsc ;;
    rv64discoverypriv) fixed_suites=Svinval,Svnapot,Svpbmt,Sscofpmf,Ssnpm ;;
    rv64discoveryscalar) fixed_suites=Zca,Zba,Zbb,Zbs,Zcb,Zfhmin,Zfa,Zicond,Zimop,Zcmop,Zihintntl,Zihintpause,Zicbop,Zicbom,Zicboz ;;
    rv64discoverysupervisor) fixed_suites=S,Exceptions,Sstvala,Ssu64xl,Sscounterenw,Svade,Zawrs ;;
    rv64sha113probe) fixed_suites=S,Ssstateen,Shcounterenw,Shgatpa,Shtvala,Shvsatpa,Shvstvala,Shvstvecd ;;
    rv64sha113audit) fixed_suites=S,H,Sstc,Ssstateen,Shcounterenw,Shgatpa,Shtvala,Shvsatpa,Shvstvala,Shvstvecd ;;
    rv64zvbbprobe) default_suites=Zvbb8,Zvbb16,Zvbb32,Zvbb64 ;;
    rv64vls32probe) default_suites=Vls32 ;;
    rv64vls32audit) fixed_suites=Vls32 ;;
    rv64vlsaudit) default_suites=Vls8,Vls16,Vls32,Vls64 ;;
    rv64vfixedprobe|rv64vwideprobe) default_suites=Vx8,Vx16,Vx32,Vx64 ;;
    rv64zvfhminprobe)
        default_suites=Zvfhmin
        bash tools/setup-hardfloat.sh
        ;;
    rv64vx32audit) fixed_suites=Vx32 ;;
    rv64vxaudit) fixed_suites=Vx8,Vx16,Vx32,Vx64 ;;
    rv64vx64fullvprobe) fixed_suites=Vx64 ;;
    rv64vfullaudit) fixed_suites=Vx8,Vx16,Vx32,Vx64,Vf32,Vf64,Vls8,Vls16,Vls32,Vls64,Zvfhmin,Zvbb8,Zvbb16,Zvbb32,Zvbb64 ;;
    rv64vfwideprobe) fixed_suites=Vf32 ;;
    rv64vfaudit) fixed_suites=Vf32,Vf64 ;;
    rv64vopsprobe)
        default_suites=Vf16,Vf32,Vf64,Vx8,Vx16,Vx32,Vx64
        bash tools/setup-hardfloat.sh
        ;;
    rv64vregmoveprobe)
        default_suites=Vf32,Vf64,Vx8,Vx16,Vx32,Vx64
        bash tools/setup-hardfloat.sh
        ;;
    rv64pma) default_suites=Ziccif,Ziccrse,Ziccamoa,Za64rs,Za128rs,Ssccptr,Sstvala ;;
    rv64b) default_suites=Zba,Zbb,Zbs,Zcb ;;
    rv64mop) default_suites=Zimop,Zcmop,Zihintntl,Zihintpause,Zicbop ;;
    rv64zfa)
        default_suites=Zfa
        bash tools/setup-hardfloat.sh
        ;;
    rv64zfhmin)
        default_suites=Zfhmin
        bash tools/setup-hardfloat.sh
        ;;
    rv64gc)
        default_suites=F,D,Zcd
        bash tools/setup-hardfloat.sh
        ;;
    rv64rva23dev) default_suites=Zicbom,Zicboz,Sstc,Svinval,Svnapot,Svade ;;
    rv64scalar|rv64rva23scalar)
        default_suites=all
        bash tools/setup-hardfloat.sh
        ;;
    *) echo "Unknown ACT4_PROFILE=$profile" >&2; exit 2 ;;
esac
if [[ -n $fixed_suites ]]; then
    default_suites=$fixed_suites
    if [[ $profile == rv64vf* || $profile == rv64vx64fullvprobe ]]; then bash tools/setup-hardfloat.sh; fi
fi
if [[ $profile == rv64discovery* && $cache_block_bytes != 64 ]]; then
    echo "$profile requires a 64-byte cache block." >&2
    exit 2
fi
if [[ $profile != rv64discovery* ]]; then
    if [[ $svpbmt == 1 && $default_suites != all && $profile != rv64sha113* ]]; then default_suites+=,Svpbmt; fi
    if [[ $sscofpmf == 1 && $default_suites != all && $profile != rv64sha113* ]]; then default_suites+=,Zihpm,Sscofpmf; fi
    if [[ $zicclsm == 1 && $default_suites != all && $profile != rv64hprobe && $profile != rv64sha113* ]]; then default_suites+=,Zicclsm; fi
fi
if [[ $profile == rv64zvbbprobe ]]; then
    if [[ ! ${ACT4_SUITES:-$default_suites} =~ ^Zvbb(8|16|32|64)(,Zvbb(8|16|32|64))*$ ]]; then
        echo "rv64zvbbprobe only selects Zvbb8, Zvbb16, Zvbb32 and Zvbb64" >&2
        exit 2
    fi
fi
if [[ $profile == rv64vlsaudit && ! ${ACT4_SUITES:-$default_suites} =~ ^Vls(8|16|32|64)(,Vls(8|16|32|64))*$ ]]; then
    echo "rv64vlsaudit only accepts Vls8, Vls16, Vls32 or Vls64 suites" >&2
    exit 2
fi
if [[ $profile == rv64vls32probe && ${ACT4_SUITES:-$default_suites} != Vls32 ]]; then
    echo "rv64vls32probe only selects the fixed Vls32 subset" >&2
    exit 2
fi
if [[ $profile == rv64zvfhminprobe && ${ACT4_SUITES:-$default_suites} != Zvfhmin ]]; then
    echo "rv64zvfhminprobe only selects the Zvfhmin suite" >&2
    exit 2
fi
if [[ -n $fixed_suites && ${ACT4_SUITES:-$default_suites} != "$fixed_suites" ]]; then
    echo "$profile only accepts its default suites: $fixed_suites" >&2
    exit 2
fi
if [[ $profile == rv64vopsprobe && ${ACT4_SUITES:-$default_suites} != Vf16,Vf32,Vf64,Vx8,Vx16,Vx32,Vx64 ]]; then
    echo "rv64vopsprobe only selects fixed subsets from Vf16,Vf32,Vf64,Vx8,Vx16,Vx32,Vx64" >&2
    exit 2
fi
if [[ $profile == rv64vregmoveprobe && ${ACT4_SUITES:-$default_suites} != Vf32,Vf64,Vx8,Vx16,Vx32,Vx64 ]]; then
    echo "rv64vregmoveprobe only selects fixed register-move subsets from Vf32,Vf64,Vx8,Vx16,Vx32,Vx64" >&2
    exit 2
fi
if [[ ( $profile == rv64vfixedprobe || $profile == rv64vwideprobe ) && ${ACT4_SUITES:-$default_suites} != Vx8,Vx16,Vx32,Vx64 ]]; then
    echo "$profile only selects a fixed subset from Vx8,Vx16,Vx32,Vx64" >&2
    exit 2
fi
suites=${ACT4_SUITES:-$default_suites}
mkdir -p build/act4
out=$(mktemp -d "$repo/build/act4/run.XXXXXX")
relative=${out#"$repo"/}
echo "ACT4 output $out"
printf '%s\n' "$profile" > "$out/profile"
printf '%s\n' "$external_irq" > "$out/external-irq"
printf '%s\n' "$svpbmt" > "$out/svpbmt"
printf '%s\n' "$sscofpmf" > "$out/sscofpmf"
printf '%s\n' "$zicclsm" > "$out/zicclsm"
printf '%s\n' "$cache_block_bytes" > "$out/cache-block-bytes"
git rev-parse HEAD > "$out/mints-revision"
git status --short --untracked-files=normal > "$out/mints-status"
docker image inspect "$simulator" --format '{{.Id}}' > "$out/simulator-image"
if [[ -n $replay ]]; then
    python3 tools/act4/compare.py stage "$replay" "$out"
elif [[ -n $source ]]; then
    # Include local source edits while keeping generation in an isolated copy.
    mkdir "$out/source"
    tar -C "$source" --exclude=.git --exclude=.venv --exclude=.bundle \
        --exclude=work --exclude=__pycache__ -cf - . | tar -C "$out/source" -xf -
    git -C "$source" rev-parse HEAD > "$out/source-revision"
    git -C "$source" status --porcelain > "$out/source-status"
else
    git init -q "$out/source"
    git -C "$out/source" fetch -q --depth=1 https://github.com/riscv/riscv-arch-test.git "$revision"
    git -C "$out/source" checkout -q --detach FETCH_HEAD
    git -C "$out/source" rev-parse HEAD > "$out/source-revision"
fi

generation_status=0
if [[ -z $replay ]]; then
    prepare_args=(--profile "$profile" --cache-block-bytes "$cache_block_bytes")
    if [[ $external_irq == 1 ]]; then prepare_args+=(--external-irq); fi
    if [[ $svpbmt == 1 ]]; then prepare_args+=(--svpbmt); fi
    if [[ $sscofpmf == 1 ]]; then prepare_args+=(--sscofpmf); fi
    if [[ $zicclsm == 1 ]]; then prepare_args+=(--zicclsm); fi
    python3 tools/act4/prepare.py "$out/source" "$out/config" "${prepare_args[@]}"
    if [[ -n ${ACT4_IMAGE:-} ]]; then
        generator=$ACT4_IMAGE
    else
        generator=mints-act4:sail-0.16
        docker build -t "$generator" tools/act4
    fi
    docker image inspect "$generator" --format '{{.Id}}' > "$out/generator-image"
    docker run --rm --init -e MISE_TRUSTED_CONFIG_PATHS=/act4 \
        -v "$out/source:/act4" -v "$out/config:/cfg:ro" -v "$out:/work" \
        "$generator" bash -ec '
            suites=$2
            make_args=()
            if [[ $suites != all ]]; then
                make_args+=(EXTENSIONS="$suites")
            fi
            act_args=()
            if [[ $3 == rv64hprobe ]]; then
                selected=/work/h-selected
                mkdir -p "$selected/priv/Sv" "$selected/priv/Svinval"
                ln -s /act4/tests/env "$selected/env"
                cp /act4/tests/priv/Sv/Sv_H_sv39*-00.S "$selected/priv/Sv/"
                cp /act4/tests/priv/Svinval/Svinval_H_sv39x4_inval-00.S \
                   /act4/tests/priv/Svinval/Svinval_H_Svinval_hstatus_vtvm-00.S "$selected/priv/Svinval/"
                act_args+=(--test-dir "$selected")
            elif [[ $3 == rv64sha113* || $3 == rv64discovery* ]]; then
                case "$3" in
                    rv64discoverycore) source=/work/discovery-core-source ;;
                    rv64discoveryfpatomic) source=/work/discovery-fpatomic-source ;;
                    rv64discoverypriv) source=/work/discovery-priv-source ;;
                    rv64discoveryscalar) source=/work/discovery-scalar-source ;;
                    rv64discoverysupervisor) source=/work/discovery-supervisor-source ;;
                    *) source=/work/sha113-source ;;
                esac
                mise exec -- uv run testgen testplans -o "$source" --jobs "$1" --extensions "$suites"
                ln -s /act4/tests/env "$source/env"
                act_args+=(--enable-experimental-extensions --test-dir "$source")
            elif [[ $3 == rv64vls32probe ]]; then
                mise exec -- uv run testgen testplans -o /work/vls-source --jobs "$1" --extensions Vls32
                selected=/work/vls-selected
                mkdir -p "$selected/rv64i/Vls32"
                ln -s /act4/tests/env "$selected/env"
                while IFS= read -r form; do
                    cp "/work/vls-source/rv64i/Vls32/Vls32-$form-00.S" "$selected/rv64i/Vls32/"
                done < /cfg/vls32-probe-cases.txt
                act_args+=(--enable-experimental-extensions --test-dir "$selected")
            elif [[ $3 == rv64vfixedprobe || $3 == rv64vwideprobe ]]; then
                stem=${3#rv64}
                stem=${stem%probe}
                source=/work/$stem-source
                selected=/work/$stem-selected
                mise exec -- uv run testgen testplans -o "$source" --jobs "$1" --extensions "$suites"
                mkdir -p "$selected"
                ln -s /act4/tests/env "$selected/env"
                shopt -s nullglob
                for suite in ${suites//,/ }; do
                    src=$source/rv64i/$suite
                    dst=$selected/rv64i/$suite
                    mkdir -p "$dst"
                    if [[ $3 == rv64vwideprobe ]]; then
                        cp "$src"/*-vwadd*.S "$src"/*-vwsub*.S "$src"/*-vzext.*.S "$src"/*-vsext.*.S "$dst/"
                    else
                        cp "$src"/*-vsadd*.S "$src"/*-vssub*.S "$src"/*-vaadd*.S "$src"/*-vasub*.S \
                           "$src"/*-vsmul.*.S "$src"/*-vssr*.S "$src"/*-vnclip*.S "$src"/*-vnsr*.S "$dst/"
                    fi
                done
                act_args+=(--enable-experimental-extensions --test-dir "$selected")
            elif [[ $3 == rv64vx64fullvprobe ]]; then
                # The embedded-vector audits do not select these SEW=64 forms.
                source=/work/vector-source
                selected=/work/vector-selected
                mise exec -- uv run testgen testplans -o "$source" --jobs "$1" --extensions Vx64
                mkdir -p "$selected/rv64i/Vx64"
                ln -s /act4/tests/env "$selected/env"
                cp "$source"/rv64i/Vx64/Vx64-vmulh*.S "$source"/rv64i/Vx64/Vx64-vsmul*.S "$selected/rv64i/Vx64/"
                act_args+=(--enable-experimental-extensions --test-dir "$selected")
            elif [[ $3 == rv64vls*audit || $3 == rv64vx*audit || $3 == rv64vfwideprobe || $3 == rv64vfaudit || $3 == rv64vfullaudit ]]; then
                source=/work/vector-source
                selected=$source
                mise exec -- uv run testgen testplans -o "$source" --jobs "$1" --extensions "$suites"
                if [[ $3 == rv64vfwideprobe ]]; then
                    selected=/work/vector-selected
                    src=$source/rv64i/Vf32
                    dst=$selected/rv64i/Vf32
                    mkdir -p "$dst"
                    cp "$src"/*-vfwadd.*.S "$src"/*-vfwsub.*.S "$src"/*-vfwmul.*.S \
                       "$src"/*-vfwmacc.*.S "$src"/*-vfwnmacc.*.S "$src"/*-vfwmsac.*.S "$src"/*-vfwnmsac.*.S "$dst/"
                fi
                if [[ ! -e $selected/env ]]; then ln -s /act4/tests/env "$selected/env"; fi
                act_args+=(--enable-experimental-extensions --test-dir "$selected")
            elif [[ $3 == rv64vregmoveprobe ]]; then
                mise exec -- uv run testgen testplans -o /work/vregmove-source --jobs "$1" --extensions "$suites"
                selected=/work/vregmove-selected
                mkdir -p "$selected"
                ln -s /act4/tests/env "$selected/env"
                shopt -s nullglob
                for suite in ${suites//,/ }; do
                    src=/work/vregmove-source/rv64i/$suite
                    dst=$selected/rv64i/$suite
                    mkdir -p "$dst"
                    case $suite in
                        Vf*) cp "$src"/*-vfmv.f.s-*.S "$src"/*-vfmv.s.f-*.S "$dst/" ;;
                        Vx*) cp "$src"/*-vmv[1248]r.v-*.S "$dst/" ;;
                    esac
                done
                act_args+=(--enable-experimental-extensions --test-dir "$selected")
            elif [[ $3 == rv64vopsprobe ]]; then
                mise exec -- uv run testgen testplans -o /work/vops-source --jobs "$1" --extensions "$suites"
                selected=/work/vops-selected
                mkdir -p "$selected"
                ln -s /act4/tests/env "$selected/env"
                shopt -s nullglob
                for suite in ${suites//,/ }; do
                    src=/work/vops-source/rv64i/$suite
                    dst=$selected/rv64i/$suite
                    mkdir -p "$dst"
                    case $suite in
                        Vf16)
                            # Only the mixed-width operations with FP32 and an
                            # i16/u16 operand. Native FP16 requires Zvfh.
                            cp "$src"/*-vfwcvt.f.x*.S "$src"/*-vfncvt.x*.S "$src"/*-vfncvt.rtz.x*.S "$dst/"
                            ;;
                        Vf32|Vf64)
                            cp "$src"/*-vmf*.S "$src"/*-vfred*.S "$src"/*-vfwred*.S \
                               "$src"/*-vfcvt*.S "$src"/*-vfwcvt*.S "$src"/*-vfncvt*.S \
                               "$src"/*-vfmerge*.S "$src"/*-vfslide1*.S "$src"/*-vfmv.v.f-*.S "$dst/"
                            ;;
                        Vx*)
                            cp "$src"/*-vrgather*.S "$src"/*-vcompress*.S "$src"/*-viota*.S \
                               "$src"/*-vmerge*.S "$src"/*-vslide1*.S \
                               "$src"/*-vadc.*.S "$src"/*-vmadc.*.S "$src"/*-vsbc.*.S "$src"/*-vmsbc.*.S \
                               "$src"/*-vmsbf.m-*.S "$src"/*-vmsif.m-*.S "$src"/*-vmsof.m-*.S "$dst/"
                            ;;
                    esac
                done
                act_args+=(--enable-experimental-extensions --test-dir "$selected")
            else
                make tests WORKDIR=/work/generated JOBS="$1" "${make_args[@]}"
                if [[ $3 == rv64zvbbprobe || $3 == rv64zvfhminprobe ]]; then act_args+=(--enable-experimental-extensions); fi
            fi
            mise exec -- uv run act /cfg/test_config.yaml --workdir /work/generated \
                --jobs "$1" --extensions "$suites" --keep-going "${act_args[@]}"
        ' act4 "$jobs" "$suites" "$profile" 2>&1 | tee "$out/generate.log" || generation_status=$?
else
    echo "Reusing verified ACT4 ELFs from $replay"
fi

# The complete audit profiles must select every generated RV64 case.
# A successful ACT4 build alone can hide cases filtered out by its config.
if [[ -z $replay && $generation_status == 0 ]]; then
    case "$profile" in
        rv64vfullaudit) audit_source=vector-source; audit_tree=rv64i ;;
        rv64sha113audit) audit_source=sha113-source; audit_tree=priv ;;
        rv64discoverycore) audit_source=discovery-core-source; audit_tree=rv64i ;;
        rv64discoveryfpatomic) audit_source=discovery-fpatomic-source; audit_tree=rv64i ;;
        rv64discoverypriv) audit_source=discovery-priv-source; audit_tree=priv ;;
        rv64discoveryscalar) audit_source=discovery-scalar-source; audit_tree=rv64i ;;
        rv64discoverysupervisor) audit_source=discovery-supervisor-source; audit_tree=priv ;;
        *) audit_source= ;;
    esac
    if [[ -n $audit_source ]]; then
        (cd "$out/$audit_source" &&
            find "$audit_tree" -type f -name '*.S' | sed 's/\.S$//' | LC_ALL=C sort) > "$out/generated-cases"
        (cd "$out/generated/mints-rv64/elfs" &&
            find "$audit_tree" -type f -name '*.elf' | sed 's/\.elf$//' | LC_ALL=C sort) > "$out/selected-cases"
        if [[ $profile == rv64discoverypriv || $profile == rv64discoveryscalar || $profile == rv64discoverysupervisor ]]; then
            if ! python3 tools/act4/audit_discovery_selection.py "$out" "$out/$audit_source" --suites "$suites"; then
                echo "$profile did not select exactly the applicable generated cases." >&2
                generation_status=1
            fi
        elif [[ ! -s $out/generated-cases ]] || ! diff -u "$out/generated-cases" "$out/selected-cases"; then
            echo "$profile did not select exactly the generated RV64 cases." >&2
            generation_status=1
        fi
    fi
fi

printf '%s\n' "$generation_status" > "$out/generation-exit"
printf '%s\n' "$timeout" > "$out/test-timeout"
simulation_status=0
docker run --rm --init -e ACT4_OUT="$relative" -e ACT4_PROFILE="$profile" -e ACT4_JOBS="$jobs" -e TEST_TIMEOUT="$timeout" \
    -e ACT4_SIM="$sim_override" \
    -e CACHE_BLOCK_BYTES="$cache_block_bytes" -e ACT4_EXT_IRQ="$external_irq" -e ACT4_SVPBMT="$svpbmt" -e ACT4_SSCOFPMF="$sscofpmf" -e ACT4_ZICCLSM="$zicclsm" -v "$repo:/repo" -w /repo "$simulator" bash tools/act4/run-elfs.sh || simulation_status=$?
printf '%s\n' "$simulation_status" > "$out/simulation-exit"
echo "ACT4 generation exit=$generation_status, MiNTs simulation exit=$simulation_status"
if [[ -f "$out/results/result.txt" && $generation_status == 0 && $profile != rv64imac ]]; then
    python3 tools/act4/compare.py report "$out" | tee "$out/report.txt"
fi
(( generation_status == 0 && simulation_status == 0 ))
