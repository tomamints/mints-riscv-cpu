#!/usr/bin/env python3
"""Estimate demand-load tag hits for LRU caches using one bare-metal trace.

The model does not include speculative accesses, pending fills, write buffers,
or cycle timing. Stores do not allocate. Data in cache is not modeled.
"""
import argparse
from collections import OrderedDict
import json
from pathlib import Path

RAM_BEGIN, CACHEABLE_LIMIT = 0x80000000, 0x81000000


def resident_load(addresses, capacity, block, ways):
    sets = [OrderedDict() for _ in range(capacity // (block * ways))]
    hits = total = 0
    for address, timed in addresses:
        line = address // block
        entries = sets[line % len(sets)]
        hit = line in entries
        if hit:
            entries.move_to_end(line)
        else:
            if len(entries) == ways:
                entries.popitem(last=False)
            entries[line] = None
        if timed:
            hits += hit
            total += 1
    return {"hits": hits, "loads": total, "hit_rate": hits / total if total else None}


def load_stream(run, name):
    marks = {}
    for line in (run / f"{name}.symbols").read_text().splitlines():
        fields = line.split()
        if len(fields) == 3 and fields[2] in ("bench_start", "bench_end"):
            marks[int(fields[0], 16)] = fields[2]
    if set(marks.values()) != {"bench_start", "bench_end"}:
        raise ValueError(f"{name}: missing interval markers")
    addresses = []
    started = ended = success = False
    trace = run / "b32-l128" / f"{name}.d0.1.trace"
    with trace.open() as rows:
        for line in rows:
            if line.strip() == "test success!":
                success = True
            if not line.startswith("[RETIRE] "):
                continue
            data = dict(item.split("=", 1) for item in line.split()[1:])
            marker = marks.get(int(data["pc"], 16))
            if marker == "bench_start" and not started:
                started = True
            elif marker == "bench_end" and started and not ended:
                ended = True
            elif marker:
                raise ValueError(f"{trace}: repeated or misordered interval marker")
            if ended or data["mem_valid"] != "1" or data["mem_write"] != "0":
                continue
            address = int(data["mem_addr"], 16)
            if RAM_BEGIN <= address < CACHEABLE_LIMIT:
                if (address % 32) + int(data["mem_mask"], 16).bit_count() > 32:
                    raise ValueError(f"{trace}: load crosses a cache block")
                addresses.append((address, started))
    if not (started and ended and success):
        raise ValueError(f"{trace}: missing markers or success")
    return addresses


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path, help="cache benchmark run containing b32-l128")
    args = parser.parse_args()
    matrix = {}
    try:
        for name in ("median", "multiply", "vvadd"):
            addresses = load_stream(args.run, name)
            matrix[name] = {
                f"{size}KiB-{block}B-{ways}way": resident_load(addresses, size * 1024, block, ways)
                for size in (1, 2, 4, 8, 16)
                for block in (32, 64)
                for ways in (1, 2, 4)
            }
    except (OSError, ValueError, KeyError) as error:
        parser.exit(2, f"Cache way model error: {error}\n")
    print(json.dumps(matrix, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
