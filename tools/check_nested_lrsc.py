#!/usr/bin/env python3
"""Check the cold two-stage walks of the directed rv64_h_g_sv39x4 LR/SC ELFs."""

import argparse
from pathlib import Path
import re


WALK = re.compile(r"^\[SV39\] REQ level=(\d+) va=([0-9a-f]+) pte_addr=([0-9a-f]+)\b")
RETIRE = re.compile(r"^\[RETIRE\].*? pc=([0-9a-f]+) inst=([0-9a-f]+).*? "
                    r"rd_data=([0-9a-f]+) mem_valid=([01]) mem_write=([01]) mem_addr=([0-9a-f]+)\b")
SYMBOLS = frozenset("VS_CODE VS_DATA GPA_DATA GPA_ROOT GPA_MID GPA_LEAF g_root g_mid g_leaf "
                    "guest_payload lrsc_first".split())


def read_symbols(text):
    found = {}
    for line in text.splitlines():
        fields = line.split()
        if len(fields) == 3 and fields[-1] in SYMBOLS:
            if fields[-1] in found:
                raise ValueError(f"duplicate symbol {fields[-1]}")
            found[fields[-1]] = int(fields[0], 16)
    if SYMBOLS - found.keys():
        raise ValueError(f"missing symbols {sorted(SYMBOLS - found.keys())}")
    return found


def expected_walk(symbols, offset):
    def g_walk(gpa):
        return [(level, gpa, symbols[table] + 8 * ((gpa >> shift) & mask))
                for level, table, shift, mask in ((2, "g_root", 30, 0x7ff), (1, "g_mid", 21, 0x1ff),
                                                  (0, "g_leaf", 12, 0x1ff))]

    va = symbols["VS_DATA"] + offset
    expected = []
    for level, table, shift in ((2, "GPA_ROOT", 30), (1, "GPA_MID", 21), (0, "GPA_LEAF", 12)):
        implicit_gpa = symbols[table] + 8 * ((va >> shift) & 0x1ff)
        expected += g_walk(implicit_gpa) + [(level, va, implicit_gpa)]
    return expected + g_walk(symbols["GPA_DATA"] + offset)


def check(log, symbols, width, offset):
    va = symbols["VS_DATA"] + offset
    if width not in (4, 8) or offset not in (0, 4) or offset % width:
        raise ValueError("invalid LR/SC alignment")
    xlen = 2 if width == 4 else 3
    start = symbols["VS_CODE"]
    lr_pc = start + symbols["lrsc_first"] - symbols["guest_payload"]
    # The one intervening instruction is the 16-bit C.ADDI in this fixture.
    sc_pc = lr_pc + 6
    expected = expected_walk(symbols, offset)
    pending, counts = [], []
    active = False
    for line in log.splitlines():
        walk = WALK.match(line)
        if active and walk:
            level, address, pte = walk.groups()
            pending.append((int(level), int(address, 16), int(pte, 16)))
        retire = RETIRE.match(line)
        if not retire:
            continue
        pc, inst, value, valid, write, target = (int(field, 16) for field in retire.groups())
        if pc == start:
            active = True
            continue
        if not active or pc not in (lr_pc, sc_pc):
            continue
        if (len(counts), pc) not in ((0, lr_pc), (1, sc_pc)):
            raise ValueError("unexpected LR/SC ordering in the first pair")
        if pending != expected:
            raise ValueError(f"{pc:#x}: wrong cold walk, got {len(pending)} expected {len(expected)} PTE reads")
        opcode = (inst & 0x7f, (inst >> 12) & 7, inst >> 27)
        if opcode != (0x2f, xlen, 2 if pc == lr_pc else 3):
            raise ValueError(f"{pc:#x}: unexpected instruction encoding")
        if not valid or target != va or write != (pc == sc_pc) or (write and value != 0):
            raise ValueError(f"{pc:#x}: unexpected architectural LR or successful SC record")
        counts.append(len(pending))
        pending.clear()
        if len(counts) == 2:
            return tuple(counts)
    raise ValueError("no complete first LR/SC pair traced")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("symbols", type=Path, help="riscv64-unknown-elf-nm output")
    parser.add_argument("--width", type=int, choices=(4, 8), required=True)
    parser.add_argument("--offset", type=int, choices=(0, 4), default=0)
    args = parser.parse_args()
    try:
        lr, sc = check(args.log.read_text(), read_symbols(args.symbols.read_text()), args.width, args.offset)
    except (OSError, ValueError) as exc:
        parser.exit(1, f"NESTED-LRSC-TRACE-FAIL: {exc}\n")
    print(f"NESTED-LRSC-TRACE-PASS: LR {lr} PTE reads, SC {sc} PTE reads")


if __name__ == "__main__":
    main()
