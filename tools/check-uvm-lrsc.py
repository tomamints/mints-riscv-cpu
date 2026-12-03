#!/usr/bin/env python3
"""Match retiring LR/SC instructions to completed writes on the real RAM bus."""

import argparse
from dataclasses import dataclass
from pathlib import Path
import re

RAM_BASE = 0x80000000
RETIRE = re.compile(
    r"^\[RETIRE\] cycle=(\d+) order=\d+ pc=([0-9a-f]+) inst=[0-9a-f]+ "
    r"priv=\d+ rd_we=1 rd=\d+ rd_data=([0-9a-f]+) "
)
WRITE = re.compile(
    r"^RAM_SHIM_TRACE cyc=(\d+) ev=DRSP wen=1 addr=([0-9a-f]+) "
    r"wdata=([0-9a-f]+) wmask=([0-9a-f]+)"
)


@dataclass(frozen=True)
class Write:
    cycle: int
    addr: int
    data: int
    mask: int


def require(ok, message):
    if not ok:
        raise SystemExit(f"LRSC trace check failed: {message}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("case", choices=tuple(f"{kind}-{width}"
                        for kind in ("quiet", "disjoint", "adjacent", "overlap") for width in ("d", "w")))
    parser.add_argument("symbols", type=Path)
    parser.add_argument("log", type=Path)
    args = parser.parse_args()
    kind, width = args.case.split("-")
    symbols = {name: int(value, 16) for value, name in
               (line.split() for line in args.symbols.read_text().splitlines())}
    log = args.log.read_text().splitlines()
    ret = {}
    writes = []
    for line in log:
        if (m := RETIRE.match(line)):
            cycle, pc, data = m.groups()
            ret.setdefault(int(pc, 16), []).append((int(cycle), int(data, 16)))
        if (m := WRITE.match(line)):
            cycle, addr, data, mask = m.groups()
            writes.append(Write(int(cycle), RAM_BASE + int(addr, 16), int(data, 16), int(mask, 16)))

    def records(name):
        return ret.get(symbols[name], [])

    target = symbols["lrsc_word"]
    update_addr = target + (4 if width == "w" else 0)
    touches_target = [w for w in writes if (w.addr & ~7) == target]
    checked_writes = []
    value = 5
    if kind == "overlap":
        before, after = records("overlap_lr"), records("overlap_sc")
        require(len(before) == len(after) == 1, "overlap sequence not observed")
        require(before[0][1] == 5 and after[0][1] != 0, "overlapping DMA did not defeat SC")
        overlap = [w for w in touches_target if before[0][0] < w.cycle <= after[0][0]]
        dma_data = 0x0000002a0000002a if width == "w" else 42
        require(len(overlap) == 1 and (overlap[0].addr, overlap[0].data, overlap[0].mask) ==
                (target, dma_data, 0xff), "expected only the completed DMA write before failed SC")
        checked_writes.extend(overlap)
        value = 42
    elif kind == "adjacent":
        before, after = records("overlap_lr"), records("overlap_sc")
        require(len(before) == len(after) == 1 and before[0][1] == 5 and after[0][1] == 0,
                "write to the neighboring beat defeated SC")
        adjacent = symbols["adjacent_word"]
        require(adjacent == target + 8 and adjacent // 64 == target // 64,
                "neighbor is not the next beat in the same aligned 64 bytes")
        nearby = [w for w in writes if (w.addr & ~7) == adjacent]
        dma_data = 0x0000002a0000002a if width == "w" else 42
        require(len(nearby) == 1 and (nearby[0].addr, nearby[0].data, nearby[0].mask) == (adjacent, dma_data, 0xff) and
                before[0][0] < nearby[0].cycle < after[0][0],
                "did not observe the adjacent DMA write during the reservation")
        update = [w for w in touches_target if nearby[0].cycle < w.cycle <= after[0][0]]
        data, mask = (5 << 32, 0xf0) if width == "w" else (5, 0xff)
        require(len(update) == 1 and (update[0].addr, update[0].data, update[0].mask) ==
                (update_addr, data, mask), "adjacent-case SC did not complete its exact RAM write")
        checked_writes.extend(update)

    reads, stores = records("loop_lr"), records("loop_sc")
    require(len(reads) == len(stores) and len(stores) > 0, "missing constrained loop attempts")
    last = -1
    success = 0
    for (lr_cycle, old), (sc_cycle, status) in zip(reads, stores):
        require(last < lr_cycle < sc_cycle and old == value,
                f"bad LR order/value at cycle {lr_cycle}, data={old:#x}, expected={value:#x}")
        interval = [w for w in touches_target if lr_cycle < w.cycle <= sc_cycle]
        if status:
            require(not interval, f"failed SC at cycle {sc_cycle} still wrote RAM")
        else:
            expected_data, mask = (value + 1, 0xff)
            if width == "w":
                expected_data, mask = ((value + 1) << 32, 0xf0)
            require(len(interval) == 1 and
                    (interval[0].addr, interval[0].data, interval[0].mask) ==
                    (update_addr, expected_data, mask),
                    f"successful SC at cycle {sc_cycle} lacks its exact masked write: {interval}")
            checked_writes.extend(interval)
            value += 1
            success += 1
        last = sc_cycle
    require(success == (1 if kind == "overlap" else 32), "not all constrained loops completed")
    consumed = records("consumed_sc")
    require(len(consumed) == 1 and consumed[0][0] > last and consumed[0][1] != 0,
            "SC without a new LR must fail")
    require(touches_target == checked_writes, "unaccounted target write, including outside LR/SC attempts")

    dma_during = 0
    if kind == "disjoint":
        dst = symbols["dma_disjoint"]
        copy = [w for w in writes if dst <= w.addr < dst + 512]
        expected = [0x0000002a0000002a if width == "w" and i == 0 else 42 for i in range(64)]
        require([(w.addr, w.data, w.mask) for w in copy] ==
                [(dst + 8 * i, data, 0xff) for i, data in enumerate(expected)],
                "did not observe every word of the disjoint DMA copy")
        dma_during = sum(reads[0][0] < w.cycle < stores[-1][0] for w in copy)
        require(dma_during > 0, "DMA did not overlap the constrained loop workload")

    interlocks = log.count("UVM_SC_DMA_INTERLOCK")
    print(f"LRSC-PASS case={args.case} successful={success} retries={len(stores) - success} "
          f"overlap_sc_failed={int(kind == 'overlap')} adjacent_sc_passed={int(kind == 'adjacent')} "
          f"stale_sc_failed=1 "
          f"dma_during={dma_during} sc_queue_interlocks={interlocks}")


if __name__ == "__main__":
    main()
