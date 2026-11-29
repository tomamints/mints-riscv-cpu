#!/usr/bin/env bash
# Generate RV64 ACT4 tests with Sail and run the self-checking ELFs in Verilator.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=$PWD
revision=${ACT4_REVISION:-98a1ec7b0ae0373e25b015cb0f4bf8b0dd5f9924}
simulator=${VERILATOR_IMAGE:-mints-linux-verilator:5.046}
jobs=${JOBS:-4}
timeout=${TEST_TIMEOUT:-10}

replay=
if [[ $# -eq 2 && $1 == --replay ]]; then
    replay=$(cd "$2" && pwd)
elif [[ $# -gt 1 || ${1:-} == --replay ]]; then
    echo "Usage: $0 [path-to-act4-checkout] | --replay ACT4_RUN_DIR" >&2
    exit 2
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
external_irq=${ACT4_EXT_IRQ:-0}
if [[ -n $replay ]]; then
    fixture_external_irq=0
    if [[ -f "$replay/external-irq" ]]; then
        fixture_external_irq=$(cat "$replay/external-irq")
    fi
    if [[ -n ${ACT4_EXT_IRQ:-} && $external_irq != "$fixture_external_irq" ]]; then
        echo "ACT4_EXT_IRQ=$external_irq disagrees with the fixture value $fixture_external_irq" >&2
        exit 2
    fi
    external_irq=$fixture_external_irq
fi
case "$external_irq" in
    0|1) ;;
    *) echo "ACT4_EXT_IRQ must be 0 or 1" >&2; exit 2 ;;
esac

svpbmt=${ACT4_SVPBMT:-0}
if [[ -n $replay ]]; then
    fixture_svpbmt=0
    if [[ -f "$replay/svpbmt" ]]; then
        fixture_svpbmt=$(cat "$replay/svpbmt")
    fi
    if [[ -n ${ACT4_SVPBMT:-} && $svpbmt != "$fixture_svpbmt" ]]; then
        echo "ACT4_SVPBMT=$svpbmt disagrees with the fixture value $fixture_svpbmt" >&2
        exit 2
    fi
    svpbmt=$fixture_svpbmt
fi
case "$svpbmt" in
    0|1) ;;
    *) echo "ACT4_SVPBMT must be 0 or 1" >&2; exit 2 ;;
esac

default_cache_block_bytes=32
case "$profile" in
    rv64scalar|rv64rva23dev|rv64rva23scalar) default_cache_block_bytes=64 ;;
esac
cache_block_bytes=${CACHE_BLOCK_BYTES:-$default_cache_block_bytes}
if [[ -n $replay && -z ${CACHE_BLOCK_BYTES:-} && -f "$replay/cache-block-bytes" ]]; then
    cache_block_bytes=$(cat "$replay/cache-block-bytes")
fi
case "$cache_block_bytes" in
    32|64) ;;
    *) echo "CACHE_BLOCK_BYTES must be 32 or 64" >&2; exit 2 ;;
esac
case "$profile" in
    rv64imac) default_suites=all ;;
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
    *) echo "ACT4_PROFILE must be rv64imac, rv64gc, rv64b, rv64zfhmin, rv64zfa, rv64mop, rv64scalar, rv64rva23dev, or rv64rva23scalar" >&2; exit 2 ;;
esac
if [[ $svpbmt == 1 && $default_suites != all ]]; then default_suites+=,Svpbmt; fi
mkdir -p build/act4
out=$(mktemp -d "$repo/build/act4/run.XXXXXX")
relative=${out#"$repo"/}
echo "ACT4 output $out"
printf '%s\n' "$profile" > "$out/profile"
printf '%s\n' "$external_irq" > "$out/external-irq"
printf '%s\n' "$svpbmt" > "$out/svpbmt"
printf '%s\n' "$cache_block_bytes" > "$out/cache-block-bytes"
git rev-parse HEAD > "$out/mints-revision"
git status --short --untracked-files=normal > "$out/mints-status"
docker image inspect "$simulator" --format '{{.Id}}' > "$out/simulator-image"
if [[ -n $replay ]]; then
    python3 tools/act4/compare.py stage "$replay" "$out"
elif [[ $# -eq 1 ]]; then
    source=$(cd "$1" && pwd)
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
            make tests WORKDIR=/work/generated JOBS="$1" "${make_args[@]}"
            mise exec -- uv run act /cfg/test_config.yaml --workdir /work/generated \
                --jobs "$1" --extensions "$suites" --keep-going
        ' act4 "$jobs" "${ACT4_SUITES:-$default_suites}" 2>&1 | tee "$out/generate.log" || generation_status=$?
else
    echo "Reusing verified ACT4 ELFs from $replay"
fi

printf '%s\n' "$generation_status" > "$out/generation-exit"
printf '%s\n' "$timeout" > "$out/test-timeout"
simulation_status=0
docker run --rm --init -e ACT4_OUT="$relative" -e ACT4_PROFILE="$profile" -e ACT4_JOBS="$jobs" -e TEST_TIMEOUT="$timeout" \
    -e CACHE_BLOCK_BYTES="$cache_block_bytes" -e ACT4_EXT_IRQ="$external_irq" -e ACT4_SVPBMT="$svpbmt" -v "$repo:/repo" -w /repo "$simulator" bash tools/act4/run-elfs.sh || simulation_status=$?
printf '%s\n' "$simulation_status" > "$out/simulation-exit"
echo "ACT4 generation exit=$generation_status, MiNTs simulation exit=$simulation_status"
if [[ -f "$out/results/result.txt" && $generation_status == 0 && $profile != rv64imac ]]; then
    python3 tools/act4/compare.py report "$out" | tee "$out/report.txt"
fi
(( generation_status == 0 && simulation_status == 0 ))
