"""Compare actual accepted stage events for a fixed architectural workload."""

from collections import defaultdict
from itertools import zip_longest
import re


STAGE = re.compile(r"\[TIMING_STAGE\] kind=(ID|EX|MEM|MDU_START|MDU_DONE|VEC_DONE) cycle=(\d+) pc=([0-9a-f]+)")
MULTIPLY = frozenset(("mul", "mulh", "mulhsu", "mulhu", "mulw"))


def parse_stages(lines):
    stages = []
    for line in lines:
        if not line.startswith("[TIMING_STAGE]"):
            continue
        match = STAGE.fullmatch(line)
        if match is None:
            raise ValueError("Malformed timing-stage event")
        kind, time, address = match.groups()
        stages.append((int(address, 16), kind, int(time)))
    return stages


def check_stages(ops, symbols, iterations, vector, fixed, varied, retired):
    by_pc = {symbols[f"check_{i}"]: op.split()[0] for i, op in enumerate(ops)}

    def collect(events):
        timeline = defaultdict(list)
        for pc, stage, cycle in events:
            if pc in by_pc:
                timeline[pc, stage].append(cycle)
        return dict(timeline)

    first = collect(fixed)
    second = collect(varied)
    if not first or first != second:
        raise ValueError("Target instruction pipeline events are missing or differ between the two inputs")
    retirement = collect((pc, "WB", cycle) for pc, _inst, cycle, _data in retired)
    base_phases = ("ID", "EX", "MEM", "WB")
    matched = 0
    for pc, mnemonic in by_pc.items():
        observed = {name for addr, name in first if addr == pc}
        expected = set(base_phases[:-1])
        if vector:
            expected.add("VEC_DONE")
        elif mnemonic in MULTIPLY:
            expected.update(("MDU_START", "MDU_DONE"))
        if observed != expected:
            raise ValueError(f"{mnemonic} pipeline phases differ from expected: {sorted(observed)}")
        phases = first | retirement
        if any(len(phases.get((pc, phase), ())) != iterations for phase in expected | {"WB"}):
            raise ValueError(f"{mnemonic} has missing or extra accepted events")
        for sample in range(iterations):
            def at(phase):
                return phases[pc, phase][sample]

            if not at("ID") <= at("EX") <= at("MEM") <= at("WB"):
                raise ValueError(f"{mnemonic} accepted stage events are not ordered")
            if "MDU_START" in expected and not at("ID") <= at("MDU_START") < at("MDU_DONE") <= at("EX"):
                raise ValueError(f"{mnemonic} multiply acceptance/completion is not ordered")
            if "VEC_DONE" in expected and not at("EX") <= at("VEC_DONE") <= at("MEM"):
                raise ValueError(f"{mnemonic} vector completion is not ordered")
        matched += len(expected) * iterations
    return matched

def frontend_events(lines):
    for line in lines:
        if not line.startswith(("[BR-FE] ", "[BR-EX] ")):
            continue
        tag, *fields = line.split()
        try:
            event = dict(f.split("=", 1) for f in fields)
            if len(fields) != len(event) or not event.get("cycle", "").isdecimal():
                raise ValueError
            if tag == "[BR-EX]":
                for key in ("pc", "actual_next"):
                    int(event[key], 16)
                if any(event[key] not in ("0", "1") for key in ("redirect", "taken")):
                    raise ValueError
            elif "event" not in event:
                raise ValueError
        except (ValueError, KeyError) as exc:
            raise ValueError("Malformed branch/frontend event") from exc
        # The observer is about control; never compare raw fetch contents.
        event.pop("data", None)
        event.pop("inst", None)
        yield tag, event


def check_public_redirects(symbols, count, iterations, fixed, varied):
    check_to_branch = {}
    for i in range(count):
        branch = symbols[f"public_branch_{i}"]
        target = symbols[f"check_{i}"]
        if target % 64 != 0 or branch + 8 != target or branch in check_to_branch:
            raise ValueError("Public branch and target do not straddle the expected block boundary")
        check_to_branch[branch] = target
    hit = defaultdict(int)
    checked = redirects = frontend = 0
    observed_frontend = set()
    for a, b in zip_longest(frontend_events(fixed), frontend_events(varied)):
        if a is None or b is None or a != b:
            raise ValueError(f"Frontend control or timing differs: {a} versus {b}")
        tag, event = a
        if tag == "[BR-FE]":
            frontend += 1
            observed_frontend.add(event["event"])
        elif int(event["pc"], 16) in check_to_branch:
            pc = int(event["pc"], 16)
            target = check_to_branch[pc]
            # a3 counts down from iterations. The taken condition is a3 even.
            taken = (iterations - hit[pc]) % 2 == 0
            expected_next = target if taken else pc + 4
            if event["taken"] != str(int(taken)) or int(event["actual_next"], 16) != expected_next:
                raise ValueError("Unexpected public branch outcome")
            checked += 1
            hit[pc] += 1
            redirects += event["redirect"] == "1"
    if not check_to_branch or any(hit[pc] != iterations for pc in check_to_branch):
        raise ValueError("Missing or extra resolved public branches")
    if not redirects or not {"fetch_redirect", "icache_req", "fetch_block", "issue"} <= observed_frontend:
        raise ValueError("Missing execution redirect or required frontend witnesses")
    return checked, redirects, frontend
