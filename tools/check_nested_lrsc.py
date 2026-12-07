#!/usr/bin/env python3
"""Check the cold two-stage walks of the directed rv64_h_g_sv39x4 LR/SC ELFs."""

import argparse
from pathlib import Path
import re

from check_lrsc_store_trace import TRACE as RAM_TRACE


WALK = re.compile(r"^\[SV39\] REQ level=(\d+) va=([0-9a-f]+) pte_addr=([0-9a-f]+)\b")
RETIRE = re.compile(r"^\[RETIRE\].*? pc=([0-9a-f]+) inst=([0-9a-f]+).*? "
                    r"rd_data=([0-9a-f]+) mem_valid=([01]) mem_write=([01]) mem_addr=([0-9a-f]+)\b")
STORE = re.compile(r"\bmem_mask=ff mem_data=0*65$")
POSTED_SYMBOLS = frozenset(("posted_tail", "page_alt", "VS_PTES"))
SYMBOLS = frozenset("VS_CODE VS_DATA GPA_DATA GPA_ROOT GPA_MID GPA_LEAF g_root g_mid g_leaf "
                    "guest_payload lrsc_first".split())


def read_symbols(text, *, posted=False, long_pair=False):
    expected = SYMBOLS | POSTED_SYMBOLS if posted else SYMBOLS
    expected = expected | {'sc_first'} if long_pair else expected
    found = {}
    for line in text.splitlines():
        fields = line.split()
        if len(fields) == 3 and fields[-1] in expected:
            if fields[-1] in found:
                raise ValueError(f"duplicate symbol {fields[-1]}")
            found[fields[-1]] = int(fields[0], 16)
    if expected - found.keys():
        raise ValueError(f"missing symbols {sorted(expected - found.keys())}")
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


def check(log, symbols, width, offset, *, posted=False, long_pair=False, require_delayed_drain=False):
    if require_delayed_drain and not posted:
        raise ValueError("delayed drain check needs the posted fixture")
    va = symbols["VS_DATA"] + offset
    if width not in (4, 8) or offset not in (0, 4) or offset % width:
        raise ValueError("invalid LR/SC alignment")
    xlen = 2 if width == 4 else 3
    start = symbols["VS_CODE"]
    lr_pc = start + symbols["lrsc_first"] - symbols["guest_payload"]
    # The short fixture has just C.ADDI. The long fixture crosses a cache
    # block with eleven known instructions and a sixteen-instruction retry path.
    sc_pc = start + symbols["sc_first"] - symbols["guest_payload"] if long_pair else lr_pc + 6
    between_pcs = [lr_pc + 4]
    if long_pair:
        if not posted or width != 8 or sc_pc != lr_pc + 36 or lr_pc // 64 == sc_pc // 64:
            raise ValueError("invalid maximum-length LR/SC geometry")
        between_pcs += [lr_pc + 6 + 4 * i for i in range(5)]
        between_pcs += [lr_pc + 26 + 2 * i for i in range(5)]
    observed_between = []
    expected = expected_walk(symbols, offset)
    pending, counts = [], []
    active = False
    stores, responses = [], []
    first_walk = first_lr = None
    if posted:
        posted_tail = start + symbols["posted_tail"] - symbols["guest_payload"]
        store_pcs = range(posted_tail - 28, posted_tail + 1, 4)
        scratch = symbols["page_alt"] - 0x80000000
    for line_no, line in enumerate(log.splitlines()):
        if require_delayed_drain:
            reply = RAM_TRACE.fullmatch(line)
            if reply is not None:
                _, event, write, addr, data, mask, _ = reply.groups()
                addr = int(addr, 16)
                if write == "1" and event == "URSP" and scratch <= addr < scratch + 64:
                    if int(data, 16) != 0x65 or mask.lower() != "ff":
                        raise ValueError("incorrect posted data or byte mask")
                    responses.append((addr, line_no))
        walk = WALK.match(line)
        if active and walk:
            if first_walk is None:
                first_walk = line_no
            level, address, pte = walk.groups()
            pending.append((int(level), int(address, 16), int(pte, 16)))
        retire = RETIRE.match(line)
        if not retire:
            continue
        pc, inst, value, valid, write, target = (int(field, 16) for field in retire.groups())
        if posted:
            if pc in store_pcs:
                index = len(stores)
                if index >= 8 or pc != store_pcs[index] or not valid or not write or not STORE.search(line):
                    raise ValueError("unexpected posted scratch store")
                if target != symbols["VS_PTES"] + 8 * index:
                    raise ValueError("wrong posted scratch store address")
                stores.append(line_no)
                if pc == posted_tail:
                    active = True
                continue
        elif pc == start:
            active = True
            continue
        if not active:
            continue
        if len(counts) == 1 and pc != sc_pc:
            if valid:
                raise ValueError("unexpected additional data access between LR and SC")
            observed_between.append(pc)
            continue
        if pc not in (lr_pc, sc_pc):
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
        if pc == lr_pc:
            first_lr = line_no
        counts.append(len(pending))
        pending.clear()
        if len(counts) == 2:
            if observed_between != between_pcs:
                raise ValueError("wrong sequence of retiring instructions between LR and SC")
            if posted and len(stores) != 8:
                raise ValueError("expected eight posted scratch stores")
            if require_delayed_drain and (
                    [addr for addr, _ in responses] != list(range(scratch, scratch + 64, 8)) or
                    not stores[-1] < first_walk < responses[0][1] <= responses[-1][1] < first_lr):
                raise ValueError("nested walk did not overlap eight pending store acknowledgements before LR")
            return tuple(counts)
    raise ValueError("no complete first LR/SC pair traced")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("symbols", type=Path, help="riscv64-unknown-elf-nm output")
    parser.add_argument("--width", type=int, choices=(4, 8), required=True)
    parser.add_argument("--offset", type=int, choices=(0, 4), default=0)
    parser.add_argument("--posted", action="store_true", help="expect the nested fixture with scratch stores")
    parser.add_argument("--long-pair", action="store_true", help="expect the sixteen-instruction retry loop")
    parser.add_argument("--require-delayed-drain", action="store_true",
                        help="verify RAM shim write replies overlap the cold walk and precede LR retirement")
    args = parser.parse_args()
    if (args.require_delayed_drain or args.long_pair) and not args.posted:
        parser.error("--require-delayed-drain and --long-pair need --posted")
    try:
        symbols = read_symbols(args.symbols.read_text(), posted=args.posted, long_pair=args.long_pair)
        lr, sc = check(args.log.read_text(), symbols, args.width, args.offset,
                       posted=args.posted, long_pair=args.long_pair, require_delayed_drain=args.require_delayed_drain)
    except (OSError, ValueError) as exc:
        parser.exit(1, f"NESTED-LRSC-TRACE-FAIL: {exc}\n")
    suffix = ", eight posted writes overlap the cold walk" if args.require_delayed_drain else ""
    if args.long_pair:
        suffix += ", eleven intervening instructions"
    print(f"NESTED-LRSC-TRACE-PASS: LR {lr} PTE reads, SC {sc} PTE reads{suffix}")


if __name__ == "__main__":
    main()
