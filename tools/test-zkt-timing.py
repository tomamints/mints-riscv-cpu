#!/usr/bin/env python3
"""Compare sampled Zkt or Zvkt retirement timing for two operand streams."""

import argparse
import os
from pathlib import Path
import random
import subprocess
from collections import Counter
from itertools import zip_longest

from ram_shim_evidence import check_schedule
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

ITERATIONS = 64
MASK = (1 << 64) - 1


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
            tail="tu", mask="mu", seed=23, mask_bits=0x5555555555555555, inactive_only=None):
    fp_slide = any(op.startswith("vfslide") for op in ops)
    def vtype(width, multiplier, count=None, *, setup=False):
        policies = "tu,mu" if setup else f"{tail},{mask}"
        config = f"e{width},m{multiplier},{policies}"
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
    lines += ["loop:", "ld a0,0(a2)", "ld s1,8(a2)"]
    if inactive_only:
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
    for i, op in enumerate(ops):
        # Keep the encoded registers and control flow identical in the two runs.
        if vector_int:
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
            lines += [f"check_{i}:", op]
            if widen:
                lines += vtype(2 * sew, 2 * lmul)
            if op.startswith(("vmerge.vim", "vslideup")):
                # vmerge.vim selects the constant at lane 0. Slide-up also leaves lane 0 unchanged.
                lines += ["vslidedown.vi v4,v24,1", f"result_{i}:", "vmv.x.s t0,v4"]
            else:
                lines += [f"result_{i}:", "vmv.x.s t0,v24"]
            if widen:
                lines += vtype(sew, lmul, vl)
            if op.startswith("vrgatherei16"):
                lines += vtype(sew, lmul) + ["vmv.v.x v16,s1"] + vtype(sew, lmul, vl)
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
    lines.extend(f".dword 0x{a:016x},0x{b:016x}" for a, b in operands(varied, iterations, seed))
    lines += ['.section .tohost,"aw"', ".balign 8", ".globl tohost", "tohost: .dword 0"]
    return "\n".join(lines) + "\n"


def run(args, ops, name, varied, *, adjust_wide=True):
    base = args.output / name
    asm, elf, binary, mem, log = (base.with_suffix(s)
                                  for s in (".S", ".elf", ".bin", ".hex", ".log"))
    asm.write_text(program(ops, varied, args.vector_int, args.vector_sew, args.iterations,
                           adjust_wide=adjust_wide, lmul=args.vector_lmul, vl=args.vector_vl,
                           tail=args.vector_tail, mask=args.vector_mask, seed=args.operand_seed,
                           mask_bits=(0x3333333333333333 if args.vector_supplement or args.vector_inactive_only
                                      else 0x5555555555555555),
                           inactive_only=args.vector_inactive_only))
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
               if sym == "tohost" or sym.startswith(("check_", "result_", "inactive_"))}
    with mem.open("w") as out:
        subprocess.run(["python3", "tools/bin2hex.py", "8", binary], stdout=out, check=True)
    with log.open("w") as out:
        max_cycles = 2_000_000 + 1024 * len(ops) * args.iterations if args.vector_int else 1_000_000
        code = subprocess.run(
            [args.simulator, args.rom, mem, str(max_cycles), "+TRACE_RETIRE", *args.sim_arg],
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
    return symbols, trace



def compare_widening_timing(args):
    # Same instructions and PCs except for the add/sub opcodes. Read
    # the low byte for both forms here so the timing probe doesn't
    # change vtype (directed tests separately check the full result).
    narrow = ["vadd.vv v24,v8,v16", "vsub.vx v24,v8,s1,v0.t"]
    wide = ["vwaddu.vv v24,v8,v16", "vwsub.vx v24,v8,s1,v0.t"]
    base_syms, base = run(args, narrow, "widen-control", True, adjust_wide=False)
    wide_syms, extended = run(args, wide, "widen-candidate", True, adjust_wide=False)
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
            if inactive_only and (a[3], b[3]) != (12, 12):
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
        if not inactive_only and op.split()[0] not in ENCODED_CONSTANT and not changed[pc]:
            raise SystemExit(f"Test did not exercise differing results for {op}")
    if inactive_only and any(inactive_hits[pc] != iterations or not inactive_changed[pc] for pc in inactive_pcs):
        raise SystemExit("The isolated inactive source elements were not observed to vary")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("simulator")
    parser.add_argument("rom")
    parser.add_argument("output", type=Path)
    parser.add_argument("--prefix", default="riscv64-unknown-elf-")
    parser.add_argument("--bitmanip", action="store_true")
    parser.add_argument("--vector-int", action="store_true")
    parser.add_argument("--vector-supplement", action="store_true", help="sample additional compare, gather, slide and move forms")
    parser.add_argument("--vector-inactive-only", choices=("tail", "mask"),
                        help="hold active inputs fixed and vary only tail or masked values in vadd.vv")
    parser.add_argument("--vector-tail", choices=("tu", "ta"), default="tu")
    parser.add_argument("--vector-mask", choices=("mu", "ma"), default="mu")
    parser.add_argument("--operand-seed", type=int, default=23)
    parser.add_argument("--vector-sew", type=int, choices=(8, 16, 32, 64), default=8)
    parser.add_argument("--vector-lmul", type=int, choices=(1, 2, 4), default=4)
    parser.add_argument("--vector-vl", type=int, help="fixed VL for VLEN=128; default is VLMAX")
    parser.add_argument("--iterations", type=int, choices=range(16, ITERATIONS + 1), default=ITERATIONS,
                        metavar="16..64")
    parser.add_argument("--sim-arg", action="append", default=[])
    args = parser.parse_args()
    if args.vector_vl is not None and (not args.vector_int or
            not 2 <= args.vector_vl <= 128 * args.vector_lmul // args.vector_sew):
        parser.error("--vector-vl requires --vector-int and must be between 2 and VLMAX")
    if not args.vector_int and (args.vector_lmul != 4 or args.vector_supplement or
                                args.vector_tail != "tu" or args.vector_mask != "mu"):
        parser.error("vector options require --vector-int")
    vlmax = 128 * args.vector_lmul // args.vector_sew
    if args.vector_inactive_only and (
            not args.vector_int or args.vector_supplement or args.vector_vl is None
            or (args.vector_inactive_only == "tail" and not args.vector_vl < min(vlmax, 32))
            or (args.vector_inactive_only == "mask" and args.vector_vl != 3)):
        parser.error("inactive probe needs a short fixed VL for tail, or VL=3 for masking, and no supplement")
    args.output.mkdir(parents=True, exist_ok=True)
    whole = [f"vmv{n}r.v v24,v8" for n in (1, 2, 4, 8)]
    if args.vector_inactive_only:
        ops = ["vadd.vv v24,v8,v16" + (",v0.t" if args.vector_inactive_only == "mask" else "")]
    elif args.vector_supplement:
        maskable = VECTOR_COMPARE + VECTOR_PERMUTE + ["vrgatherei16.vv v24,v8,v16"]
        if args.vector_sew in (32, 64):
            maskable += [f"vfslide1{direction}.vf v24,v8,fa0" for direction in ("up", "down")]
        ops = maskable + [f"{op},v0.t" for op in maskable] + ["vmv.v.i v24,1", "vmv.x.s t0,v8"]
    elif args.vector_int:
        maskable = list(VECTOR)
        if args.vector_sew == 64:
            maskable = [op for op in maskable if not op.startswith(("vwsll", "vnsr"))]
        else:
            maskable += VECTOR_WIDE
        maskable += [f"v{signed}ext.vf{factor} v24,v8" for signed in ("s", "z")
                     for factor in (2, 4, 8) if args.vector_sew >= factor * 8]
        ops = maskable + [f"{op},v0.t" for op in maskable] + VECTOR_CARRY + VECTOR_UNMASKED + whole
    else:
        ops = BASE + COMPRESSED + ZICOND + (BITMANIP if args.bitmanip else [])
        validate_scalar_scope([op.split()[0] for op in ops], bitmanip=args.bitmanip)
        selected = sum(len(group) for key, group in SCALAR_ZKT.items() if key != "Zbb" or args.bitmanip)
        print(f"ZKT_SCOPE: {selected} applicable mnemonics and {len(EXTRA_SCALAR)} supplemental forms")
    symbols, fixed = run(args, ops, "fixed", False)
    varied_symbols, varied = run(args, ops, "varied", True)
    check_trace(ops, args.iterations, args.vector_int, symbols, fixed, varied_symbols, varied,
                inactive_only=bool(args.vector_inactive_only))
    label = ("ZVKT_INACTIVE_TIMING_PASS" if args.vector_inactive_only else
             "ZVKT_SLICE_TIMING_PASS" if args.vector_int else "ZKT_TIMING_PASS")
    print(f"{label}: {len(ops)} encodings × {args.iterations} pairs, "
          f"{len(fixed)} identical retirement timestamps")
    if (args.vector_int and not args.vector_supplement and args.vector_sew == 8 and
            args.vector_lmul == 4 and args.vector_vl is None and
            args.vector_tail == "tu" and args.vector_mask == "mu"):
        compare_widening_timing(args)


if __name__ == "__main__":
    main()
