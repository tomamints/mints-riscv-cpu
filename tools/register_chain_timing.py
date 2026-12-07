"""Directed scalar and vector dependency chains for sampled timing checks."""

import re

MASK = (1 << 64) - 1
SCALAR = (
    "mulh t0,a0,s1",
    "add t1,t0,a0",
    "ror t2,t1,s1",
    "xor s0,t2,s1",
    "c.add s0,a0",
)
VECTOR = (
    "vadd.vv v24,v8,v16,v0.t",
    "vmul.vv v28,v24,v8",
    "vsub.vv v16,v28,v16",
    "vxor.vv v8,v16,v8",
    "vmseq.vi v0,v8,0",
    "vmerge.vim v20,v8,7,v0",
)


def chain_program(vector, sew, inputs, *, lmul):
    ops = VECTOR if vector else SCALAR
    setup = [
        ".option norvc", ".option norelax", '.section .text.init,"ax"',
        ".globl _start", "_start:", "la t0,failed", "csrw mtvec,t0",
        "la a2,inputs", f"li a3,{len(inputs)}",
    ]
    if vector:
        setup += ["li t0,0x200", "csrs mstatus,t0"]
    body = ["loop:", "ld a0,0(a2)", "ld s1,8(a2)"]
    if vector:
        fmt = f"e{sew},m{lmul},tu,mu"
        body += [
            "vsetivli zero,1,e64,m1,tu,mu", "li t0,5", "vmv.v.x v0,t0",
            f"vsetvli t0,zero,{fmt}", "vmv.v.x v8,a0", "vmv.v.x v16,s1",
            "vmv.v.i v24,9", f"vsetivli zero,3,{fmt}",
        ]
    for i, op in enumerate(ops):
        if op.startswith("c."):
            body += [".option push", ".option rvc", f"check_{i}:", op, ".option pop"]
        else:
            body += [f"check_{i}:", op]
    if vector:
        # Observe after the dependent chain so the reads do not separate
        # producer/consumer pairs or introduce data-dependent instructions.
        for i, reg in enumerate((24, 28, 16, 8)):
            body += [f"result_{i}:", f"vmv.x.s t0,v{reg}"]
        body += [
            "result_5:", "vmv.x.s t0,v20",
            "vslidedown.vi v4,v24,1", "guard_mask:", "vmv.x.s t0,v4",
            "vslidedown.vi v4,v24,3", "guard_tail:", "vmv.x.s t0,v4",
            "vsetivli zero,1,e64,m1,tu,mu", "vmv.x.s t0,v0",
            "result_4:", "andi t0,t0,1",
        ]
    end = [
        "addi a2,a2,16", "addi a3,a3,-1", "bnez a3,loop", "li a0,1", "j report",
        ".balign 4", "failed:", "li a0,3", "report:", "la t0,tohost", "sw a0,0(t0)", "j report",
        '.section .data,"aw"', ".balign 8", "inputs:",
    ]
    data = [f".dword 0x{a:016x},0x{b:016x}" for a, b in inputs]
    return "\n".join(setup + body + end + data + [
        '.section .tohost,"aw"', ".balign 8", ".globl tohost", "tohost: .dword 0", "",
    ])


def signed(value, width):
    modulus = 1 << width
    value &= modulus - 1
    return value - modulus if value & (modulus >> 1) else value


def expected_results(vector, sew, a, b):
    if vector:
        limit = (1 << sew) - 1
        a, b = a & limit, b & limit
        add = (a + b) & limit
        mul = add * a & limit
        sub = (mul - b) & limit
        xor = sub ^ a
        values = [signed(x, sew) & MASK for x in (add, mul, sub, xor)]
        return (*values, int(xor == 0), 7 if xor == 0 else values[-1])
    hi = (signed(a, 64) * signed(b, 64) >> 64) & MASK
    add = (hi + a) & MASK
    shift = b & 63
    rot = ((add >> shift) | (add << (64 - shift))) & MASK
    xor = rot ^ b
    return hi, add, rot, xor, (xor + a) & MASK


def check_chain_results(vector, sew, inputs, symbols, trace):
    prefix = "result" if vector else "check"
    watched = {}
    for i in range(len(VECTOR if vector else SCALAR)):
        watched[symbols[f"{prefix}_{i}"]] = []
    guards = [symbols[f"guard_{part}"] for part in ("mask", "tail")] if vector else []
    watched.update({pc: [] for pc in guards})
    for pc, _inst, _cycle, value in trace:
        if pc in watched:
            watched[pc].append(value)
    for i, values in enumerate(zip(*(expected_results(vector, sew, a, b) for a, b in inputs), strict=True)):
        if watched[symbols[f"{prefix}_{i}"]] != list(values):
            raise ValueError(f"Unexpected register-chain result or sample count at operation {i}")
    for pc in guards:
        if watched[pc] != [9] * len(inputs):
            raise ValueError("Masked or tail lane did not retain its seeded value")


SAIL_STEP = re.compile(r"^\[(\d+)\] \[.+?\]: 0x([0-9a-f]+) \(0x([0-9a-f]+)\)", re.I)
SAIL_WRITE = re.compile(r"^x(?:[1-9]|[12][0-9]|3[01]) <- 0x([0-9a-f]+)$", re.I)


def sail_register_writes(lines):
    """Convert the reference's instruction and GPR-write events, not times."""
    step = None
    for line in lines:
        if m := SAIL_STEP.match(line):
            cycle, pc, opcode = m.groups()
            step = (int(pc, 16), int(opcode, 16), int(cycle))
        elif step is not None and (m := SAIL_WRITE.fullmatch(line.strip())):
            yield (*step, int(m[1], 16))
