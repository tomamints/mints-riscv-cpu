"""Generate a seeded RV64 workload and compare architectural traces."""

import argparse
from itertools import zip_longest
from pathlib import Path
import random
import re


def generate(seed, count):
    rng = random.Random(seed)
    print("""
    .option norvc
    .option norelax
    .section .text.init, "ax"
    .globl _start, trace_end
_start:
    j setup
trap:
    csrr t1, mcause
    csrr t2, mtval
    csrr t3, mepc
    addi t3, t3, 4
    csrw mepc, t3
    mret
setup:
    la t0, trap
    csrw mtvec, t0
    la s0, scratch""")
    for reg in range(10, 18):
        print(f"    li x{reg}, {rng.randrange(-1024, 1024)}")
    for _ in range(count):
        reg, src = rng.sample(range(10, 18), 2)
        imm = rng.randrange(-16, 16)
        offset = 8 * rng.randrange(8)
        kind = rng.randrange(7)
        if kind == 0:
            op = rng.choice(("add", "sub", "xor", "mul"))
            print(f"    {op} x{reg}, x{reg}, x{src}")
        elif kind == 1:
            print(f"    sd x{src}, {offset}(s0)\n    ld x{reg}, {offset}(s0)")
        elif kind == 2:
            print(f"    .option push\n    .option rvc\n    c.addi x{reg}, {imm or 1}\n    .option pop")
        elif kind == 3:
            print(f"    csrrw x{reg}, mscratch, x{src}\n    csrr x{src}, mscratch")
        elif kind == 4:
            print(f"    beq x{reg}, x{src}, 1f\n    addi x{reg}, x{reg}, {imm}\n1:")
        elif kind == 5:
            print("    ecall")
        else:
            op = rng.choice(("divw", "divuw", "remw", "remuw"))
            divisor = rng.choice((0, src))
            print(f"    {op} x{reg}, x{reg}, x{divisor}")
    print("""
trace_end:
    la t0, tohost
    li t1, 1
1:  sw t1, 0(t0)
    j 1b
    .section .tohost, "aw"
    .balign 8
    .globl tohost
tohost: .dword 0
scratch: .zero 64
    .globl fromhost
fromhost: .dword 0""")


# The generator uses aligned LD/SD only. A load value is also its GPR effect.
SAIL_INST = re.compile(r"\[\d+\] \[([MSU])\]: (0x[\da-f]+) \((0x[\da-f]+)\)", re.I)
SAIL_GPR = re.compile(r"x([1-9]\d*) <- (0x[\da-f]+)", re.I)
SAIL_MEM = re.compile(r"mem\[([RW]),(0x[\da-f]+)\] (?:<-|->) (0x[\da-f]+)", re.I)
SPIKE_INST = re.compile(r"core +0: ([013]) (0x[\da-f]+) \((0x[\da-f]+)\)(.*)", re.I)
SPIKE_GPR = re.compile(r"\bx([1-9]\d*) +(0x[\da-f]+)", re.I)
SPIKE_MEM = re.compile(r"\bmem (0x[\da-f]+)(?: (0x[\da-f]+))?", re.I)
PRIVILEGE = {"M": 3, "S": 1, "U": 0}


def sail_events(lines, end):
    inst = None
    gpr = mem = None
    for line in lines:
        if match := SAIL_INST.match(line):
            if inst is not None:
                yield (*inst, gpr, mem)
            mode, pc, bits = PRIVILEGE[match[1]], int(match[2], 16), int(match[3], 16)
            if pc == end:
                return
            # Sail traces ECALL before taking the trap. It does not retire.
            inst = None if bits == 0x73 else (pc, mode)
            gpr = mem = None
        elif match := SAIL_GPR.match(line):
            gpr = int(match[1]), int(match[2], 16)
        elif match := SAIL_MEM.match(line):
            mem = match[1], int(match[2], 16), int(match[3], 16)
    raise SystemExit("Sail did not reach trace_end")


def rtl_events(lines, end):
    for line in lines:
        if not line.startswith("[RETIRE] "):
            continue
        fields = dict(part.split("=") for part in line.split()[1:])
        pc = int(fields["pc"], 16)
        if pc < 0x80000000:  # Simulator boot ROM.
            continue
        if pc == end:
            return
        gpr = None
        if fields["rd_we"] == "1":
            gpr = int(fields["rd"]), int(fields["rd_data"], 16)
        mem = None
        if fields["mem_valid"] == "1":
            write = fields["mem_write"] == "1"
            if write and int(fields["mem_mask"], 16) != 0xff:
                raise SystemExit(f"Partial store at 0x{pc:x} in an LD/SD-only workload")
            mem = "W" if write else "R", int(fields["mem_addr"], 16), int(fields["mem_data"], 16)
        yield pc, int(fields["priv"]), gpr, mem
    raise SystemExit("MiNTs did not reach trace_end")


def spike_events(lines, end):
    for line in lines:
        if not (match := SPIKE_INST.match(line)):
            continue
        mode, pc, effects = int(match[1]), int(match[2], 16), match[4]
        if pc < 0x80000000:
            continue
        if pc == end:
            return
        gpr = mem = None
        if write := SPIKE_GPR.search(effects):
            gpr = int(write[1]), int(write[2], 16)
        if access := SPIKE_MEM.search(effects):
            if access[2] is not None:
                mem = "W", int(access[1], 16), int(access[2], 16)
            elif gpr is not None:
                mem = "R", int(access[1], 16), gpr[1]
            else:
                raise SystemExit(f"Unrecognized Spike memory effect at 0x{pc:x}")
        yield pc, mode, gpr, mem
    raise SystemExit("Spike did not reach trace_end")


def describe(event):
    if event is None:
        return "end"
    pc, mode, gpr, mem = event
    ret = f"PC 0x{pc:x} priv {mode}"
    if gpr is not None:
        ret += f" x{gpr[0]}=0x{gpr[1]:x}"
    if mem is not None:
        ret += f" {mem[0]}[0x{mem[1]:x}]=0x{mem[2]:x}"
    return ret


def compare(sail, rtl, end, spike=None):
    with sail.open() as expected, rtl.open() as observed:
        count, accesses = compare_events(sail_events(expected, end), rtl_events(observed, end), "MiNTs")
    models = "Sail/MiNTs"
    if spike is not None:
        with sail.open() as expected, spike.open() as observed:
            compare_events(sail_events(expected, end), spike_events(observed, end), "Spike")
        models += "/Spike"
    print(f"RV64 differential PASS ({models}): {count} retires, {accesses} data accesses")


def compare_events(expected, observed, model):
    count = accesses = 0
    for count, (ref, dut) in enumerate(zip_longest(expected, observed), 1):
        if ref != dut:
            raise SystemExit(f"Retire event {count}: Sail {describe(ref)}, {model} {describe(dut)}")
        accesses += dut[3] is not None
    if count == 0:
        raise SystemExit("No retire events compared")
    return count, accesses


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    gen = commands.add_parser("generate")
    gen.add_argument("seed", type=int)
    gen.add_argument("count", type=int)
    diff = commands.add_parser("compare")
    diff.add_argument("sail", type=Path)
    diff.add_argument("rtl", type=Path)
    diff.add_argument("end", type=lambda value: int(value, 16))
    diff.add_argument("--spike", type=Path)
    args = parser.parse_args()
    if args.command == "generate":
        if not 1 <= args.count <= 50000:
            gen.error("count must be between 1 and 50000")
        generate(args.seed, args.count)
    else:
        compare(args.sail, args.rtl, args.end, args.spike)
