"""Compare scalar FP arithmetic by reading the full result and flags into GPRs."""

import argparse
from itertools import zip_longest
from pathlib import Path
import random

from mixed_workload import rtl_events, spike_events

ROUNDING_MODES = ("rne", "rtz", "rdn", "rup", "rmm")
INT_TYPES = ("w", "wu", "l", "lu")


def operands(rng, width):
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
        yield lhs, rhs, one, 0b111
    # A product rounded on its own differs from the exact product here.
    yield one | 1, one - 2, sign | one, 0b111
    # Special cases where examining all three operands matters.
    yield 0, inf, qnan | 3, 0b111
    yield inf, one, sign | inf, 0b111
    yield one, one, inf | 1, 0b111
    yield sign, one, sign, 0b111
    yield sign, one, 0, 0b111
    yield largest, one | 1, sign | largest, 0b111
    if width == 32:
        # Deliberately place a finite value or sNaN in an invalid box.
        # Both must act as quiet NaNs rather than those low bits.
        yield one, inf | 1, one, 0b101
        yield inf | 1, one, one, 0b110
        yield one, one, inf | 1, 0b011
    for _ in range(24):
        lhs, rhs = rng.getrandbits(width), rng.getrandbits(width)
        yield lhs, rhs, rng.getrandbits(width), 0b111
        # Independent exponents often give highly unequal magnitudes. Also
        # exercise nearby exponents to stress alignment and cancellation.
        yield lhs, (rhs & (sign | frac_mask)) | (lhs & inf), lhs ^ sign, 0b111


def conversion_inputs(rng, width):
    exp_bits, frac_bits = {32: (8, 23), 64: (11, 52)}[width]
    sign = 1 << (width - 1)
    bias = (1 << (exp_bits - 1)) - 1
    inf = ((1 << exp_bits) - 1) << frac_bits
    qnan = inf | (1 << (frac_bits - 1))
    magnitudes = [0, 1, (1 << frac_bits) - 1, 1 << frac_bits,
                  inf - 1, inf, inf | 1, qnan | 0x123]
    # Exercise adjacent encodings around a tie and each integer-width limit.
    for exponent in (-1, 31, 32, 63, 64):
        center = (bias + exponent) << frac_bits
        magnitudes += [center - 1, center, center + 1]
    if width == 64:
        # Half the smallest binary32 subnormal, the normal/subnormal
        # boundary, and the overflow edge when narrowing to binary32.
        for exponent in (-150, -126, 128):
            center = (bias + exponent) << frac_bits
            magnitudes += [center - 1, center, center + 1]
        tie = (bias << frac_bits) | (1 << (frac_bits - 24))
        magnitudes += [tie - 1, tie, tie + 1]
    box = 0xffffffff00000000 if width == 32 else 0
    for magnitude in magnitudes:
        yield box | magnitude
        yield box | sign | magnitude
    for _ in range(24):
        yield box | rng.getrandbits(width)
    if width == 32:
        yield 0x3f800000  # Finite-looking payload in a bad NaN box.
        yield 0x7f800001  # Signaling-looking payload in a bad NaN box.


def encoded_fcvt(funct7, rs2, rm, mnemonic):
    """Emit legal non-default rm values even where assembler syntax omits rm."""
    # rd is f3 and rs1 is f1 for D from S, t0/x5 for D from an integer.
    rs1 = 1 if funct7 == 0x21 else 5
    bits = (funct7 << 25) | (rs2 << 20) | (rs1 << 15) | (rm << 12) | (3 << 7) | 0x53
    print(f"    .word {bits:#010x}  # {mnemonic}, rm={rm}")


def generate_conversions(rng):
    print("trace_cvt_start:")
    for width, suffix in ((32, "s"), (64, "d")):
        for value in conversion_inputs(rng, width):
            print(f"    li t0, {value:#x}\n    fmv.d.x f1, t0")
            for code, rm in enumerate(ROUNDING_MODES):
                for mode, rm_bits, frm in ((rm, code, (code + 1) % 5), ("dyn", 7, code)):
                    print(f"    csrwi frm, {frm}")
                    for int_type in INT_TYPES:
                        print(f"    csrwi fflags, 0\n    fcvt.{int_type}.{suffix} a0, f1, {mode}")
                        print("    csrr a1, fflags")
                    print("    csrwi fflags, 0")
                    if width == 32:
                        encoded_fcvt(0x21, 0, rm_bits, "fcvt.d.s f3, f1")
                    else:
                        print(f"    fcvt.s.d f3, f1, {mode}")
                    print("    fmv.x.d a0, f3\n    csrr a1, fflags")

    values = [0, 1, 0xffffffffffffffff, 0xcafebabeffffffff, 0x1234567880000000]
    for exponent in (24, 31, 32, 53, 63):
        for delta in (-1, 0, 1):
            value = (1 << exponent) + delta
            values += [value, (-value) & 0xffffffffffffffff]
    values += [rng.getrandbits(64) for _ in range(24)]
    for value in values:
        print(f"    li t0, {value:#x}")
        for code, rm in enumerate(ROUNDING_MODES):
            for mode, rm_bits, frm in ((rm, code, (code + 1) % 5), ("dyn", 7, code)):
                print(f"    csrwi frm, {frm}")
                for suffix in ("s", "d"):
                    for int_code, int_type in enumerate(INT_TYPES):
                        print("    csrwi fflags, 0")
                        op = f"fcvt.{suffix}.{int_type} f3, t0"
                        if suffix == "d" and int_code < 2:
                            encoded_fcvt(0x69, int_code, rm_bits, op)
                        else:
                            print(f"    {op}, {mode}")
                        print("    fmv.x.d a0, f3\n    csrr a1, fflags")


def generate(seed):
    rng = random.Random(seed)
    print("""
    .option norvc
    .option norelax
    .section .text.init,"ax"
    .globl _start, trace_cvt_start, trace_end
_start:
    la t0, unexpected_trap
    csrw mtvec, t0
    li t0, 0x2000
    csrs mstatus, t0""")
    for width, suffix in ((32, "s"), (64, "d")):
        box = 0xffffffff00000000 if width == 32 else 0
        for lhs, rhs, addend, mask in operands(rng, width):
            for bit, (value, reg) in enumerate(((lhs, "f1"), (rhs, "f2"), (addend, "f17"))):
                print(f"    li t0, {value | (box if mask & (1 << bit) else 0):#x}")
                print(f"    fmv.d.x {reg}, t0")
            for code, rm in enumerate(ROUNDING_MODES):
                for mode, frm in ((rm, (code + 1) % 5), ("dyn", code)):
                    # Static rm must take precedence over a different frm.
                    print(f"    csrwi frm, {frm}")
                    for op in ("fadd", "fsub", "fmul", "fmadd", "fmsub", "fnmsub", "fnmadd"):
                        print("    csrwi fflags, 0")
                        third = "f17, " if op in ("fmadd", "fmsub", "fnmsub", "fnmadd") else ""
                        print(f"    {op}.{suffix} f3, f1, f2, {third}{mode}")
                        print("    fmv.x.d a0, f3\n    csrr a1, fflags")
                    print("    csrwi fflags, 0")
                    print(f"    fdiv.{suffix} f3, f1, f2, {mode}")
                    print("    fmv.x.d a0, f3\n    csrr a1, fflags")
                    print("    csrwi fflags, 0")
                    print(f"    fsqrt.{suffix} f3, f1, {mode}")
                    print("    fmv.x.d a0, f3\n    csrr a1, fflags")
            print("    csrwi frm, 6")
            for op in ("fsgnj", "fsgnjn", "fsgnjx", "fmin", "fmax"):
                print("    csrwi fflags, 0")
                print(f"    {op}.{suffix} f3, f1, f2")
                print("    fmv.x.d a0, f3\n    csrr a1, fflags")
            for op in ("feq", "flt", "fle"):
                print("    csrwi fflags, 0")
                print(f"    {op}.{suffix} a0, f1, f2")
                print("    csrr a1, fflags")
            for reg in ("f1", "f2"):
                print("    csrwi fflags, 0")
                print(f"    fclass.{suffix} a0, {reg}")
                print("    csrr a1, fflags")
    # A result must be visible to the next arithmetic instruction without a
    # stall inserted by the test. f0 is an ordinary writable FPR.
    print("""
    fadd.d f0, f1, f2, rne
    fsub.d f0, f0, f2, rne
    fmv.x.d a0, f0
    csrr a1, fflags""")
    generate_conversions(rng)
    print("""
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


def compare(spike, mints, cvt_start, end):
    results = flags = conversions = retires = 0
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
            conversions += actual[0] >= cvt_start and write is not None and write[0] == 10
    if not conversions or results != flags:
        raise SystemExit(
            f"Incomplete FP observations ({results} results, {flags} flag reads, {conversions} conversions)"
        )
    print(f"FP arithmetic differential PASS: {results} result/flag pairs ({conversions} FCVT), {retires} retires")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    gen = sub.add_parser("generate")
    gen.add_argument("seed", type=int)
    check = sub.add_parser("compare")
    check.add_argument("spike", type=Path)
    check.add_argument("mints", type=Path)
    check.add_argument("cvt_start", type=lambda s: int(s, 16))
    check.add_argument("end", type=lambda s: int(s, 16))
    args = parser.parse_args()
    if args.action == "generate":
        generate(args.seed)
    else:
        compare(args.spike, args.mints, args.cvt_start, args.end)
