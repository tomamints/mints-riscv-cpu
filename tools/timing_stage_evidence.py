"""Compare actual accepted stage events for a fixed architectural workload."""

from collections import defaultdict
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
