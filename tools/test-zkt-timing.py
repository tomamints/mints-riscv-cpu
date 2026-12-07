#!/usr/bin/env python3
"""Compare sampled Zkt or Zvkt retirement timing for two operand streams."""

import argparse
import os
from pathlib import Path
import random
import subprocess
from collections import Counter
from fractions import Fraction
from itertools import zip_longest

from ram_shim_evidence import check_schedule
from register_chain_timing import SCALAR as SCALAR_CHAIN, VECTOR as VECTOR_CHAIN
from register_chain_timing import chain_program, check_chain_results, sail_register_writes
from timing_stage_evidence import check_public_redirects, check_stages, parse_stages
from zvkt_vector_scope import check_vector_forms
from zkt_scalar_scope import SCALAR_ZKT, EXTRA_SCALAR, validate_scalar_scope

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
ZICOND = [f"czero.{cond} t0,s0,s1" for cond in ("eqz", "nez")]
VECTOR = (
    [f"{op}.vv v24,v8,v16" for op in "vadd vsub vand vor vxor vsll vsrl vsra".split()]
    + ["vrsub.vx v24,v8,s1", "vslidedown.vi v24,v8,1"]
    + ["vslide1up.vx v24,v8,s1", "vslide1down.vx v24,v8,s1"]
    + [f"{op}.vv v24,v8,v16" for op in "vandn vrol vror vwsll".split()]
    + [f"{op}.v v24,v8" for op in "vbrev vbrev8 vrev8 vclz vctz vcpop".split()]
    + ["vror.vi v24,v8,37"]
    + [f"{op}.vx v24,v8,s1" for op in
       "vadd vsub vand vor vxor vsll vsrl vsra vandn vrol vror".split()]
    + [f"{op}.vi v24,v8,3" for op in "vadd vand vor vxor vsll vsrl vsra vrsub".split()]
    + [f"{op}.vv v24,v8,v16" for op in "vmul vmulh vmulhu vmulhsu".split()]
    + [f"{op}.vx v24,v8,s1" for op in "vmul vmulh vmulhu vmulhsu".split()]
    + [f"{op}.{form} v24,{src}" for op in "vmacc vmadd vnmsac vnmsub".split()
       for form, src in (("vv", "v16,v8"), ("vx", "s1,v8"))]
    # e8,m4 uses v8-v15 for the twice-wide source and v16-v19 for WV counts.
    + [f"{op}.{form} v24,v8,{count}" for op in ("vnsrl", "vnsra")
       for form, count in (("wv", "v16"), ("wx", "s1"), ("wi", "7"))]
)
VECTOR_WIDE = (
    [f"{op}.{form} v24,v8,{src}" for op in "vwadd vwaddu vwsub vwsubu".split()
     for form, src in (("vv", "v16"), ("vx", "s1"), ("wv", "v16"), ("wx", "s1"))]
    + [f"{op}.{form} v24,v8,{src}" for op in "vwmul vwmulu vwmulsu".split()
       for form, src in (("vv", "v16"), ("vx", "s1"))]
    + [f"{op}.{form} v24,{src}" for op in "vwmacc vwmaccu vwmaccsu".split()
       for form, src in (("vv", "v16,v8"), ("vx", "s1,v8"))]
    + ["vwmaccus.vx v24,s1,v8", "vwsll.vx v24,v8,s1", "vwsll.vi v24,v8,7"]
)
VECTOR_UNMASKED = (
    [f"{op}.mm v24,v8,v16" for op in
     "vmand vmnand vmandn vmxor vmor vmnor vmorn vmxnor".split()]
    + ["vmv.s.x v24,s1", "vmv.v.v v24,v8", "vmv.v.x v24,s1"]
    + [f"vmerge.{form} v24,v8,{src},v0" for form, src in (("vvm", "v16"), ("vxm", "s1"), ("vim", "3"))]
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
# Unlike v0.t, explicit v0 is an instruction data operand here.
VECTOR_MASK_DATA = [op for op in VECTOR_CARRY + VECTOR_UNMASKED if op.endswith(",v0")]
# Additional forms from Zvkt's compare, copy, permute and slide groups.
VECTOR_COMPARE = (
    [f"{op}.vv v24,v8,v16" for op in "vmseq vmsne vmslt vmsltu vmsle vmsleu".split()]
    + [f"{op}.vx v24,v8,s1" for op in "vmseq vmsne vmslt vmsltu vmsle vmsleu vmsgt vmsgtu".split()]
    + [f"{op}.vi v24,v8,0" for op in "vmseq vmsne vmsle vmsleu vmsgt vmsgtu".split()]
)
VECTOR_PERMUTE = [
    "vrgather.vi v24,v8,1", "vrgather.vx v24,v8,a1", "vrgather.vv v24,v8,v4",
    "vslideup.vi v24,v8,1", "vslideup.vx v24,v8,a1", "vslidedown.vx v24,v8,a1",
]
ENCODED_CONSTANT = {"lui", "auipc", "c.lui", "c.nop", "vmv.v.i"}
INACTIVE_EXPECTED = {"vadd.vv": 12, "vand.vv": 5, "vxor.vv": 2, "vmul.vv": 35}
RESTART_OPS = [
    "vadd.vv v24,v8,v16", "vsub.vx v24,v8,s1", "vsll.vx v24,v8,s1",
    "vmul.vv v24,v8,v16", "vslide1down.vx v24,v8,s1", "vandn.vv v24,v8,v16",
]
GEOMETRY_OPS = [f"{op}.vv v24,v8,v16" for op in ("vadd", "vandn", "vmul")]


def parse_lmul(value):
    if value in ("1", "2", "4", "8"):
        return Fraction(int(value))
    if value in ("mf2", "mf4", "mf8"):
        return Fraction(1, int(value[-1]))
    raise argparse.ArgumentTypeError("LMUL requires 1, 2, 4, 8, mf2, mf4, or mf8")


ITERATIONS = 64
MASK = (1 << 64) - 1


def scalar_encoding(op, register_case, max_shifts):
    name, space, operands_text = op.partition(" ")
    if not space:
        return op
    operands = operands_text.split(",")
    if operands[0] == "t0" and register_case != "distinct":
        operands[0] = {"source1": "s0", "source2": "s1", "discard": "x0"}[register_case]
    if max_shifts:
        left = name.removeprefix("c.")
        if left in ("slli", "srli", "srai", "rori"):
            operands[-1] = "63"
        elif left in ("slliw", "srliw", "sraiw", "roriw"):
            operands[-1] = "31"
    return name + " " + ",".join(operands)


def operand_result_can_change(op):
    name, _, operands = op.partition(" ")
    return name not in ENCODED_CONSTANT and operands.split(",")[0] != "x0"


def operands(varied: bool, iterations: int, seed=23):
    if not varied:
        return [(0, 0)] * iterations
    rng = random.Random(seed)
    corners = [0, 1, 31, 32, 63, 64, 1 << 31, 1 << 63, MASK,
               0x5555555555555555, 0xAAAAAAAAAAAAAAAA]
    pairs = [(x, corners[-1 - i]) for i, x in enumerate(corners)]
    return pairs + [(rng.getrandbits(64), rng.getrandbits(64))
                    for _ in range(iterations - len(pairs))]


def program(ops, varied, vector_int, sew, iterations, *, adjust_wide=True, lmul=4, vl=None,
            tail="tu", mask="mu", seed=23, mask_bits=0x5555555555555555, inactive_only=None,
            dependencies=False, restart=False, geometry=False, register_case="distinct", redirects=False,
            mask_data=False):
    fp_slide = any(op.startswith("vfslide") for op in ops)
    def vtype(width, multiplier, count=None, *, setup=False):
        policies = "tu,mu" if setup else f"{tail},{mask}"
        ratio = Fraction(multiplier)
        group = f"m{ratio.numerator}" if ratio.denominator == 1 else f"mf{ratio.denominator}"
        config = f"e{width},{group},{policies}"
        if count is None:
            return [f"vsetvli t0,zero,{config}"]
        if count <= 31:
            return [f"vsetivli t0,{count},{config}"]
        return [f"li t0,{count}", f"vsetvli t0,t0,{config}"]

    lines = [
        ".option norvc", ".option norelax", '.section .text.init,"ax"',
        ".globl _start", "_start:", "la t0, failed", "csrw mtvec,t0",
        "la a2,inputs", f"li a3,{iterations}",
    ]
    if vector_int:
        lines += [
            f"li t0,{0x6200 if fp_slide else 0x200:#x}", "csrs mstatus,t0",
            "vsetivli zero,2,e64,m1,tu,mu", f"li t0,{mask_bits:#x}", "vmv.v.x v0,t0",
        ] + vtype(sew, lmul)
    # A gather index or slide amount is control, not varied data.
    if any("a1" in op for op in ops):
        lines += ["li a1,1"]
    if restart:
        lines += ["li a4,1"]
    use_public_alias = not vector_int and register_case != "distinct"
    lines += ["loop:", "ld a0,0(a2)", "ld a5,8(a2)" if use_public_alias else "ld s1,8(a2)"]
    if mask_data:
        # Vary only v0. Hold ordinary source values constant, including the
        # lane adjacent to the one inspected by the vmerge.vi result read.
        lines += ["vsetivli zero,2,e64,m1,tu,mu", "vmv.v.x v0,s1", "li s1,0"]
        lines += vtype(sew, lmul, setup=True)
        lines += ["vmv.v.i v16,0"] + vtype(sew, lmul, vl)
    elif inactive_only:
        # Build equal active lanes. Independently observe the excluded input
        # lane before the operation so unchanged test data cannot pass.
        lines += vtype(sew, lmul, setup=True)
        if inactive_only == "tail":
            lines += ["vmv.v.x v8,a0", "vmv.v.x v16,s1"]
            lines += vtype(sew, lmul, vl, setup=True)
            lines += ["vmv.v.i v8,5", "vmv.v.i v16,7"]
            observed_lane = vl
        else:
            lines += ["vmv.v.i v8,5", "vmv.v.i v16,7"]
            lines += vtype(sew, lmul, vl, setup=True)
            lines += ["vmv.v.x v8,a0", "vmv.v.x v16,s1",
                      "vmerge.vim v8,v8,5,v0", "vmerge.vim v16,v16,7,v0"]
            observed_lane = 2  # The probe uses a fixed control mask with lane 2 clear.
        lines += vtype(sew, lmul, setup=True)
        for name, reg in (("a", 8), ("b", 16)):
            lines += [f"vslidedown.vi v4,v{reg},{observed_lane}", f"inactive_{name}:", "vmv.x.s t0,v4"]
        lines += vtype(sew, lmul, vl)
    elif vector_int:
        # Populate inactive/tail source elements with the same varying data,
        # then hold the tested operation's VL and mask fixed across the pair.
        if vl is not None:
            lines += vtype(sew, lmul)
        lines += ["vmv.v.x v8,a0", "vmv.v.x v16,s1"]
        if vl is not None:
            lines += vtype(sew, lmul, vl)
        if geometry:
            expected_vl = vl if vl is not None else 128 * lmul // sew
            lines += ["csrr t0,vl", f"li t1,{expected_vl}", "bne t0,t1,failed"]
    for i, op in enumerate(ops):
        # Keep the encoded registers and control flow identical in the two runs.
        if vector_int:
            if mask_data:
                # All-ones plus carry toggles carry-out. Zero minus a
                # borrow-in toggles borrow-out. Both are observable.
                fill = 0 if op.startswith(("vmsbc", "vsbc")) else -1
                lines += [f"vmv.v.i v8,{fill}"]
            widen = adjust_wide and op.startswith(("vwsll", "vwadd", "vwsub", "vwmul", "vwmacc"))
            if op.startswith("vrgather.vv"):
                lines += ["vmv.v.i v4,1"]
            if op.startswith("vrgatherei16"):
                # Fill all possible index registers with a fixed in-range index,
                # wider than any index EMUL used by this configuration.
                lines += vtype(16, 8) + ["vmv.v.i v16,1"] + vtype(sew, lmul, vl)
            if op.startswith("vfslide"):
                lines += [f"fmv.{'w' if sew == 32 else 'd'}.x fa0,s1"]
            if op.startswith("vmv.x.s"):
                lines += [f"check_{i}:", f"result_{i}:", op]
                continue
            if restart:
                lines += ["csrw vstart,a4"]
            lines += [f"check_{i}:", op]
            if restart:
                lines += ["csrr t1,vstart", "bnez t1,failed"]
            if widen:
                lines += vtype(2 * sew, 2 * lmul)
            if restart or op.startswith(("vmerge.vim", "vslideup")):
                # vmerge.vim selects the constant at lane 0. Slide-up also leaves lane 0 unchanged.
                lines += ["vslidedown.vi v4,v24,1", f"result_{i}:", "vmv.x.s t0,v4"]
            else:
                lines += [f"result_{i}:", "vmv.x.s t0,v24"]
            if widen:
                lines += vtype(sew, lmul, vl)
            if op.startswith("vrgatherei16"):
                lines += vtype(sew, lmul) + ["vmv.v.x v16,s1"] + vtype(sew, lmul, vl)
        else:
            if use_public_alias:
                lines += ["addi s1,a5,0"]
            lines += ["addi s0,a0,0"]
            if redirects:
                # The loop counter is public. Taken and fall-through paths
                # meet at the first instruction of the next I-cache block.
                lines += ["andi t3,a3,1", ".option push", ".option rvc", ".balign 64",
                          ".option pop", ".rept 14", "nop", ".endr",
                          f"public_branch_{i}:", f"beq t3,zero,check_{i}", "nop"]
            lines += [".option push", ".option rvc" if op.startswith("c.") else ".option norvc",
                      f"check_{i}:", op, ".option pop"]
            if dependencies:
                rd = op.split(maxsplit=1)[1].split(",")[0] if " " in op else "x0"
                lines += [f"add t1,{rd},a0", "xor t2,t1,s1"]
    lines += [
        "addi a2,a2,16", "addi a3,a3,-1", "bnez a3,loop",
        "li a0,1", "j report", ".balign 4", "failed:", "li a0,3",
        "report:", "la t0,tohost", "sw a0,0(t0)", "j report",
        '.section .data,"aw"', ".balign 8", "inputs:",
    ]
    inputs = [(0, MASK if varied else 0)] * iterations if mask_data else operands(varied, iterations, seed)
    lines.extend(f".dword 0x{a:016x},0x{b:016x}" for a, b in inputs)
    lines += ['.section .tohost,"aw"', ".balign 8", ".globl tohost", "tohost: .dword 0"]
    return "\n".join(lines) + "\n"


def run(args, ops, name, varied, *, adjust_wide=True, source=None):
    base = args.output / name
    asm, elf, binary, mem, log = (base.with_suffix(s)
                                  for s in (".S", ".elf", ".bin", ".hex", ".log"))
    asm.write_text(source if source is not None else program(ops, varied, args.vector_int, args.vector_sew, args.iterations,
                           adjust_wide=adjust_wide, lmul=args.vector_lmul, vl=args.vector_vl,
                           tail=args.vector_tail, mask=args.vector_mask, seed=args.operand_seed,
                           mask_bits=(0x3333333333333333 if args.vector_supplement or args.vector_inactive_only or args.vector_restart
                                      else 0x5555555555555555),
                           inactive_only=args.vector_inactive_only, dependencies=args.scalar_dependencies,
                           restart=args.vector_restart, geometry=args.vector_geometry,
                           register_case=args.scalar_registers, redirects=args.scalar_redirects,
                           mask_data=args.vector_mask_data))
    fp_slide = any(op.startswith("vfslide") for op in ops)
    march = "rv64imafdc" if fp_slide else "rv64imac"
    march += "_zicsr_zicond" + ("_zbb" if args.bitmanip else "")
    if args.vector_int:
        march += "_zve64d_zvbb" if fp_slide else "_zve64x_zvbb"
    subprocess.run([args.prefix + "gcc", f"-march={march}", "-mabi=lp64",
                    "-nostdlib", "-mno-relax", "-T", "tb/sw/directed/rv64_arch.ld",
                    asm, "-o", elf], check=True)
    subprocess.run([args.prefix + "objcopy", "-O", "binary", elf, binary], check=True)
    names = subprocess.check_output([args.prefix + "nm", elf], text=True)
    symbols = {sym: int(pc, 16) for pc, _, sym in map(str.split, names.splitlines())
               if sym == "tohost" or sym.startswith(("check_", "result_", "inactive_", "public_branch_", "guard_"))}
    with mem.open("w") as out:
        subprocess.run(["python3", "tools/bin2hex.py", "8", binary], stdout=out, check=True)
    sim_args = ["+TRACE_RETIRE"]
    if args.stages:
        sim_args.append("+TRACE_TIMING_STAGES")
    if args.scalar_redirects:
        sim_args.append("+TRACE_BRANCH_FRONTEND")
    with log.open("w") as out:
        max_cycles = 2_000_000 + 1024 * len(ops) * args.iterations if args.vector_int else 1_000_000
        code = subprocess.run(
            [args.simulator, args.rom, mem, str(max_cycles), *sim_args, *args.sim_arg],
            env=dict(os.environ, DBG_ADDR=str(symbols["tohost"])),
            stdout=out, stderr=subprocess.STDOUT, timeout=600 if args.vector_int else 60)
    log_text = log.read_text()
    if code.returncode or "test success!" not in log_text:
        raise SystemExit(f"No passing test marker in {log}")
    lines = log_text.splitlines()
    reason = check_schedule(args.sim_arg, lines)
    if reason:
        raise SystemExit(f"{log}: {reason}")
    trace = []
    for line in lines:
        if line.startswith("[RETIRE] "):
            event = dict(field.split("=") for field in line.split()[1:])
            trace.append((int(event["pc"], 16), int(event["inst"], 16),
                          int(event["cycle"]), int(event["rd_data"], 16)))
    return symbols, trace, parse_stages(lines) if args.stages else []



def compare_widening_timing(args):
    # Same instructions and PCs except for the add/sub opcodes. Read
    # the low byte for both forms here so the timing probe doesn't
    # change vtype (directed tests separately check the full result).
    narrow = ["vadd.vv v24,v8,v16", "vsub.vx v24,v8,s1,v0.t"]
    wide = ["vwaddu.vv v24,v8,v16", "vwsub.vx v24,v8,s1,v0.t"]
    base_syms, base, _ = run(args, narrow, "widen-control", True, adjust_wide=False)
    wide_syms, extended, _ = run(args, wide, "widen-candidate", True, adjust_wide=False)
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
    if count != Counter({pc: args.iterations for pc in targets}):
        raise SystemExit(f"Missing widen timing samples: {count}")
    print(f"VWIDE_TIMING_PASS: {sum(count.values())} matched add/sub retirements")


def check_trace(ops, iterations, vector_int, symbols, fixed, varied_symbols, varied, *, inactive_only=False):
    if symbols != varied_symbols or not fixed:
        raise SystemExit("Symbol map changed or no retirement trace")
    hits, observed_hits, changed = Counter(), Counter(), Counter()
    target = {symbols[f"check_{i}"]: op for i, op in enumerate(ops)}
    observed_pc = {symbols[f"result_{i}"]: pc for i, pc in enumerate(target)} if vector_int else {
        pc: pc for pc in target}
    inactive_pcs = {symbols[f"inactive_{name}"] for name in ("a", "b")} if inactive_only else set()
    inactive_hits, inactive_changed = Counter(), Counter()
    for a, b in zip_longest(fixed, varied):
        if a is None or b is None or a[:3] != b[:3]:
            raise SystemExit(f"Retirement timing or instruction sequence changed: {a} vs {b}")
        pc = a[0]
        if pc in target:
            hits[pc] += 1
        if pc in observed_pc:
            observed_hits[observed_pc[pc]] += 1
            if inactive_only:
                expected = INACTIVE_EXPECTED[target[observed_pc[pc]].split()[0]]
                if (a[3], b[3]) != (expected, expected):
                    raise SystemExit("Unexpected active result in the inactive-operand test")
            changed[observed_pc[pc]] += a[3] != b[3]
        if pc in inactive_pcs:
            inactive_hits[pc] += 1
            inactive_changed[pc] += a[3] != b[3]
    for pc, op in target.items():
        if hits[pc] != iterations:
            raise SystemExit(f"{op} retired {hits[pc]} rather than {iterations} times")
        if observed_hits[pc] != iterations:
            raise SystemExit(f"{op} had {observed_hits[pc]} result samples rather than {iterations}")
        if not inactive_only and operand_result_can_change(op) and not changed[pc]:
            raise SystemExit(f"Test did not exercise differing results for {op}")
    if inactive_only and any(inactive_hits[pc] != iterations or not inactive_changed[pc] for pc in inactive_pcs):
        raise SystemExit("The isolated inactive source elements were not observed to vary")


def vector_ops(sew, supplement=False):
    if supplement:
        maskable = VECTOR_COMPARE + VECTOR_PERMUTE + ["vrgatherei16.vv v24,v8,v16"]
        if sew in (32, 64):
            maskable += [f"vfslide1{direction}.vf v24,v8,fa0" for direction in ("up", "down")]
        unmasked = ["vmv.v.i v24,1", "vmv.x.s t0,v8"]
    else:
        if sew == 64:
            maskable = [op for op in VECTOR if not op.startswith(("vwsll", "vnsr"))]
        else:
            maskable = VECTOR + VECTOR_WIDE
        maskable += [f"v{signed}ext.vf{factor} v24,v8" for signed in ("s", "z")
                     for factor in (2, 4, 8) if sew >= factor * 8]
        unmasked = VECTOR_CARRY + VECTOR_UNMASKED + [f"vmv{n}r.v v24,v8" for n in (1, 2, 4, 8)]
    return maskable + [f"{op},v0.t" for op in maskable] + unmasked


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("simulator")
    parser.add_argument("rom")
    parser.add_argument("output", type=Path)
    parser.add_argument("--sail-config", type=Path, help="also check register-chain values using this Sail config")
    parser.add_argument("--sail", default="sail_riscv_sim")
    parser.add_argument("--prefix", default="riscv64-unknown-elf-")
    parser.add_argument("--bitmanip", action="store_true")
    parser.add_argument("--stages", action="store_true", help="also require accepted ID, EX and MEM event timestamps")
    parser.add_argument("--register-chain", action="store_true",
                        help="compare adjacent producers and consumers using the live register file")
    parser.add_argument("--scalar-dependencies", action="store_true", help="consume each scalar result through a dependent pair")
    parser.add_argument("--scalar-registers", choices=("distinct", "source1", "source2", "discard"),
                        default="distinct", help="sample scalar rd aliases; compressed forms retain their legal operands")
    parser.add_argument("--scalar-max-shifts", action="store_true", help="select largest legal immediate shift amounts")
    parser.add_argument("--scalar-redirects", action="store_true",
                        help="exercise public alternating branches at I-cache block boundaries")

    parser.add_argument("--vector-int", action="store_true")
    parser.add_argument("--vector-supplement", action="store_true", help="sample additional compare, gather, slide and move forms")
    parser.add_argument("--vector-geometry", action="store_true", help="sample supported register-group and length boundaries")
    parser.add_argument("--vector-restart", action="store_true", help="check selected forms starting at vstart=1")
    parser.add_argument("--vector-inactive-only", choices=("tail", "mask"),
                        help="vary only tail or masked values in selected add, logical and multiply forms")
    parser.add_argument("--vector-mask-data", action="store_true",
                        help="vary only explicit v0 carry, borrow and merge operands, not v0.t masking")
    parser.add_argument("--vector-tail", choices=("tu", "ta"), default="tu")
    parser.add_argument("--vector-mask", choices=("mu", "ma"), default="mu")
    parser.add_argument("--operand-seed", type=int, default=23)
    parser.add_argument("--vector-sew", type=int, choices=(8, 16, 32, 64), default=8)
    parser.add_argument("--vector-lmul", type=parse_lmul, default=4, metavar="{1,2,4,8,mf2,mf4,mf8}")
    parser.add_argument("--vector-vl", type=int, help="fixed VL for VLEN=128; default is VLMAX")
    parser.add_argument("--iterations", type=int, choices=range(16, ITERATIONS + 1), default=ITERATIONS,
                        metavar="16..64")
    parser.add_argument("--sim-arg", action="append", default=[])
    args = parser.parse_args()
    if args.sail_config is not None and not args.register_chain:
        parser.error("--sail-config requires --register-chain")
    min_vl = 1 if args.vector_geometry else 2
    if args.vector_vl is not None and (not args.vector_int or
            not min_vl <= args.vector_vl <= 128 * args.vector_lmul // args.vector_sew):
        parser.error(f"--vector-vl requires --vector-int and must be between {min_vl} and VLMAX")
    if not args.vector_geometry and args.vector_lmul not in (1, 2, 4):
        parser.error("fractional and m8 layouts are available through --vector-geometry")
    if args.vector_geometry and (
            not args.vector_int or args.vector_supplement or args.vector_inactive_only or args.vector_restart
            or args.vector_sew > min(64, 64 * args.vector_lmul)):
        parser.error("--vector-geometry needs an applicable SEW/LMUL pair and no other vector probe mode")
    if not args.vector_int and (args.vector_lmul != 4 or args.vector_supplement or
                                args.vector_tail != "tu" or args.vector_mask != "mu"):
        parser.error("vector options require --vector-int")
    if args.scalar_redirects and (args.vector_int or not args.stages):
        parser.error("--scalar-redirects requires a scalar --stages probe")
    vlmax = 128 * args.vector_lmul // args.vector_sew
    if args.vector_inactive_only and (
            not args.vector_int or args.vector_supplement or args.vector_vl is None
            or (args.vector_inactive_only == "tail" and not args.vector_vl < min(vlmax, 32))
            or (args.vector_inactive_only == "mask" and args.vector_vl != 3)):
        parser.error("inactive probe needs a short fixed VL for tail, or VL=3 for masking, and no supplement")
    if args.vector_int and (args.scalar_dependencies or args.scalar_max_shifts or args.scalar_registers != "distinct"):
        parser.error("scalar register, shift and dependency options cannot be used with vector probes")
    if args.vector_restart and (not args.vector_int or args.vector_vl != 3
                               or args.vector_supplement or args.vector_inactive_only):
        parser.error("--vector-restart requires --vector-int --vector-vl 3 and no other vector probe mode")
    if args.vector_mask_data and (
            not args.vector_int or args.vector_vl is None or args.vector_geometry or
            args.vector_supplement or args.vector_inactive_only or args.vector_restart):
        parser.error("explicit v0 data probe needs fixed VL and no other vector probe mode")
    if args.register_chain:
        if not args.stages or args.scalar_dependencies or args.scalar_redirects or args.scalar_max_shifts or \
                args.scalar_registers != "distinct" or args.vector_supplement or args.vector_geometry or \
                args.vector_restart or args.vector_inactive_only or args.vector_mask_data or \
                args.vector_vl is not None or args.vector_tail != "tu" or args.vector_mask != "mu":
            parser.error("--register-chain requires --stages and has its own dependency and control conditions")
        if args.vector_int and vlmax < 4:
            parser.error("--register-chain needs at least four vector elements")
        if not args.vector_int and not args.bitmanip:
            parser.error("the scalar register chain needs --bitmanip")
    args.output.mkdir(parents=True, exist_ok=True)
    if args.register_chain:
        ops = VECTOR_CHAIN if args.vector_int else SCALAR_CHAIN
    elif args.vector_mask_data:
        ops = VECTOR_MASK_DATA
    elif args.vector_inactive_only:
        suffix = ",v0.t" if args.vector_inactive_only == "mask" else ""
        ops = [f"{mnemonic} v24,v8,v16{suffix}" for mnemonic in INACTIVE_EXPECTED]
    elif args.vector_restart or args.vector_geometry:
        sample = RESTART_OPS if args.vector_restart else GEOMETRY_OPS
        ops = sample + [f"{op},v0.t" for op in sample]
    elif args.vector_int:
        width = args.vector_sew
        forms = check_vector_forms(width, vector_ops(width) + vector_ops(width, True))
        print(f"ZVKT_SCOPE: e{width} {forms} applicable masked/unmasked forms across both probes")
        ops = vector_ops(width, args.vector_supplement)
    else:
        ops = BASE + COMPRESSED + ZICOND + (BITMANIP if args.bitmanip else [])
        validate_scalar_scope([op.split()[0] for op in ops], bitmanip=args.bitmanip)
        selected = sum(len(group) for key, group in SCALAR_ZKT.items() if key != "Zbb" or args.bitmanip)
        print(f"ZKT_SCOPE: {selected} applicable mnemonics and {len(EXTRA_SCALAR)} supplemental forms")
        ops = [scalar_encoding(op, args.scalar_registers, args.scalar_max_shifts) for op in ops]
    def replay(name, changed):
        source = None
        if args.register_chain:
            data = operands(changed, args.iterations, args.operand_seed)
            source = chain_program(args.vector_int, args.vector_sew, data, lmul=args.vector_lmul)
        observed = run(args, ops, name, changed, source=source)
        if args.register_chain:
            check_chain_results(args.vector_int, args.vector_sew, data, observed[0], observed[1])
            if args.sail_config is not None:
                log = args.output / f"{name}.sail.log"
                with log.open("w") as out:
                    result = subprocess.run(
                        [args.sail, "--config", args.sail_config, "--trace-instr", "--trace-gpr",
                         "--inst-limit", str(args.iterations * 80 + 300), args.output / f"{name}.elf"],
                        stdout=out, stderr=subprocess.STDOUT, timeout=30,
                    )
                lines = log.read_text().splitlines()
                if result.returncode or "SUCCESS" not in lines:
                    raise SystemExit(f"No Sail pass marker in {log}")
                check_chain_results(args.vector_int, args.vector_sew, data, observed[0], sail_register_writes(lines))
        return observed

    symbols, fixed, first_stages = replay("fixed", False)
    varied_symbols, varied, second_stages = replay("varied", True)
    if args.sail_config is not None:
        print("SAIL_REGISTER_CHAIN_PASS: both architectural value streams matched")
    check_trace(ops, args.iterations, args.vector_int, symbols, fixed, varied_symbols, varied,
                inactive_only=bool(args.vector_inactive_only))
    if args.stages:
        try:
            matched = check_stages(ops, symbols, args.iterations, args.vector_int, first_stages, second_stages, fixed)
        except ValueError as exc:
            raise SystemExit(str(exc))
        print(f"TIMING_STAGES_PASS: {matched} accepted stage events in each operand stream")
    if args.scalar_redirects:
        try:
            with (args.output / "fixed.log").open() as fixed_log, (args.output / "varied.log").open() as varied_log:
                branches, redirects, frontend = check_public_redirects(
                    symbols, len(ops), args.iterations, fixed_log, varied_log)
        except ValueError as exc:
            raise SystemExit(str(exc))
        print(f"PUBLIC_REDIRECT_TIMING_PASS: {branches} branch outcomes, {redirects} redirects, "
              f"{frontend} matched frontend events")
    label = (("ZVKT_REGISTER_CHAIN_PASS" if args.vector_int else "ZKT_REGISTER_CHAIN_PASS") if args.register_chain else
             "ZVKT_MASK_DATA_TIMING_PASS" if args.vector_mask_data else
             "ZVKT_INACTIVE_TIMING_PASS" if args.vector_inactive_only else
             "ZVKT_RESTART_TIMING_PASS" if args.vector_restart else
             "ZVKT_GEOMETRY_TIMING_PASS" if args.vector_geometry else
             "ZVKT_SLICE_TIMING_PASS" if args.vector_int else "ZKT_TIMING_PASS")
    print(f"{label}: {len(ops)} encodings × {args.iterations} pairs, "
          f"{len(fixed)} identical retirement timestamps")
    if (args.vector_int and not args.register_chain and not args.vector_supplement and not args.vector_geometry and args.vector_sew == 8 and
            args.vector_lmul == 4 and args.vector_vl is None and
            args.vector_tail == "tu" and args.vector_mask == "mu"):
        compare_widening_timing(args)


if __name__ == "__main__":
    main()
