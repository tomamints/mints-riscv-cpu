#!/usr/bin/env python3
"""Check the effective attributes on accepted guest fetch and data requests."""

import argparse
from collections import Counter
from pathlib import Path
import re
import subprocess


def symbols(nm, elf):
    output = subprocess.check_output([nm, str(elf)], text=True)
    return {
        name: int(address, 16)
        for address, name in re.findall(r"^([0-9a-f]+)\s+\w\s+(\w+)$", output, re.M)
    }


def check_case(args, name, code_type, data_types):
    sym = symbols(args.nm, args.elf_dir / f"{name}.elf")
    code, data = sym["guest_code"], sym["guest_data"]
    logs = list(args.results.glob(f"*_{args.elf_dir.name}_{name}.elf.bin.hex.txt"))
    assert len(logs) == 1, f"{name}: expected one simulation log, got {logs}"
    log = logs[0].read_text()
    fetch = [
        (int(kind), int(pa, 16))
        for kind, pa in re.findall(r"\[SVPBMT-IF\] type=(\d+) beat=([0-9a-f]+)", log)
    ]
    assert all(
        (code_type, code + offset) in fetch for offset in (0, 8, 16)
    ), (name, "missing uncached instruction beats", fetch)
    assert all(kind == code_type for kind, pa in fetch if code <= pa < code + 4096)

    accepted = [
        (int(kind), int(pa, 16), int(write), int(ptw))
        for kind, pa, write, ptw in re.findall(
            r"\[SVPBMT-D\] type=(\d+) beat=([0-9a-f]+) write=(\d+) ptw=(\d+)", log
        )
    ]
    observed = [(kind, pa, write) for kind, pa, write, ptw in accepted if not ptw]
    expected = [
        (kind, data + offset, write)
        for kind in data_types
        for write in (0, 1)
        for offset in (0, 8)
    ]
    assert observed == expected, (name, "explicit loads and stores", observed, expected)

    if name == "override":
        # The walk reads the VS root and leaf using G-stage attributes,
        # which need not match the attribute of the ultimate guest access.
        assert (1, sym["vs_root"] + 8, 0, 1) in accepted
        assert (2, sym["vs_leaf"] + 8, 0, 1) in accepted
        fetch_ptw = [
            (int(kind), int(pa, 16))
            for kind, pa in re.findall(r"\[SVPBMT-IF-PTW\] type=(\d+) beat=([0-9a-f]+)", log)
        ]
        assert (1, sym["vs_root"] + 8) in fetch_ptw
        assert (2, sym["vs_leaf"]) in fetch_ptw

    if args.guest_tlb and name != "vs_only":
        hits = Counter(
            (port, int(kind), int(pa, 16))
            for port, kind, pa in re.findall(
                r"\[SVPBMT-GTLB\] port=(\w+) type=(\d+) pa=([0-9a-f]+)", log
            )
        )
        assert hits["ITLB", code_type, code + 8] >= (2 if name == "retag" else 1), (name, hits)
        for kind in data_types:
            # Both the second load and the second store must hit.
            assert hits["DTLB", kind, data + 8] >= 2, (name, hits)
    print(f"{name}: accepted PBMT transactions checked")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nm", default="riscv64-unknown-elf-nm")
    parser.add_argument("--guest-tlb", type=int, choices=(0, 1), required=True)
    parser.add_argument("elf_dir", type=Path)
    parser.add_argument("results", type=Path)
    args = parser.parse_args()
    for name, code_type, data_types in (
        ("inherit", 1, (1,)),
        ("override", 2, (1,)),
        ("vs_only", 1, (1,)),
        ("g_only", 1, (1,)),
        ("retag", 1, (1, 2)),
        ("vs_retag", 1, (1, 2)),
    ):
        check_case(args, name, code_type, data_types)
    print("GUEST_SVPBMT_BUS_PASS")


if __name__ == "__main__":
    main()
