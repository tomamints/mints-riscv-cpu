#!/usr/bin/env python3
"""Replay a form-by-geometry RVV timing matrix with public controls held fixed."""

import argparse
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from fractions import Fraction
from itertools import product, zip_longest
import json
import os
from pathlib import Path
import random
import re
import runpy
import subprocess

from ram_shim_evidence import check_schedule
from zvkt_vector_scope import check_vector_forms


ROOT = Path(__file__).resolve().parent.parent
VECTOR_OPS = runpy.run_path(str(ROOT / "tools/test-zkt-timing.py"))["vector_ops"]
GEOMETRIES = tuple((sew, ratio) for sew in (8, 16, 32, 64)
                   for ratio in (Fraction(1, 8), Fraction(1, 4), Fraction(1, 2),
                                 Fraction(1), Fraction(2), Fraction(4), Fraction(8))
                   if ratio * 64 >= sew)
POLICY = tuple(product(("tu", "ta"), ("mu", "ma")))
RESTART = {"vadd.vv", "vand.vv", "vmul.vv"}
PUBLIC_INDEX_FORMS = {"vrgather.vv", "vrgather.vx", "vrgatherei16.vv",
                      "vslideup.vx", "vslidedown.vx"}
STAGE = re.compile(r"\[TIMING_STAGE\] kind=(\w+) cycle=(\d+) pc=([0-9a-f]+)")
CASE_SYMBOL = re.compile(r"(?:case|witness)_\d+")
SEED = 137


def legal_for_group(op, sew, lmul):
    name = op.split()[0]
    if name.startswith(("vwsll", "vwadd", "vwsub", "vwmul", "vwmacc", "vnsr")) and lmul * 2 > 8:
        return False
    if name == "vrgatherei16.vv":
        return Fraction(1, 8) <= lmul * Fraction(16, sew) <= 8
    if name.startswith(("vsext.", "vzext.")):
        return lmul / int(name[-1]) >= Fraction(1, 8)
    return True


def geometry_label(sew, lmul):
    return f"e{sew}-m{lmul.numerator}" if lmul >= 1 else f"e{sew}-mf{lmul.denominator}"


def shape_cases(sew, lmul, public_edges=False):
    vlmax = int(128 * lmul / sew)
    ops = VECTOR_OPS(sew) + VECTOR_OPS(sew, True)
    check_vector_forms(sew, ops)
    for vl, (tail, mask) in product(sorted({0, 1, vlmax // 2, vlmax}), POLICY):
        for op in ops:
            if legal_for_group(op, sew, lmul) and (not public_edges or op.split()[0] in PUBLIC_INDEX_FORMS):
                yield op, vl, tail, mask, 0
        if not public_edges and vl > 1:
            for op in ops:
                if op.split()[0] in RESTART:
                    yield op, vl, tail, mask, 1


def vtype(sew, lmul, vl, tail, mask):
    config = geometry_label(sew, lmul).replace("-", ",") + f",{tail},{mask}"
    return [f"li t0,{vl}", f"vsetvli t0,t0,{config}", f"li t1,{vl}", "bne t0,t1,failed"]


def explicit_mask(op):
    name = op.split()[0]
    return name.startswith(("vadc.", "vsbc.", "vmadc.", "vmsbc.", "vmerge.")) and name.endswith("m")


def index_pattern(vlmax, eew):
    limit = (1 << eew) - 1
    return (0, vlmax - 1, vlmax, limit, vlmax // 2)


def program(sew, lmul, cases, varied, public_edges=False):
    lines = [
        ".option norvc", ".option norelax", '.section .text.init,"ax"',
        ".globl _start", "_start:", "la t0,failed", "csrw mtvec,t0",
        "li t0,0x6200", "csrs mstatus,t0", "la s4,source_a", "la s5,source_b",
        "la s6,source_c", "la s7,carry", "la s8,mask", "li a1,1",
        # Whole-register loads initialize the complete physical groups, not
        # just active elements. Keep the independent register-read witnesses.
        "vl8re8.v v8,(s4)", "vl8re8.v v16,(s5)", "vl8re8.v v24,(s6)",
        "csrr t0,vlenb", "li t1,16", "bne t0,t1,failed",
        "vsetivli zero,2,e64,m1,tu,mu",
        "witness_0:", "vmv.x.s t2,v8", "witness_1:", "vmv.x.s t2,v16",
        "ld s1,0(s5)", "li a0,1",
    ]
    if public_edges:
        lines += ["la s9,public_index", "la s10,public_index16"]
    vlmax = int(128 * lmul / sew)
    mask_loaded = None
    old_config = None
    for i, (op, vl, tail, mask, start) in enumerate(cases):
        config = (vl, tail, mask)
        if config != old_config:
            lines += vtype(sew, lmul, vl, tail, mask)
            old_config = config
        carry = explicit_mask(op)
        if mask_loaded != carry:
            lines += [f"vl1re8.v v0,({'s7' if carry else 's8'})"]
            mask_loaded = carry
        name = op.split()[0]
        gather = name in ("vrgather.vv", "vrgatherei16.vv")
        if gather:
            # The index register is public and identical in the two runs.
            if public_edges:
                base = "s9" if name == "vrgather.vv" else "s10"
                lines += [f"vl8re8.v v16,({base})"]
            else:
                lines += vtype(16, Fraction(8), 64, "tu", "mu")
                if name == "vrgather.vv":
                    lines += vtype(sew, lmul, vlmax, "tu", "mu")
                lines += ["vmv.v.i v16,0"] + vtype(sew, lmul, vl, tail, mask)
            op = op.replace(",v4", ",v16")
        elif public_edges and name in PUBLIC_INDEX_FORMS:
            controls = index_pattern(vlmax, 64)
            # Rotate across the matrix so that it exercises all five
            # controls. The fixed and varied programs use the same ones.
            control = controls[(i // 2) % len(controls)]
            lines += [f"li a1,0x{control:016x}"]
        if name.startswith("vfslide"):
            lines += [f"fmv.{'w' if sew == 32 else 'd'}.x fa0,s1"]
        if start:
            lines += ["csrwi vstart,1"]
        lines += [f"case_{i}:", op]
        if start:
            lines += ["csrr t0,vstart", "bnez t0,failed"]
        if gather:
            lines += ["vl8re8.v v16,(s5)"]
    lines += [
        "li a0,1", "j report", ".balign 4", "failed:", "li a0,3", "report:",
        "la t0,tohost", "sw a0,0(t0)", "j report", '.section .data,"aw"', ".balign 16",
    ]
    rng = random.Random(SEED)
    for label, size in (("source_a", 16), ("source_b", 16), ("source_c", 16), ("carry", 2), ("mask", 2)):
        lines.append(label + ":")
        words = (0x5555555555555555 for _ in range(size)) if label == "mask" else (
            rng.getrandbits(64) if varied else 0 for _ in range(size))
        lines.extend(f".dword 0x{x:016x}" for x in words)
    if public_edges:
        for label, eew in (("public_index", sew), ("public_index16", 16)):
            lines.append(label + ":")
            values = index_pattern(vlmax, eew)
            raw = b"".join(values[i % len(values)].to_bytes(eew // 8, "little")
                           for i in range(1024 // eew))
            lines.extend(f".dword 0x{int.from_bytes(raw[i:i + 8], 'little'):016x}"
                         for i in range(0, len(raw), 8))
    lines += ['.section .tohost,"aw"', ".balign 8", ".globl tohost", "tohost: .dword 0"]
    return "\n".join(lines) + "\n"


def decode(lines, symbols, count):
    target = {symbols[f"case_{i}"] for i in range(count)}
    witness = {symbols["witness_0"], symbols["witness_1"]}
    retire, stages, operands = [], [], {}
    seen = defaultdict(list)
    for line in lines:
        if line.startswith("[TIMING_STAGE]"):
            match = STAGE.fullmatch(line)
            if match is None:
                raise ValueError("Malformed stage trace")
            kind, cycle, pc = match.groups()
            pc = int(pc, 16)
            if pc in target:
                stages.append((pc, kind, int(cycle)))
                seen[pc].append((kind, int(cycle)))
        elif line.startswith("[RETIRE] "):
            fields = dict(f.split("=", 1) for f in line.split()[1:])
            pc = int(fields["pc"], 16)
            retire.append((pc, int(fields["inst"], 16), int(fields["cycle"])))
            if pc in witness:
                if pc in operands:
                    raise ValueError("Duplicate operand witness")
                operands[pc] = int(fields["rd_data"], 16)
    if set(operands) != witness:
        raise ValueError("Missing operand witness")
    if {pc for pc, _, _ in retire} & target != target or sum(pc in target for pc, _, _ in retire) != count:
        raise ValueError("Missing or duplicate matrix retirement")
    wb = {pc: cycle for pc, _, cycle in retire if pc in target}
    for pc in target:
        events = dict(seen[pc])
        if (len(seen[pc]) != 4 or events.keys() != {"ID", "EX", "VEC_DONE", "MEM"} or
                not events["ID"] <= events["EX"] <= events["VEC_DONE"] <= events["MEM"] <= wb[pc]):
            raise ValueError("Missing, extra or unordered accepted vector stage events")
    return retire, stages, operands


def take_trace(simulator, rom, prefix, source, directory, name, flags, count):
    asm = directory / f"{name}.S"
    elf = directory / f"{name}.elf"
    raw = directory / f"{name}.bin"
    hexfile = directory / f"{name}.hex"
    log = directory / f"{name}.log"
    asm.write_text(source)
    subprocess.run(
        [prefix + "gcc", "-march=rv64imafdc_zve64d_zvbb_zicsr", "-mabi=lp64", "-nostdlib", "-mno-relax",
         "-T", str(ROOT / "tb/sw/directed/rv64_arch.ld"), asm, "-o", elf], check=True)
    subprocess.run([prefix + "objcopy", "-O", "binary", elf, raw], check=True)
    names = subprocess.check_output([prefix + "nm", elf], text=True)
    symbols = {name: int(addr, 16) for addr, _, name in (line.split() for line in names.splitlines())
               if name in ("tohost",) or CASE_SYMBOL.fullmatch(name)}
    with hexfile.open("w") as stream:
        subprocess.run(["python3", str(ROOT / "tools/bin2hex.py"), "8", raw], stdout=stream, check=True)
    with log.open("w") as stream:
        sim = subprocess.run(
            [simulator, rom, hexfile, str(1_000_000 + 6_000 * count), "+TRACE_TIMING_STAGES", "+TRACE_RETIRE", *flags],
            env=dict(os.environ, DBG_ADDR=str(symbols["tohost"])),
            stdout=stream, stderr=subprocess.STDOUT, timeout=150)
    lines = log.read_text().splitlines()
    if sim.returncode or "test success!" not in lines:
        raise ValueError(f"No passing completion marker in {log}")
    issue = check_schedule(flags, lines)
    if issue:
        raise ValueError(issue)
    return symbols, decode(lines, symbols, count)


def check_pair(fixed, varied):
    sym_a, (retire_a, stages_a, data_a) = fixed
    sym_b, (retire_b, stages_b, data_b) = varied
    if sym_a != sym_b:
        raise ValueError("Operand stream changed the symbol map")
    if set(data_a) != set(data_b) or not data_a or any(data_a[k] == data_b[k] for k in data_a):
        raise ValueError("Both operand witnesses must vary")
    for name, a, b in (("Retirement", retire_a, retire_b), ("Accepted stage", stages_a, stages_b)):
        for fa, fb in zip_longest(a, b):
            if fa != fb:
                raise ValueError(f"{name} trace differs: {fa} versus {fb}")


def run_geometry(args, geometry):
    sew, lmul = geometry
    name = geometry_label(sew, lmul)
    out = args.output / name
    out.mkdir(parents=True, exist_ok=True)
    result = []
    cases = list(shape_cases(sew, lmul, args.public_edges))
    (out / "cases.json").write_text(json.dumps(cases, indent=2) + "\n")
    for i in range(0, len(cases), args.batch_size):
        batch = cases[i:i + args.batch_size]
        sub = out / f"batch-{i:05d}"
        sub.mkdir(exist_ok=True)
        try:
            traces = [take_trace(args.simulator, args.rom, args.prefix, program(sew, lmul, batch, varied, args.public_edges),
                                 sub, label, args.sim_arg, len(batch))
                      for varied, label in ((False, "fixed"), (True, "varied"))]
            check_pair(*traces)
            result.append({"offset": i, "cases": len(batch), "pass": True})
            if not args.keep_logs:
                for logfile in sub.glob("*.log"):
                    logfile.unlink()
        except (KeyError, ValueError, subprocess.SubprocessError) as exc:
            result.append({"offset": i, "cases": len(batch), "pass": False, "reason": str(exc)})
            print(f"ZVKT_MATRIX_BLOCKED {name} offset={i}: {exc}", flush=True)
            break
    processed = sum(x["cases"] for x in result if x["pass"])
    print(f"ZVKT_MATRIX_GEOMETRY {name}: {processed}/{len(cases)} matched", flush=True)
    return {"geometry": name, "cases": len(cases), "matched": processed, "batches": result}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("simulator")
    parser.add_argument("rom")
    parser.add_argument("output", type=Path)
    parser.add_argument("--prefix", default="riscv64-unknown-elf-")
    parser.add_argument("--sim-arg", action="append", default=[])
    parser.add_argument("--geometry", action="append", default=[], metavar="e8-m1")
    parser.add_argument("--jobs", type=int, choices=range(1, 9), default=4)
    parser.add_argument("--batch-size", type=int, choices=range(250, 2001), default=1250, metavar="250..2000")
    parser.add_argument("--keep-logs", action="store_true")
    parser.add_argument("--public-edges", action="store_true",
                        help="check gather and slide timing at public boundary indices/offsets")
    args = parser.parse_args()
    available = {geometry_label(*g) for g in GEOMETRIES}
    if set(args.geometry) - available:
        parser.error("Unknown or unsupported geometry")
    shapes = [g for g in GEOMETRIES if not args.geometry or geometry_label(*g) in args.geometry]
    args.output.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        summary = list(pool.map(lambda g: run_geometry(args, g), shapes))
    (args.output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    matched = sum(item["matched"] for item in summary)
    count = sum(item["cases"] for item in summary)
    print(f"ZVKT_MATRIX_RESULT: {matched}/{count} cases across {len(summary)} geometries")
    if matched != count:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
