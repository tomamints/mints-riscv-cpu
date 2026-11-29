#!/usr/bin/env python3
"""Verify the accepted instruction-bus beats in the directed Svpbmt test."""

import argparse
from collections import Counter
from pathlib import Path
import re
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nm", default="riscv64-unknown-elf-nm")
    parser.add_argument("elf", type=Path)
    parser.add_argument("results", type=Path)
    args = parser.parse_args()
    symbols = subprocess.check_output([args.nm, str(args.elf)], text=True)
    payload = int(re.search(r"^([0-9a-f]+)\s+\w\s+svpbmt_fetch_payload$", symbols, re.M)[1], 16)
    assert payload % 8 == 6, "test instruction no longer crosses the fetch beat"
    logs = list(args.results.glob("*svpbmt.elf.bin.hex.txt"))
    assert len(logs) == 1, f"expected exactly one simulator log, got {logs}"
    transfers = [
        (int(kind), int(addr, 16))
        for kind, addr in re.findall(r"\[SVPBMT-IF\] type=(\d+) beat=([0-9a-f]+)", logs[0].read_text())
    ]
    beat = payload & ~7
    io_beats = [addr for kind, addr in transfers if kind == 2]
    assert io_beats == [beat, beat + 8] * 2, f"I/O fetch did not issue exactly the two required beats per call: {io_beats}"
    nc_beats = Counter(addr for kind, addr in transfers if kind == 1)
    assert nc_beats[beat] == nc_beats[beat + 8] == 2, f"NC fetch did not bypass a hot cache on both calls: {nc_beats}"
    print("SVPBMT_FETCH_PASS: NC bypass on both calls; each I/O call issued only the two needed beats")


if __name__ == "__main__":
    main()
