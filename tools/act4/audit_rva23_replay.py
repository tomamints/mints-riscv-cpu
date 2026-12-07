"""Check one pinned ACT4 replay and record, without overwriting, a WFI disposition."""

import argparse
from collections import Counter
from itertools import product
import json
from pathlib import Path
import re

from run_rva23_certificate import classify, file_hash, reconcile, selected_counts


PINNED_ACT = "8885b81f0ec407feed6e17ec17da5f8728429357"
WFI_CASE = "priv/InterruptsS/InterruptsS_wfi_timeout_VS-00.elf"
WFI_ELF = "7350ca8dbce78f9372ce0b43da6aa61ca1efdbb70780b0a32e2fffb32041a0df"
WFI_TRACKER = "https://github.com/riscv/riscv-arch-test/issues/2511"


def expect(condition, message):
    if not condition:
        raise ValueError(message)


def verify_wfi_matrix(directory):
    expected = {f"vu-{vu}-tw-{tw}-vtw-{vtw}" for vu, tw, vtw in product(range(2), repeat=3)}
    observed = {}
    for log in directory.glob("*.elf.bin.hex.txt"):
        mode = re.search(r"(vu-\d-tw-\d-vtw-\d)\.elf\.bin\.hex\.txt$", log.name)
        expect(mode is not None, f"Unknown WFI fixture log: {log.name}")
        name = mode[1]
        expect(name in expected and name not in observed, f"Unexpected or duplicate WFI case {name}")
        lines = log.read_text().splitlines()
        expect(lines.count("test success!") == 1 and "test failed!" not in lines,
               f"WFI fixture did not complete successfully: {name}")
        observed[name] = file_hash(log)
    expect(observed.keys() == expected, "Incomplete guest WFI controls matrix")
    return observed


def verify_wfi_disposition(case, console, direct):
    expect(case["case"] == WFI_CASE and case["sha256"] == WFI_ELF and case["status"] == "fail",
           "The raw failure is not the pinned WFI case")
    expect(type(case.get("returncode")) is int and case["returncode"] != 0,
           "The raw WFI record does not show a failed run")
    verdict, _ = classify(console, Path(WFI_CASE).with_suffix(".S").name, case["returncode"])
    expect(verdict == "fail", "The WFI UART verdict does not agree with the raw record")
    text = console.read_text()
    expect("Mismatch in trap signature!" in text and "RVCP: Trap handler mode: S-mode" in text,
           "WFI failure did not show the expected supervisor trap signature difference")

    def field(name, pattern=r"0x([0-9a-fA-F]+)"):
        found = re.findall(rf"^RVCP: {name}:\s+{pattern}\s*$", text, flags=re.MULTILINE)
        expect(len(found) == 1, f"Missing or ambiguous WFI diagnostic field {name}")
        return int(found[0], 16)

    expect(field("Expected value") == 0xDEADBEEFDEADBEEF and
           field("XCAUSE") == 22 and field("XTVAL") == 0x10500073,
           "WFI diagnosis does not match the known no-trap versus virtual-instruction difference")
    matrix = verify_wfi_matrix(direct)
    return {"case": WFI_CASE, "raw_status": "fail", "local_disposition": "allowed-architectural-outcome",
            "upstream_disposition": "not-a-waiver", "tracker": WFI_TRACKER,
            "elf_sha256": WFI_ELF, "raw_uart_sha256": file_hash(console),
            "directed_irq_matrix": matrix}


def audit(generation, run, simulator, rom, reference_config, direct, revision):
    expect(revision == PINNED_ACT, "This audit is only for the pinned ACT4 configuration")
    identity = {"simulator": file_hash(simulator), "bootrom": file_hash(rom)}
    expect(identity == json.loads((run / "identity.json").read_text()),
           "ACT4 simulator or boot ROM identity changed")
    selected = selected_counts(generation / "test_list.md")
    rows = [json.loads(line) for line in (run / "cases.jsonl").read_text().splitlines()]
    summary = reconcile(selected, rows)
    expect(summary == json.loads((run / "summary.json").read_text()), "Raw ACT4 totals do not reconcile")
    expect(len(selected) == 82 and summary["total"].get("selected") == 3224,
           "Unexpected pinned ACT4 selection")
    root = generation / "elfs"
    actual = {p.relative_to(root).as_posix(): file_hash(p) for p in sorted(root.rglob("*.elf"))
              if not p.name.endswith(".sig.elf")}
    expect(actual == {row["case"]: row["sha256"] for row in rows} and len(actual) == 3224,
           "Pinned ACT4 inventory is missing or an ELF hash changed")
    raw = Counter(row["status"] for row in rows)
    expect(raw in ({"pass": 3224}, {"pass": 3223, "fail": 1}),
           "Unexpected failed, incomplete, or unconfirmed ACT4 cases")
    wfi = None
    if raw.get("fail"):
        config = json.loads(reference_config.read_text())
        expect(config["platform"]["wfi_is_nop"] is True, "Pinned Sail WFI mode changed")
        row = next(row for row in rows if row["status"] == "fail")
        wfi = verify_wfi_disposition(row, run / "uart" / Path(row["case"]).with_suffix(".log"), direct)
    return {"act4_revision": revision, "identity": identity, "raw": dict(raw),
            "selected": len(rows), "not_run": 3224 - len(rows), "wfi_local_disposition": wfi,
            "reference_sha256": file_hash(reference_config), "certificate": False}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("generation", "run", "simulator", "rom", "sail_config", "wfi_irq_logs"):
        p.add_argument(name, type=Path)
    p.add_argument("--act-revision", required=True)
    a = p.parse_args()
    try:
        result = audit(a.generation, a.run, a.simulator, a.rom, a.sail_config, a.wfi_irq_logs,
                       a.act_revision)
    except (OSError, ValueError, KeyError) as exc:
        p.exit(1, f"ACT4 replay not accepted: {exc}\n")
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
