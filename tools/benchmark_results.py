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


def cache_sample(trace, symbols, *, block, lines):
    measure = sample(trace, symbols)
    expected = {"PERF-ICACHE", "PERF-DCACHE", "PERF-DCACHE-MIX",
                "PERF-ICACHE-STALL", "PERF-DCACHE-MEMWAIT", "PERF-MEMARB-STALL"}
    counters = {tag: {} for tag in expected}
    with trace.open() as rows:
        for row in rows:
            if not (match := re.match(r"\[([A-Z-]+)\] (.*)", row)) or match[1] not in expected:
                continue
            for key, value in re.findall(r"(\w+)=(\d+)", match[2]):
                record = counters[match[1]]
                if key in record:
                    raise ValueError(f"Duplicate {match[1]} counter {key} in {trace}")
                record[key] = int(value)
    i, d = (counters[tag] for tag in ("PERF-ICACHE", "PERF-DCACHE"))
    for data in (i, d):
        if (data["line_bytes"], data["lines"]) != (block, lines):
            raise ValueError(f"Unexpected cache geometry in {trace}")
    mix = counters["PERF-DCACHE-MIX"]
    wait = counters["PERF-DCACHE-MEMWAIT"]
    arb = counters["PERF-MEMARB-STALL"]
    measure.update(
        icache_hit_rate=(i["hit"] + i["fill_hit"]) / i["cacheable"] if i["cacheable"] else 0.0,
        dcache_load_hit_rate=mix["load_hit"] / (mix["load_hit"] + mix["load_miss"])
        if mix["load_hit"] + mix["load_miss"] else 0.0,
        icache_mem_requests=i["mem_req"],
        dcache_mem_requests=d["mem_req"],
        icache_demand_wait=counters["PERF-ICACHE-STALL"]["demand_miss"],
        dcache_fill_request_wait=wait["fill_req"],
        dcache_fill_response_wait=wait["fill_rsp"],
        data_high_arb_wait=arb["d_high_wait"],
    )
    return measure


def cache_plan(capacities, delays):
    def parse(values, limit):
        fields = values.split(",")
        if any(not field.isdecimal() or len(field) > 4 for field in fields):
            raise ValueError("Cache plan values must be comma-separated decimal integers")
        numbers = list(map(int, fields))
        if len(numbers) != len(set(numbers)) or any(n > limit for n in numbers):
            raise ValueError("Duplicate or out-of-range cache plan value")
        return sorted(numbers)

    sizes = parse(capacities, 64)
    if any(size < 1 or size & (size - 1) for size in sizes):
        raise ValueError("Cache capacities in KiB must be positive powers of two")
    delay_cycles = parse(delays, 128)
    return [(block, size * 1024 // block, delay_cycles)
            for size in sizes for block in (32, 64)]


def cache_block_matrix(run):
    plan = run / "cache-plan.tsv"
    if not plan.exists():  # Existing cache-block fixture.
        return [(32, 128, [0, 12]), (64, 128, [0, 12]), (64, 64, [0, 12])]
    matrix = []
    for row in plan.read_text().splitlines():
        block, lines, delays = row.split()
        matrix.append((int(block), int(lines), [int(d) for d in delays.split(",")]))
    if not matrix or len({(b, l) for b, l, _ in matrix}) != len(matrix):
        raise ValueError(f"Empty or duplicate cache plan in {run}")
    return matrix


def summarize_cache_blocks(run):
    result = {"cases": {}, "cpi_window": "bench_start to bench_end",
              "cache_counter_window": "reset to test completion", "repetitions": 2}
    if {p.stem for p in run.glob("*.elf")} != {"median", "multiply", "vvadd"}:
        raise ValueError(f"Missing or unexpected benchmarks in {run}")
    matrix = cache_block_matrix(run)
    result["geometry"] = [{"block_bytes": b, "lines": l, "capacity_bytes": b * l,
                           "extra_response_cycles": delays} for b, l, delays in matrix]
    print("workload geometry added_delay instructions cycles CPI I_hit% D_load_hit% I_wait D_fill_rsp_wait")
    for name in ("median", "multiply", "vvadd"):
        elf = run / f"{name}.elf"
        result["cases"][name] = {"elf_sha256": sha256(elf.read_bytes()).hexdigest(), "runs": {}}
        instructions = set()
        for block, lines, delays in matrix:
            for delay in delays:
                profile = f"b{block}-l{lines}"
                traces = [run / profile / f"{name}.d{delay}.{i}.trace" for i in (1, 2)]
                first, second = [cache_sample(p, elf.with_suffix(".symbols"), block=block, lines=lines)
                                 for p in traces]
                if first != second:
                    raise ValueError(f"Non-reproducible measurements: {name}, {profile}, delay {delay}")
                instructions.add(first["instructions"])
                result["cases"][name]["runs"][f"{profile}-d{delay}"] = first
                print(f"{name:8} {profile:9} {delay:2} {first['instructions']:6} {first['cycles']:7}"
                      f" {first['cpi']:6.3f} {first['icache_hit_rate'] * 100:7.2f}"
                      f" {first['dcache_load_hit_rate'] * 100:7.2f} {first['icache_demand_wait']:6}"
                      f" {first['dcache_fill_response_wait']:7}")
        if len(instructions) != 1:
            raise ValueError(f"Retired benchmark instruction count changed: {name}")
    (run / "cache-block.json").write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")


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
    cache = commands.add_parser("cache-block")
    cache.add_argument("run", type=Path)
    plan = commands.add_parser("cache-plan")
    plan.add_argument("capacities_kib")
    plan.add_argument("extra_response_cycles")
    diff = commands.add_parser("compare")
    diff.add_argument("baseline", type=Path)
    diff.add_argument("candidate", type=Path)
    args = parser.parse_args()
    try:
        if args.action == "summarize":
            summarize(args.run)
        elif args.action == "cache-block":
            summarize_cache_blocks(args.run)
        elif args.action == "cache-plan":
            for block, lines, delays in cache_plan(args.capacities_kib, args.extra_response_cycles):
                print(block, lines, ",".join(map(str, delays)), sep="\t")
        else:
            compare(args.baseline, args.candidate)
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"Benchmark error: {error}\n")
