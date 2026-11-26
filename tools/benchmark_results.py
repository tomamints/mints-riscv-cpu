"""Measure the interval bounded by two retired benchmark marker PCs."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re


def sample(trace, symbols):
    names = {"bench_start", "bench_end"}
    pc = {}
    for line in symbols.read_text().splitlines():
        fields = line.split()
        if len(fields) == 3 and fields[2] in names:
            pc[int(fields[0], 16)] = fields[2]
    if set(pc.values()) != names:
        raise ValueError(f"Missing unique benchmark symbols in {symbols}")
    marks = {}
    success = False
    with trace.open() as lines:
        for line in lines:
            if line.strip() == "test success!":
                success = True
            elif match := re.match(r"\[RETIRE\] cycle=(\d+) order=(\d+) pc=([0-9a-fA-F]+)", line):
                if name := pc.get(int(match[3], 16)):
                    if name in marks:
                        raise ValueError(f"Duplicate marker {name} in {trace}")
                    marks[name] = int(match[1]), int(match[2])
    if not success or set(marks) != names:
        raise ValueError(f"Benchmark did not finish successfully with both markers: {trace}")
    cycles = marks["bench_end"][0] - marks["bench_start"][0]
    instructions = marks["bench_end"][1] - marks["bench_start"][1]
    if cycles <= 0 or instructions <= 0:
        raise ValueError(f"Invalid interval in {trace}")
    return {"cycles": cycles, "instructions": instructions, "cpi": cycles / instructions}


def summarize(run):
    result = {}
    for elf in sorted(run.glob("*.elf")):
        name = elf.stem
        samples = {}
        for profile in ("large", "board-sized"):
            measurements = [sample(run / profile / f"{name}.{i}.trace", elf.with_suffix(".symbols")) for i in (1, 2)]
            if measurements[0] != measurements[1]:
                raise ValueError(f"Non-reproducible measurements: {name}, {profile}: {measurements}")
            samples[profile] = measurements[0]
        result[name] = {"elf_sha256": sha256(elf.read_bytes()).hexdigest(), "profiles": samples}
    if set(result) != {"median", "multiply", "vvadd"}:
        raise ValueError(f"Missing benchmarks in {run}")
    (run / "benchmark.json").write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
    for name, entry in result.items():
        for profile, data in entry["profiles"].items():
            print(f"{name:8} {profile:12} {data['cycles']:8} cycles"
                  f" {data['instructions']:8} instructions CPI {data['cpi']:.3f}")


def compare(baseline, candidate):
    for name in ("benchmark-revisions", "simulator-image", "compiler-flags", "bootrom.hex",
                 "large/sim.cfg", "board-sized/sim.cfg"):
        if (baseline / name).read_bytes() != (candidate / name).read_bytes():
            raise ValueError(f"Benchmark input or simulator configuration changed: {name}")
    old, new = (json.loads((run / "benchmark.json").read_text()) for run in (baseline, candidate))
    if not old or old.keys() != new.keys():
        raise ValueError("Benchmark list changed or empty")
    for name in sorted(old):
        if old[name]["elf_sha256"] != new[name]["elf_sha256"]:
            raise ValueError(f"Benchmark ELF changed: {name}")
    for name in sorted(old):
        for profile in ("large", "board-sized"):
            a, b = (result[name]["profiles"][profile] for result in (old, new))
            change = 100 * (b["cycles"] - a["cycles"]) / a["cycles"]
            print(f"{name:8} {profile:12} cycles {a['cycles']:8} -> {b['cycles']:<8} ({change:+.2f}%)"
                  f" CPI {a['cpi']:.3f} -> {b['cpi']:.3f}"
                  f" instructions {a['instructions']} -> {b['instructions']}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    summary = commands.add_parser("summarize")
    summary.add_argument("run", type=Path)
    diff = commands.add_parser("compare")
    diff.add_argument("baseline", type=Path)
    diff.add_argument("candidate", type=Path)
    args = parser.parse_args()
    try:
        if args.action == "summarize":
            summarize(args.run)
        else:
            compare(args.baseline, args.candidate)
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"Benchmark error: {error}\n")
