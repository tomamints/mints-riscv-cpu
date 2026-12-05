#!/usr/bin/env python3
"""Verify saved Linux/RVV, Supm and KVM results against a single simulator.

A passing check carries forward the previous runs for identical bytes.
It does not run the simulators, claim additional coverage, or attest
RVA23 conformance.
"""

import argparse
import hashlib
import json
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parent.parent
REQUIRED_MARKERS = {
    "standalone": {"RVA23-DISCOVERY-STANDALONE-PASS", "RVV-TEST-PASS"},
    "supm": {"DISCOVERY-LINUX-SUPM-PASS", "SUPM-SELFTEST-PASS"},
    "kvm": {"BUSYBOX-TEST-PASS", "KVM-GUEST-SMOKE-PASS", "KVM-HOST-SMOKE-PASS",
            "KVM-VECTOR-CONTEXT-PASS", "RVA23-DISCOVERY-KVM-REPLAY-PASS"},
}
FINAL_MARKER = {
    "standalone": "RVA23-DISCOVERY-STANDALONE-PASS",
    "supm": "DISCOVERY-LINUX-SUPM-PASS",
    "kvm": "RVA23-DISCOVERY-KVM-REPLAY-PASS",
}
RECORD = re.compile(r"([a-f0-9]{64}) [ *](.+)")


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as data:
        for block in iter(lambda: data.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def read_hashes(checkout, manifest):
    entries = {}
    for line in manifest.read_text().splitlines():
        match = RECORD.fullmatch(line)
        if match is None:
            raise ValueError(f"Malformed hash record in {manifest.name}")
        expected, name = match.groups()
        path = (checkout / name).resolve()
        if not path.is_relative_to(checkout) or path in entries:
            raise ValueError(f"Hash manifest contains an outside or repeated path in {manifest.name}")
        entries[path] = expected
    return entries


def require_log_markers(kind, log, markers):
    pending = {marker.encode("ascii") for marker in markers}
    with log.open("rb") as lines:
        for line in lines:
            pending.discard(line.strip())
            if not pending:
                return
    raise ValueError(f"{kind}: required pass markers missing in {log.name}")


def audit(checkout, candidate, results):
    checkout = checkout.resolve()
    candidate = candidate.resolve()
    if not candidate.is_file() or not candidate.is_relative_to(checkout):
        raise ValueError("Candidate simulator must be a file inside the checkout")
    cache = {}

    def actual(path):
        if path not in cache:
            cache[path] = digest(path)
        return cache[path]

    audited = {}
    for kind, markers in REQUIRED_MARKERS.items():
        directory = results[kind]
        record = json.loads((directory / "result.json").read_text())
        status = record.get("exit_code")
        if record.get("status") != "PASS" or type(status) is not int or status != 0:
            raise ValueError(f"{kind}: recorded run is not a pass")
        observed = record.get("observed_markers")
        if not isinstance(observed, list) or not all(isinstance(x, str) for x in observed) or not markers <= set(observed):
            raise ValueError(f"{kind}: required pass markers missing")
        require_log_markers(kind, directory / "run.log", markers)
        require_log_markers(kind, directory / "uart.log", markers - {FINAL_MARKER[kind]})
        recorded = read_hashes(checkout, directory / "simulator.sha256")
        if len(recorded) != 1 or set(recorded.values()) != {actual(candidate)}:
            raise ValueError(f"{kind}: saved run used different simulator bytes")
        for path, expected in recorded.items():
            if actual(path) != expected:
                raise ValueError(f"{kind}: saved simulator no longer matches its manifest")
        inputs = read_hashes(checkout, directory / "inputs.sha256")
        if len(inputs) < 2 or set(inputs) & set(recorded):
            raise ValueError(f"{kind}: expected distinct boot and RAM artifacts")
        for path, expected in inputs.items():
            if actual(path) != expected:
                raise ValueError(f"{kind}: input {path.name} no longer matches its manifest")
        audited[kind] = {"status": "verified-retained-run", "input_count": len(inputs)}
    return {"simulator_sha256": actual(candidate), "replays": audited}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("simulator", type=Path)
    for kind in REQUIRED_MARKERS:
        parser.add_argument(f"--{kind}", type=Path, required=True)
    args = parser.parse_args()
    try:
        result = audit(ROOT, args.simulator, {kind: getattr(args, kind) for kind in REQUIRED_MARKERS})
    except (OSError, ValueError, KeyError) as exc:
        parser.exit(1, f"Linux evidence not verified: {exc}\n")
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
