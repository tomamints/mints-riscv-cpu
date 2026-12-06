"""Run the generated RVA23 ACT ELFs and audit the selected denominator."""

import argparse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from run_riscv_tests import get_debug_address  # noqa: E402


SELECTED = re.compile(r"\|\s*([\w.-]+)\s*\|\s*(\d+)\s*\|")
VERDICT = re.compile(r'RVCP-SUMMARY: TEST (PASSED|FAILED|SIGRUN) - Test File "([^"]+)"')
RAM_BASE = 0x80000000
RAM_END = RAM_BASE + 128 * 1024 * 1024


def selected_counts(report):
    counts = {}
    for line in report.read_text().splitlines():
        match = SELECTED.fullmatch(line)
        if match:
            name, count = match.groups()
            if name in counts or int(count) < 1:
                raise ValueError(f"Invalid suite in ACT selection report: {line}")
            counts[name] = int(count)
    if not counts:
        raise ValueError("The ACT selection report has no suite counts")
    return counts


def classify(console, source_name, returncode):
    markers = []
    success = failure = False
    with console.open(encoding="utf-8", errors="replace") as lines:
        for line in lines:
            line = line.strip()
            match = VERDICT.fullmatch(line)
            if match:
                markers.append((match[1], Path(match[2]).name))
            success |= line == "test success!"
            failure |= line == "test failed!"
    if len(markers) != 1 or markers[0][1] != source_name:
        return "unconfirmed", "missing, repeated or unmatched RVCP summary"
    verdict = markers[0][0]
    if verdict == "PASSED" and returncode == 0 and success and not failure:
        return "pass", ""
    if verdict == "FAILED" and not success:
        return "fail", "test reported failure"
    return "unconfirmed", "RVCP summary and simulator termination disagree"


def file_hash(path):
    with path.open("rb") as data:
        return sha256(data.read()).hexdigest()


def execute(elf, root, output, simulator, rom, timeout, objcopy):
    case = elf.relative_to(root)
    console = output / "uart" / case.with_suffix(".log")
    console.parent.mkdir(parents=True, exist_ok=True)
    log = {"case": case.as_posix(), "sha256": file_hash(elf)}
    address = get_debug_address(elf, ".tohost", RAM_BASE)
    if not RAM_BASE <= address < RAM_END:
        return dict(log, status="blocked", detail="no in-range .tohost")
    with tempfile.TemporaryDirectory(prefix="rva23-elf.") as temporary:
        raw = Path(temporary) / "ram.bin"
        hexfile = Path(temporary) / "ram.hex"
        with console.open("wb") as uart:
            try:
                subprocess.run([objcopy, "-O", "binary", elf, raw], check=True,
                               timeout=timeout, stdout=uart, stderr=subprocess.STDOUT)
            except (OSError, subprocess.SubprocessError) as error:
                return dict(log, status="blocked", detail=f"objcopy: {error}")
            if not 0 < raw.stat().st_size <= RAM_END - RAM_BASE:
                return dict(log, status="blocked", detail="binary length is outside simulated RAM capacity")
            with raw.open("rb") as data, hexfile.open("w") as stream:
                while block := data.read(64 * 1024):
                    stream.writelines(block[i:i + 8].ljust(8, b"\0")[::-1].hex() + "\n"
                                      for i in range(0, len(block), 8))
            try:
                result = subprocess.run(
                    [simulator, rom, hexfile, "0"], env=dict(os.environ, DBG_ADDR=str(address)),
                    stdin=subprocess.DEVNULL, stdout=uart, stderr=subprocess.STDOUT, timeout=timeout)
            except subprocess.TimeoutExpired:
                return dict(log, status="timeout", detail=f"{timeout}s wall-time limit")
            except OSError as error:
                return dict(log, status="blocked", detail=f"simulator: {error}")
    status, detail = classify(console, case.with_suffix(".S").name, result.returncode)
    return dict(log, status=status, detail=detail, returncode=result.returncode)


def reconcile(selected, results):
    counts = defaultdict(Counter)
    seen = set()
    for result in results:
        case = result["case"]
        if case in seen:
            raise ValueError(f"Duplicate result: {case}")
        seen.add(case)
        suite = Path(case).parent.name
        if suite not in selected:
            raise ValueError(f"Result outside the selected suites: {case}")
        counts[suite][result["status"]] += 1
    suites = {}
    for suite, expected in sorted(selected.items()):
        statuses = counts[suite]
        missing = expected - statuses.total()
        if missing < 0:
            raise ValueError(f"More results than selected cases in {suite}")
        suites[suite] = dict(statuses, selected=expected, not_run=missing)
    totals = Counter()
    for statuses in suites.values():
        totals.update(statuses)
    return {"total": dict(totals), "suites": suites}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("generation", type=Path, help="ACT output directory for the mints-rv64 DUT")
    parser.add_argument("simulator", type=Path)
    parser.add_argument("rom", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--jobs", type=int, default=6)
    parser.add_argument("--timeout", type=float, default=90)
    parser.add_argument("--objcopy", default="riscv64-unknown-elf-objcopy")
    args = parser.parse_args()
    if args.jobs < 1 or args.timeout <= 0:
        parser.error("Require a positive number of jobs and a finite, positive timeout")
    selected = selected_counts(args.generation / "test_list.md")
    root = args.generation / "elfs"
    elfs = sorted(p for p in root.rglob("*.elf") if not p.name.endswith(".sig.elf"))
    available = Counter(elf.parent.name for elf in elfs)
    if any(available[n] > selected.get(n, 0) for n in available):
        parser.error("ELF inventory exceeds ACT selection report")
    args.output.mkdir(parents=True, exist_ok=False)
    sim, rom = args.simulator.resolve(), args.rom.resolve()
    fixed = {"simulator": file_hash(sim), "bootrom": file_hash(rom)}
    (args.output / "identity.json").write_text(json.dumps(fixed, indent=2) + "\n")
    entries = []
    with (args.output / "cases.jsonl").open("w") as manifest, ThreadPoolExecutor(args.jobs) as pool:
        for row in pool.map(lambda e: execute(e, root, args.output, sim, rom, args.timeout, args.objcopy), elfs):
            entries.append(row)
            manifest.write(json.dumps(row) + "\n")
            manifest.flush()
            print(f'{row["status"].upper()} {row["case"]} {row["detail"]}', flush=True)
    summary = reconcile(selected, entries)
    if fixed != {"simulator": file_hash(sim), "bootrom": file_hash(rom)}:
        raise ValueError("Simulator or boot ROM changed during the run")
    (args.output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    totals = summary["total"]
    print(json.dumps(totals, sort_keys=True))
    if totals.get("pass", 0) != totals["selected"]:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
