#!/usr/bin/env python3
"""Replay directed ELFs on Sail and check their single tohost verdict."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess


def find_symbols(nm_output):
    symbols = {}
    for row in nm_output.splitlines():
        parts = row.split()
        if len(parts) == 3 and parts[2] in {"halt", "tohost"}:
            value, _, name = parts
            if name in symbols:
                raise ValueError(f"duplicate ELF symbol: {name}")
            symbols[name] = int(value, 16)
    if symbols.keys() != {"halt", "tohost"}:
        raise ValueError("fixture must export one halt and one tohost symbol")
    return symbols


def verdicts_at(trace, tohost):
    store = re.compile(rf"^mem\[W,0x{tohost:016x}\] <- 0x([0-9a-f]+)$", re.I | re.M)
    return [int(value, 16) for value in store.findall(trace)]


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("config", type=Path)
    cli.add_argument("output", type=Path)
    cli.add_argument("elfs", type=Path, nargs="+")
    cli.add_argument("--sail", default="sail_riscv_sim")
    cli.add_argument("--nm", default="riscv64-unknown-elf-nm")
    cli.add_argument("--inst-limit", default=4000, type=int)
    args = cli.parse_args()
    if args.inst_limit < 1:
        cli.error("--inst-limit must be positive")
    if len({elf.name for elf in args.elfs}) != len(args.elfs):
        cli.error("fixture ELF filenames must be unique")
    args.output.mkdir(parents=True, exist_ok=False)
    records = {}
    for elf in args.elfs:
        syms = find_symbols(subprocess.check_output([args.nm, elf], text=True))
        log = args.output / (elf.name + ".log")
        with log.open("w") as out:
            result = subprocess.run(
                [args.sail, "--config", args.config, "--inst-limit", str(args.inst_limit),
                 "--stop-at-pc", hex(syms["halt"]), "--trace-mem", elf],
                stdout=out, stderr=subprocess.STDOUT, timeout=30,
            )
        verdicts = verdicts_at(log.read_text(), syms["tohost"])
        if result.returncode or verdicts != [1]:
            raise SystemExit(f"{elf}: Sail exit {result.returncode}, tohost writes {verdicts}; see {log}")
        records[elf.name] = {"sha256": sha256(elf.read_bytes()).hexdigest(), "tohost": 1}
        print(f"{elf.name} PASS")
    summary = {"sail_version": subprocess.check_output([args.sail, "--version"], text=True).strip(),
               "config_sha256": sha256(args.config.read_bytes()).hexdigest(), "cases": records}
    (args.output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")


if __name__ == "__main__":
    main()
