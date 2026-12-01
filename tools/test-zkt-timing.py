#!/usr/bin/env python3
"""Compare sampled Zkt or Zvkt retirement timing for two operand streams."""

import argparse
import os
from pathlib import Path
import random
import subprocess
from collections import Counter
from itertools import zip_longest

# RV64 I/M/C and the implemented Zbb overlap in scalar crypto v1.0.1 §31.6.5.
BASE = (
    ["lui t0,17", "auipc t0,17"]
    + [f"{op} t0,s0,17" for op in
       "addi slti sltiu xori ori andi slli srli srai addiw slliw srliw sraiw".split()]
    + [f"{op} t0,s0,s1" for op in
       "add sub sll slt sltu xor srl sra or and addw subw sllw srlw sraw "
       "mul mulh mulhsu mulhu mulw".split()]
)
COMPRESSED = (
    ["c.nop", "c.lui s0,17", "c.mv s0,s1"]
    + [f"c.{op} s0,17" for op in "addi addiw srli srai andi slli".split()]
    + [f"c.{op} s0,s1" for op in "sub xor or and subw addw add".split()]
)
BITMANIP = (
    [f"{op} t0,s0,s1" for op in "ror rol rorw rolw andn orn xnor".split()]
    + ["rori t0,s0,17", "roriw t0,s0,17", "rev8 t0,s0", "zext.h t0,s0"]
)
VECTOR = (
    [f"{op}.vv v24,v8,v16" for op in "vadd vsub vand vor vxor vsll vsrl vsra".split()]
    + ["vrsub.vx v24,v8,s1", "vslidedown.vi v24,v8,1"]
    + ["vslide1up.vx v24,v8,s1", "vslide1down.vx v24,v8,s1"]
    + [f"{op}.vv v24,v8,v16" for op in "vandn vrol vror vwsll".split()]
    + [f"{op}.v v24,v8" for op in "vbrev vbrev8 vrev8 vclz vctz vcpop".split()]
    + ["vror.vi v24,v8,37"]
    # e8,m4 uses v8-v15 for the twice-wide source and v16-v19 for WV counts.
    + [f"{op}.{form} v24,v8,{count}" for op in ("vnsrl", "vnsra")
       for form, count in (("wv", "v16"), ("wx", "s1"), ("wi", "7"))]
)
VECTOR_CARRY = [
    f"{op}.{form} v24,v8," + {"v": "v16", "x": "s1", "i": "-1"}[form[1]]
    + (",v0" if form.endswith("m") else "")
    for op, forms in (
        ("vadc", ("vvm", "vxm", "vim")),
        ("vsbc", ("vvm", "vxm")),
        ("vmadc", ("vv", "vx", "vi", "vvm", "vxm", "vim")),
        ("vmsbc", ("vv", "vx", "vvm", "vxm")),
    )
    for form in forms
]
ITERATIONS = 64
MASK = (1 << 64) - 1


def operands(varied: bool):
    if not varied:
        return [(0, 0)] * ITERATIONS
    rng = random.Random(23)
    corners = [0, 1, 31, 32, 63, 64, 1 << 31, 1 << 63, MASK,
               0x5555555555555555, 0xAAAAAAAAAAAAAAAA]
    pairs = [(x, corners[-1 - i]) for i, x in enumerate(corners)]
    return pairs + [(rng.getrandbits(64), rng.getrandbits(64))
                    for _ in range(ITERATIONS - len(pairs))]


def program(ops, varied, vector_int):
    lines = [
        ".option norvc", ".option norelax", '.section .text.init,"ax"',
        ".globl _start", "_start:", "la t0, failed", "csrw mtvec,t0",
        "la a2,inputs", f"li a3,{ITERATIONS}",
    ]
    if vector_int:
        lines += [
            "li t0,0x200", "csrs mstatus,t0",
            "vsetivli zero,2,e64,m1,tu,mu", "li t0,0x5555555555555555", "vmv.v.x v0,t0",
            "vsetvli t0,zero,e8,m4,tu,mu",
        ]
    lines += ["loop:", "ld a0,0(a2)", "ld s1,8(a2)"]
    if vector_int:
        lines += ["vmv.v.x v8,a0", "vmv.v.x v16,s1"]
    for i, op in enumerate(ops):
        # Keep the encoded registers and control flow identical in the two runs.
        if vector_int:
            widen = op.startswith("vwsll")
            lines += [f"check_{i}:", op]
            if widen:
                lines += ["vsetvli t0,zero,e16,m8,tu,mu"]
            lines += [f"result_{i}:", "vmv.x.s t0,v24"]
            if widen:
                lines += ["vsetvli t0,zero,e8,m4,tu,mu"]
        else:
            lines += ["addi s0,a0,0", ".option push",
                      ".option rvc" if op.startswith("c.") else ".option norvc",
                      f"check_{i}:", op, ".option pop"]
    lines += [
        "addi a2,a2,16", "addi a3,a3,-1", "bnez a3,loop",
        "li a0,1", "j report", ".balign 4", "failed:", "li a0,3",
        "report:", "la t0,tohost", "sw a0,0(t0)", "j report",
        '.section .data,"aw"', ".balign 8", "inputs:",
    ]
    lines.extend(f".dword 0x{a:016x},0x{b:016x}" for a, b in operands(varied))
    lines += ['.section .tohost,"aw"', ".balign 8", ".globl tohost", "tohost: .dword 0"]
    return "\n".join(lines) + "\n"


def run(args, ops, name, varied):
    base = args.output / name
    asm, elf, binary, mem, log = (base.with_suffix(s)
                                  for s in (".S", ".elf", ".bin", ".hex", ".log"))
    asm.write_text(program(ops, varied, args.vector_int))
    march = "rv64imac_zicsr" + ("_zbb" if args.bitmanip else "")
    if args.vector_int:
        march += "_zve64x_zvbb"
    subprocess.run([args.prefix + "gcc", f"-march={march}", "-mabi=lp64",
                    "-nostdlib", "-mno-relax", "-T", "tb/sw/directed/rv64_arch.ld",
                    asm, "-o", elf], check=True)
    subprocess.run([args.prefix + "objcopy", "-O", "binary", elf, binary], check=True)
    names = subprocess.check_output([args.prefix + "nm", elf], text=True)
    symbols = {sym: int(pc, 16) for pc, _, sym in map(str.split, names.splitlines())
               if sym == "tohost" or sym.startswith(("check_", "result_"))}
    with mem.open("w") as out:
        subprocess.run(["python3", "tools/bin2hex.py", "8", binary], stdout=out, check=True)
    with log.open("w") as out:
        code = subprocess.run(
            [args.simulator, args.rom, mem, "1000000", "+TRACE_RETIRE", *args.sim_arg],
            env=dict(os.environ, DBG_ADDR=str(symbols["tohost"])),
            stdout=out, stderr=subprocess.STDOUT, timeout=60)
    log_text = log.read_text()
    if code.returncode or "test success!" not in log_text:
        raise SystemExit(f"No passing test marker in {log}")
    trace = []
    for line in log_text.splitlines():
        if line.startswith("[RETIRE] "):
            event = dict(field.split("=") for field in line.split()[1:])
            trace.append((int(event["pc"], 16), int(event["inst"], 16),
                          int(event["cycle"]), int(event["rd_data"], 16)))
    return symbols, trace



def compare_widening_timing(args):
    # Same instructions and PCs except for the add/sub opcodes. Read
    # the low byte for both forms here so the timing probe doesn't
    # change vtype (directed tests separately check the full result).
    narrow = ["vadd.vv v24,v8,v16", "vsub.vx v24,v8,s1,v0.t"]
    wide = ["vwaddu.vv v24,v8,v16", "vwsub.vx v24,v8,s1,v0.t"]
    base_syms, base = run(args, narrow, "widen-control", True)
    wide_syms, extended = run(args, wide, "widen-candidate", True)
    if base_syms != wide_syms or not base:
        raise SystemExit("Widening timing probe changed the symbol map or did not retire")
    targets = {base_syms[f"check_{i}"] for i in range(len(narrow))}
    count = Counter()
    for a, b in zip_longest(base, extended):
        if a is None or b is None or (a[0], a[2]) != (b[0], b[2]):
            raise SystemExit(f"Widening changed sampled retirement timing: {a} vs {b}")
        if a[0] in targets:
            if a[1] == b[1]:
                raise SystemExit("Expected a distinct widen instruction encoding")
            count[a[0]] += 1
        elif a[1] != b[1]:
            raise SystemExit(f"Unexpected difference outside the widen opcodes: {a} vs {b}")
    if count != Counter({pc: ITERATIONS for pc in targets}):
        raise SystemExit(f"Missing widen timing samples: {count}")
    print(f"VWIDE_TIMING_PASS: {sum(count.values())} matched add/sub retirements")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("simulator")
    parser.add_argument("rom")
    parser.add_argument("output", type=Path)
    parser.add_argument("--prefix", default="riscv64-unknown-elf-")
    parser.add_argument("--bitmanip", action="store_true")
    parser.add_argument("--vector-int", action="store_true")
    parser.add_argument("--sim-arg", action="append", default=[])
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    whole = [f"vmv{n}r.v v24,v8" for n in (1, 2, 4, 8)]
    ops = (VECTOR + [f"{op},v0.t" for op in VECTOR] + VECTOR_CARRY + whole) if args.vector_int else (
        BASE + COMPRESSED + (BITMANIP if args.bitmanip else []))
    symbols, fixed = run(args, ops, "fixed", False)
    varied_symbols, varied = run(args, ops, "varied", True)
    if symbols != varied_symbols or not fixed:
        raise SystemExit("Symbol map changed or no retirement trace")
    hits, changed = Counter(), Counter()
    target = {symbols[f"check_{i}"]: op for i, op in enumerate(ops)}
    observed_pc = {symbols[f"result_{i}"]: pc for i, pc in enumerate(target)} if args.vector_int else {
        pc: pc for pc in target}
    for a, b in zip_longest(fixed, varied):
        if a is None or b is None or a[:3] != b[:3]:
            raise SystemExit(f"Retirement timing or instruction sequence changed: {a} vs {b}")
        pc = a[0]
        if pc in target:
            hits[pc] += 1
        if pc in observed_pc:
            changed[observed_pc[pc]] += a[3] != b[3]
    for pc, op in target.items():
        if hits[pc] != ITERATIONS:
            raise SystemExit(f"{op} retired {hits[pc]} rather than {ITERATIONS} times")
        if op.split()[0] not in ("lui", "auipc", "c.lui", "c.nop") and not changed[pc]:
            raise SystemExit(f"Test did not exercise differing results for {op}")
    label = "ZVKT_SLICE_TIMING_PASS" if args.vector_int else "ZKT_TIMING_PASS"
    print(f"{label}: {len(ops)} encodings × {ITERATIONS} pairs, "
          f"{len(fixed)} identical retirement timestamps")
    if args.vector_int:
        compare_widening_timing(args)


if __name__ == "__main__":
    main()
