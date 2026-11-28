"""Compare scalar FP add/sub by reading the full result and flags into GPRs."""

import argparse
from itertools import zip_longest
from pathlib import Path
import random

from mixed_workload import rtl_events, spike_events


def pairs(rng, width):
    exp_width, frac_width = {32: (8, 23), 64: (11, 52)}[width]
    sign = 1 << (width - 1)
    exp_mask = (1 << exp_width) - 1
    frac_mask = (1 << frac_width) - 1
    inf = exp_mask << frac_width
    one = (exp_mask >> 1) << frac_width
    half_ulp = one - ((frac_width + 1) << frac_width)
    qnan = inf | (1 << (frac_width - 1))
    largest = inf - 1
    smallest_normal = 1 << frac_width
    corners = [
        (0, sign), (sign, sign), (one, one), (one, sign | one),
        (one, half_ulp), (one | 1, half_ulp), (sign | one, sign | half_ulp),
        (largest, largest), (largest, sign | largest), (inf, inf),
        (inf, sign | inf), (inf, one), (one, sign | inf),
        (qnan | 0x123, one), (one, sign | qnan | 3), (one, inf | 1),
        (1, 1), (smallest_normal, frac_mask), (smallest_normal, sign | frac_mask),
        (one, 1), (1, one),
    ]
    for lhs, rhs in corners:
        yield (lhs, rhs, True)
    if width == 32:
        # Deliberately place a finite value or sNaN in an invalid box.
        # Both must act as quiet NaNs rather than those low bits.
        yield (one, inf | 1, False)
        yield (inf | 1, one, False)
    for _ in range(24):
        lhs, rhs = rng.getrandbits(width), rng.getrandbits(width)
        yield (lhs, rhs, True)
        # Independent exponents often give highly unequal magnitudes. Also
        # exercise nearby exponents to stress alignment and cancellation.
        yield (lhs, (rhs & (sign | frac_mask)) | (lhs & inf), True)


def generate(seed):
    rng = random.Random(seed)
    print("""
    .option norvc
    .option norelax
    .section .text.init,"ax"
    .globl _start, trace_end
_start:
    la t0, unexpected_trap
    csrw mtvec, t0
    li t0, 0x2000
    csrs mstatus, t0""")
    for width, suffix in ((32, "s"), (64, "d")):
        box = 0xffffffff00000000 if width == 32 else 0
        for lhs, rhs, boxed in pairs(rng, width):
            print(f"    li t0, {lhs | (box if boxed else 0):#x}")
            print(f"    li t1, {rhs | (box if boxed else 0):#x}")
            print("    fmv.d.x f1, t0\n    fmv.d.x f2, t1")
            for code, rm in enumerate(("rne", "rtz", "rdn", "rup", "rmm")):
                for mode, frm in ((rm, (code + 1) % 5), ("dyn", code)):
                    # Static rm must take precedence over a different frm.
                    print(f"    csrwi frm, {frm}")
                    for op in ("fadd", "fsub"):
                        print("    csrwi fflags, 0")
                        print(f"    {op}.{suffix} f3, f1, f2, {mode}")
                        print("    fmv.x.d a0, f3\n    csrr a1, fflags")
    # A result must be visible to the next arithmetic instruction without a
    # stall inserted by the test. f0 is an ordinary writable FPR.
    print("""
    fadd.d f0, f1, f2, rne
    fsub.d f0, f0, f2, rne
    fmv.x.d a0, f0
    csrr a1, fflags
trace_end:
    li t1, 1
    j report
    .balign 4
unexpected_trap:
    li t1, 3
report:
    la t0, tohost
1:  sw t1, 0(t0)
    j 1b

    .section .tohost,"aw"
    .balign 8
    .globl tohost, fromhost
tohost: .dword 0
fromhost: .dword 0""")


def compare(spike, mints, end):
    results = flags = retires = 0
    with spike.open() as ref, mints.open() as dut:
        for retires, (expected, actual) in enumerate(
            zip_longest(spike_events(ref, end), rtl_events(dut, end)), 1
        ):
            if expected != actual:
                raise SystemExit(
                    f"FP retire {retires}: Spike {expected!r}, MiNTs {actual!r}"
                )
            write = actual[2]
            results += write is not None and write[0] == 10
            flags += write is not None and write[0] == 11
    if not results or results != flags:
        raise SystemExit(f"Incomplete FP observations ({results} results, {flags} flag reads)")
    print(f"FP add/sub differential PASS: {results} result/flag pairs, {retires} retires")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    gen = sub.add_parser("generate")
    gen.add_argument("seed", type=int)
    check = sub.add_parser("compare")
    check.add_argument("spike", type=Path)
    check.add_argument("mints", type=Path)
    check.add_argument("end", type=lambda s: int(s, 16))
    args = parser.parse_args()
    if args.action == "generate":
        generate(args.seed)
    else:
        compare(args.spike, args.mints, args.end)
