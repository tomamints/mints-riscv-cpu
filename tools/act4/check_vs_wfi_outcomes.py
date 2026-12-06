#!/usr/bin/env python3
"""Check both Sail outcomes of the separate VS WFI contract (not an ACT vote)."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess


def run():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("elf", type=Path)
    parser.add_argument("reference_config", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--sail", default="sail_riscv_sim")
    parser.add_argument("--nm", default="riscv64-unknown-elf-nm")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=False)

    asm = subprocess.check_output([args.nm, args.elf], text=True)
    found = {}
    for line in asm.splitlines():
        fields = line.split()
        if len(fields) == 3 and fields[2] in ("halt", "tohost"):
            name = fields[2]
            if name in found:
                raise ValueError(f"Repeated ELF symbol {name}")
            found[name] = int(fields[0], 16)
    if set(found) != {"halt", "tohost"}:
        raise ValueError("Expected VS WFI fixture symbols halt and tohost")

    original = args.reference_config.read_bytes()
    wait = json.loads(original)
    if wait["platform"]["wfi_is_nop"] is not True:
        raise ValueError("Expected the ACT reference config to select WFI-as-NOP")
    wait["platform"]["wfi_is_nop"] = False
    wait_config = args.output / "sail-diagnostic-wait.json"
    wait_config.write_text(json.dumps(wait, indent=2) + "\n")

    identity = {
        "elf_sha256": sha256(args.elf.read_bytes()).hexdigest(),
        "reference_config_sha256": sha256(original).hexdigest(),
        "sail_version": subprocess.check_output([args.sail, "--version"], text=True).strip(),
    }
    counts = {}
    mailbox = re.compile(rf"^mem\[W,0x{found['tohost']:016X}\] <- 0x([a-fA-F0-9]{{8}})$",
                         re.IGNORECASE | re.MULTILINE)
    for name, path, expected in (
        ("completes", args.reference_config, 0),
        ("traps", wait_config, 4),
    ):
        log = args.output / f"{name}.log"
        with log.open("w") as handle:
            subprocess.run(
                [args.sail, "--enable-experimental-extensions", "--config", path,
                 "--inst-limit", "6000", "--stop-at-pc", hex(found["halt"]),
                 "--trace-instr", "--trace-exception", "--trace-mem", args.elf],
                stdout=handle, stderr=subprocess.STDOUT, timeout=30, check=True,
            )
        trace = log.read_text()
        verdicts = [int(x, 16) for x in mailbox.findall(trace)]
        traps = trace.count("trapping from VS to HS to handle virtual-instruction")
        if verdicts != [1] or traps != expected:
            raise ValueError(f"{name}: unexpected verdicts or exception count, see {log}")
        counts[name] = traps
    summary = {**identity, "status": "pass", "virtual_traps_by_policy": counts}
    (args.output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print("VS_WFI_SAIL_OUTCOMES_PASS")


if __name__ == "__main__":
    run()
