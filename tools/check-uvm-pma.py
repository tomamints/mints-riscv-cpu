#!/usr/bin/env python3
"""Check retired instructions against completed writes in directed PMA tests."""

import argparse
from collections import Counter, defaultdict
from pathlib import Path
import re

RAM_BASE = 0x80000000
RETIRE = re.compile(
    r"^\[RETIRE\] cycle=(\d+) order=\d+ pc=([0-9a-f]+) inst=([0-9a-f]+) "
    r"priv=\d+ rd_we=([01]) rd=\d+ rd_data=([0-9a-f]+) "
    r"mem_valid=([01]) mem_write=([01]) mem_addr=([0-9a-f]+) "
    r"mem_mask=([0-9a-f]+) mem_data=([0-9a-f]+)"
)
RESPONSE = re.compile(
    r"^RAM_SHIM_TRACE cyc=(\d+) ev=DRSP wen=([01]) addr=([0-9a-f]+) "
    r"wdata=([0-9a-f]+) wmask=([0-9a-f]+) rdata=([0-9a-f]+)"
)


def require(ok, message):
    if not ok:
        raise SystemExit(f"PMA trace check failed: {message}")


def fetch_check(retires, writes, reads, start, replacement, image, width):
    def word(addr, size):
        offset = addr - RAM_BASE
        raw = image[offset:offset + size]
        require(0 <= offset and len(raw) == size, f"missing image bytes at {addr:#x}")
        return int.from_bytes(raw, "little")

    def retired_encoding(addr):
        inst = word(addr, width)
        if width == 2:
            # The core traces decompressed instructions. Decode only the
            # c.li encodings used by this fixture, independently of the DUT.
            require(inst & 0xe003 == 0x4001, f"expected c.li at {addr:#x}")
            rd = (inst >> 7) & 31
            imm = ((inst >> 2) & 31) - (32 if inst & 0x1000 else 0)
            return ((imm & 0xfff) << 20) | (rd << 7) | 0x13
        return inst

    span = range(start, start + 512, 8)
    copy = [w for w in writes if start <= w[1] < start + 512]
    require([(a, d, m) for _, a, d, m in copy] ==
            [(a, word(replacement + a - start, 8), 0xff) for a in span],
            "did not observe exactly the 64 complete DMA writes")
    expected = {
        pc: (retired_encoding(pc), retired_encoding(replacement + pc - start))
        for i in range(8) for pc in (start + i * 64, start + i * 64 + width)
    }
    update = {addr: cyc for cyc, addr, _, _ in copy}
    first_words = set(range(start, start + 512, 64))
    observed = set()
    for cyc, addr, data in reads:
        if addr not in first_words:
            continue
        replaced = update[addr] < cyc
        source = (replacement + addr - start) if replaced else addr
        require(data == word(source, 8), f"partial or out-of-order RAM read at {addr:#x}")
        observed.add((addr, replaced))
    require(all((addr, True) in observed for addr in first_words) and (start, False) in observed,
            "missing real RAM responses for the initial/final instruction fetches")
    part = (1 << (4 * width)) - 1
    for pc in expected:
        old, new = word(pc, width), word(replacement + pc - start, width)
        delta = old ^ new
        require(delta & part and delta >> (4 * width), f"unchanged portion at {pc:#x}")
    obs = [(cyc, pc, inst)
           for cyc, pc, inst, *_ in retires if pc in expected]
    calls = [start] + list(range(start + 448, start - 1, -64)) + list(range(start, start + 512, 64))
    require([pc for _, pc, _ in obs] == [pc for entry in calls for pc in (entry, entry + width)],
            "missing or out-of-order target retirements")
    require(all(inst in expected[pc] for _, pc, inst in obs), "unexpected retired encoding")
    require(all(inst == expected[pc][0] for _, pc, inst in obs[:2]), "prewarm did not see original")
    require(all(inst == expected[pc][1] for _, pc, inst in obs[-16:]), "final sweep did not see replacement")
    concurrent = sum(copy[0][0] < cyc < copy[-1][0] for cyc, _, _ in obs[2:-16])
    require(concurrent > 0, "no sampled retirement between first and last DMA writes")
    return f"width={width * 8} encodings={len(obs)} dma_writes=64 during_copy={concurrent}"


def amo_check(by_word, start, is_word):
    for i, result in enumerate((5, 12, 2, 5, 15, -3, 4, 4, -3)):
        addr = start + i * 8
        original = 7 if i < 5 else -3
        if is_word:
            init = ((original & 0xffffffff) << 32) | 0x01234567
            want = [(addr, init, 0xff), (addr + 4, (result & 0xffffffff) << 32, 0xf0)]
        else:
            want = [(addr, original % (1 << 64), 0xff), (addr, result % (1 << 64), 0xff)]
        got = [(a, d & sum(0xff << (j * 8) for j in range(8) if m & (1 << j)), m)
               for _, a, d, m in by_word[addr]]
        require(got == want, f"word {i} writes {got!r}, expected {want!r}")
    return f"width={32 if is_word else 64} operations=9 writes=18"


def race_check(retires, by_word, start, pc):
    amos = [r for r in retires if r[1] == pc]
    require(len(amos) == 64, f"expected 64 retiring AMOs, got {len(amos)}")
    orders = Counter()
    for i, event in enumerate(amos):
        cyc, _, _, rd_we, old, mem_valid, mem_write, addr, mask, data = event
        require((rd_we, mem_valid, mem_write, addr, mask, data) ==
                (1, 1, 1, start + i * 8, 0xff, old + 1), f"unexpected AMO retirement {i}")
        records = by_word[addr]
        actual = [(a, d, m) for _, a, d, m in records]
        if old == 5:
            expected = [(addr, 6, 0xff), (addr, 42, 0xff)]
            index = 0
        elif old == 42:
            expected = [(addr, 42, 0xff), (addr, 43, 0xff)]
            index = 1
        else:
            require(False, f"invalid old value {old} at word {i}")
        require(actual == expected, f"non-serial write order at word {i}, retired old={old}: {actual!r}")
        require(records[index][0] <= cyc, f"AMO retired before its write at word {i}")
        orders[index] += 1
    return f"amo_before_dma={orders[0]} dma_before_amo={orders[1]} writes=128"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("case", choices=("fetch16", "fetch32", "amow", "amod", "amodma"))
    parser.add_argument("symbols", type=Path)
    parser.add_argument("image", type=Path)
    parser.add_argument("log", type=Path)
    args = parser.parse_args()
    symbols = {name: int(addr, 16) for addr, name in
               (line.split() for line in args.symbols.read_text().splitlines())}
    retires, writes, reads, by_word = [], [], [], defaultdict(list)
    with args.log.open() as log:
        for line in log:
            if m := RETIRE.match(line):
                retires.append(tuple(int(part, 10 if i == 0 else 16)
                                     for i, part in enumerate(m.groups())))
            elif m := RESPONSE.match(line):
                cycle, write_enable, addr, data, mask, read_data = m.groups()
                addr = RAM_BASE + int(addr, 16)
                if write_enable == "1":
                    write = (int(cycle), addr, int(data, 16), int(mask, 16))
                    writes.append(write)
                    by_word[addr & ~7].append(write)
                else:
                    reads.append((int(cycle), addr, int(read_data, 16)))
    if args.case.startswith("fetch"):
        stats = fetch_check(retires, writes, reads, symbols["fetch_targets"], symbols["fetch_replacement"],
                            args.image.read_bytes(), 2 if args.case == "fetch16" else 4)
    elif args.case == "amodma":
        stats = race_check(retires, by_word, symbols["amo_target"], symbols["amo_race_instruction"])
    else:
        stats = amo_check(by_word, symbols["amo_target"], args.case == "amow")
    print(f"PMA-PASS case={args.case} {stats}")


if __name__ == "__main__":
    main()
