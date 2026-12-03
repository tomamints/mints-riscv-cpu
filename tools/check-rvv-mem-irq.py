#!/usr/bin/env python3
"""Verify actual MTIP overlap, retirement order, and the tested RAM effects."""
import argparse
import re
from pathlib import Path

STAGES = re.compile(r"^\[RVV-IRQ\] (\w+) cycle=(\d+)(?: mtip=(\d))?$")
RETIRE = re.compile(r"^\[RETIRE\] cycle=(\d+) order=\d+ pc=([0-9a-f]+) ")
WRITE = re.compile(r"^RAM_SHIM_TRACE cyc=\d+ ev=DRSP wen=1 addr=([0-9a-f]+) "
                   r"wdata=([0-9a-f]+) wmask=([0-9a-f]+)")


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("op", choices=("load", "store"))
    parser.add_argument("symbols", type=Path)
    parser.add_argument("log", type=Path)
    args = parser.parse_args()
    symbols = {name: int(addr, 16) for addr, _, name in
               (line.split() for line in args.symbols.read_text().splitlines() if len(line.split()) == 3)}
    text = args.log.read_text()
    require(text.count("test success!") == 1 and "test failed!" not in text, "ELF did not pass")
    stages = {}
    retire = {}
    writes = []
    for line in text.splitlines():
        if (m := STAGES.match(line)):
            stage, cycle, mtip = m.groups()
            require(stage not in stages, f"duplicate vector IRQ event {stage}")
            stages[stage] = int(cycle)
            if stage == "start":
                require(mtip == "0", "interrupt was already pending at vector launch")
        if (m := RETIRE.match(line)):
            cycle, pc = m.groups()
            retire.setdefault(int(pc, 16), []).append(int(cycle))
        if (m := WRITE.match(line)):
            addr, data, mask = (int(value, 16) for value in m.groups())
            writes.append((addr + 0x80000000, data, mask))

    require(set(stages) == {"start", "pending", "stalled", "complete", "taken"},
            f"timer did not overlap a stalled vector element: {stages}")
    start, pending, stalled, complete = (stages[name] for name in ("start", "pending", "stalled", "complete"))
    require(start < pending <= stalled < complete, f"unordered vector IRQ events: {stages}")
    cycles = []
    for name in ("vector_access", "handler_entry", "after_vector"):
        observations = retire.get(symbols[name], [])
        require(len(observations) == 1, f"{name} retired {len(observations)} times")
        cycles.append(observations[0])
    vector, handler, resumed = cycles
    taken = stages["taken"]
    require(complete <= vector <= taken < handler < resumed,
            f"expected vector retirement, trap, handler, then resume: {cycles} trap={taken}")
    if args.op == "store":
        dst = symbols["destination"]
        require(sorted(writes) == [(dst + 64 * i, i + 1, 0xff) for i in range(16)],
                "expected exactly one complete RAM write per store element")
    print(f"RVV-MEM-IRQ-PASS op={args.op} start={start} pending={pending} "
          f"stalled={stalled} complete={complete} retire={vector} taken={taken} "
          f"handler={handler} resume={resumed} pending_to_trap={taken - pending} "
          f"trap_to_handler={handler - taken} cycles")


if __name__ == "__main__":
    main()
