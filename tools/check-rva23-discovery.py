#!/usr/bin/env python3
"""Check that the opt-in discovery DT matches recorded simulator capabilities."""
import argparse
from pathlib import Path
import shlex
import subprocess


CPU = "/cpus/cpu@0"
CBO = ("zicbom", "zicboz")
EXPOSED = {"v", "f", "d", "zba", "zbb", "zbs", *CBO}
UNQUALIFIED = {"zkt", "zvkt", "sha", "supm", "rva23u64", "rva23s64"}
CANDIDATE = EXPOSED | {"i", "m", "a", "c", "zicntr", "zicsr", "zifencei"}
NEEDED = (
    "RVA23_DISCOVERY", "RV64GC", "BITMANIP",
    "VECTOR_CFG", "VECTOR_INT", "VECTOR_LDST", "VECTOR_FP",
    "ZICBOM", "ZICBOZ",
)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def parse_isa(value):
    stem, *tail = value.lower().split("_")
    require(stem.startswith("rv64"), "riscv,isa is not an RV64 string")
    return list(stem[4:]) + tail


def read_dtb(dtb):
    def get(*args):
        return subprocess.check_output(["fdtget", *args], text=True).split()

    present = set(get("-p", str(dtb), CPU))

    def get_property(name, prop_type="s"):
        return get("-t", prop_type, str(dtb), CPU, name) if name in present else []

    return {name: get_property(name) for name in ("riscv,isa", "riscv,isa-base", "riscv,isa-extensions")} | {
        f"riscv,{ext[2:]}-block-size": get_property(f"riscv,{ext[2:]}-block-size", "u") for ext in CBO
    }


def check(cfg, properties, expect):
    fields = shlex.split(cfg)
    defines = dict(word[2:].partition("=")[::2] for word in fields if word.startswith("-DSVCPU_"))

    def enabled(feature):
        # The RTL uses `ifdef. A definition with value 0 still enables it.
        return f"SVCPU_EXPERIMENTAL_{feature}" in defines

    require(len(properties["riscv,isa"]) == 1, "missing or malformed riscv,isa")
    isa = parse_isa(properties["riscv,isa"][0])
    extensions = properties["riscv,isa-extensions"]
    require(len(set(isa)) == len(isa) and len(set(extensions)) == len(extensions),
            "duplicate extensions in the DT")
    advertised = set(isa) | set(extensions)
    require(not advertised & UNQUALIFIED, "unqualified profile or extensions were advertised")
    require(enabled("RVA23_DISCOVERY") == expect, "discovery flag does not match the requested configuration")
    if expect:
        require("PLATFORM_PROFILE=legacy" in fields and "RAM_BACKEND=sim" in fields,
                "the discovery candidate needs the simulation RAM platform")
        require(all(enabled(feature) for feature in NEEDED),
                "missing architectural build flags: " + ", ".join(f for f in NEEDED if not enabled(f)))
        require(properties["riscv,isa-base"] == ["rv64i"], "candidate DT lacks rv64i base")
        require(set(isa) == set(extensions) == CANDIDATE,
                "candidate DT extension lists differ from the tested subset")
        require(defines.get("SVCPU_CACHE_BLOCK_BYTES") == "64", "candidate RTL needs 64-byte blocks")
        for ext in CBO:
            prop = f"riscv,{ext[2:]}-block-size"
            require(properties[prop] == ["64"], f"{prop} does not match the RTL's 64-byte block")
    else:
        require(not (advertised & (EXPOSED | {"b", "h"})), "experimental features were advertised by the baseline DT")
        require(not any(properties[f"riscv,{ext[2:]}-block-size"] for ext in CBO),
                "baseline DT contains experimental CBO sizes")
        require(not any(enabled(feature) for feature in NEEDED),
                "baseline simulator contains experimental units")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sim_cfg", type=Path)
    parser.add_argument("dtb", type=Path)
    parser.add_argument("--expect", choices=("0", "1"), required=True)
    args = parser.parse_args()
    try:
        check(args.sim_cfg.read_text(), read_dtb(args.dtb), args.expect == "1")
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Discovery DT mismatch: {error}\n")
    cfg = "candidate V+B+CBO/64B" if args.expect == "1" else "baseline"
    print(f"DISCOVERY-DTB-PASS {cfg}")


if __name__ == "__main__":
    main()
