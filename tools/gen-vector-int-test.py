#!/usr/bin/env python3
"""Generate a self-checking VLEN=128/ELEN=64 RVV integer and Zvbb workload."""

import argparse
from pathlib import Path
import random


def signed(value, width):
    return (value ^ (1 << (width - 1))) - (1 << (width - 1))


UNARY = {"vbrev", "vbrev8", "vrev8", "vclz", "vctz", "vcpop"}


def lmul_name(log_lmul):
    return f"m{1 << log_lmul}" if log_lmul >= 0 else f"mf{1 << -log_lmul}"


def reverse(value, width):
    return int(f"{value:0{width}b}"[::-1], 2)


def expected_values(a, b, width):
    sa, sb = signed(a, width), signed(b, width)
    shift = b & (width - 1)
    return {
        "vadd": a + b, "vsub": a - b, "vand": a & b, "vor": a | b, "vxor": a ^ b,
        "vmin": min(sa, sb), "vmax": max(sa, sb), "vminu": min(a, b), "vmaxu": max(a, b),
        "vsll": a << shift, "vsrl": a >> shift, "vsra": sa >> shift,
        "vandn": a & ~b, "vbrev": reverse(a, width),
        "vbrev8": sum(reverse((a >> bit) & 0xff, 8) << bit for bit in range(0, width, 8)),
        "vrev8": int.from_bytes(a.to_bytes(width // 8, "little"), "big"),
        "vclz": width - a.bit_length(), "vctz": (a & -a).bit_length() - 1 if a else width,
        "vcpop": a.bit_count(), "vrol": (a << shift) | (a >> (width - shift)),
        "vror": (a >> shift) | (a << (width - shift)),
        "vwsll": a << (b & ((2 * width) - 1)),
    }


def generate(seed):
    rng = random.Random(seed)
    lines = [
        ".option norvc", ".option norelax", '.section .text.init,"ax"',
        ".globl _start", "_start:", "la t0, fail", "csrw mtvec,t0",
        "li t0, 0x200", "csrs mstatus,t0",
    ]
    geometries = checks = 0
    for width in (8, 16, 32, 64):
        mask = (1 << width) - 1
        for log_lmul in range(-3, 4):
            if log_lmul < 0 and width > 64 >> -log_lmul:
                continue
            vlmax = (128 << (log_lmul + 3)) // (8 * width)
            cfg = f"e{width},{lmul_name(log_lmul)},tu,mu"
            geometries += 1
            # Seed the actual vector registers through normal instructions.
            # Distinct per-lane operands expose element and register indexing bugs.
            a0 = rng.getrandbits(width)
            b0 = rng.getrandbits(width)
            lines += [
                f"vsetvli t0,zero,{cfg}", f"li t1,{vlmax}", "bne t0,t1,fail",
                "vid.v v8", "vid.v v16",
                f"li t0,{signed(a0,width)}", "vxor.vx v8,v8,t0",
                f"li t0,{signed(b0,width)}", "vadd.vx v16,v16,t0",
            ]
            lanes = [
                expected_values(a0 ^ index, (b0 + index) & mask, width)
                for index in range(vlmax)
            ]
            for op in lanes[0]:
                out_width = width
                read_cfg = cfg
                if op == "vwsll":
                    if width == 64 or log_lmul == 3:
                        continue
                    out_width *= 2
                    read_cfg = f"e{out_width},{lmul_name(log_lmul + 1)},tu,mu"
                operation = f"{op}.v v24,v8" if op in UNARY else f"{op}.vv v24,v8,v16"
                lines += [f"vsetvli t0,zero,{cfg}", operation, f"vsetivli zero,1,{read_cfg}"]
                for index, result in enumerate(lanes):
                    # One active lane is enough to read any element below VLMAX.
                    lines += [
                        f"li t0,{index}", "vslidedown.vx v0,v24,t0", "vmv.x.s t1,v0",
                        f"li t2,{signed(result[op] & ((1 << out_width) - 1), out_width)}", "bne t1,t2,fail",
                    ]
                    checks += 1
    lines += [
        "li a0,1", "j report", ".balign 4", "fail:", "li a0,3",
        "report:", "la t0,tohost", "sw a0,0(t0)", "j report",
        '.section .tohost,"aw"', ".balign 8", ".globl tohost", "tohost: .dword 0",
        ".balign 8", ".globl fromhost", "fromhost: .dword 0",
    ]
    return "\n".join(lines) + "\n", geometries, checks


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--seed", type=int, default=20261130)
    args = parser.parse_args()
    text, geometries, checks = generate(args.seed)
    args.output.write_text(text)
    print(f"RVV seed {args.seed}, {geometries} SEW/LMUL combinations, {checks} element checks")


if __name__ == "__main__":
    main()
