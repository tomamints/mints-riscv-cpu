"""Applicable mnemonic inventory from RISC-V scalar crypto v1.0.1 §31.6.5.

The optional K/Zbc and other non-Zbb crypto forms are not implemented by
the discovery configuration. The zero-rs2 PACKW encoding is Zbb zext.h;
no broader PACKW support is implied.
"""

SCALAR_ZKT = {
    "I": frozenset("""
        lui auipc addi slti sltiu xori ori andi slli srli srai
        add sub sll slt sltu xor srl sra or and
        addiw slliw srliw sraiw addw subw sllw srlw sraw
    """.split()),
    "M": frozenset("mul mulh mulhsu mulhu mulw".split()),
    "C": frozenset("""
        c.nop c.addi c.addiw c.lui c.srli c.srai c.andi c.sub
        c.xor c.or c.and c.subw c.addw c.slli c.mv c.add
    """.split()),
    "Zbb": frozenset("ror rori rol rorw rolw roriw andn orn xnor rev8 zext.h".split()),
}
EXTRA_SCALAR = frozenset(("czero.eqz", "czero.nez"))


def validate_scalar_scope(mnemonics, *, bitmanip):
    expected = EXTRA_SCALAR.union(*(group for ext, group in SCALAR_ZKT.items() if ext != "Zbb" or bitmanip))
    actual = set(mnemonics)
    missing = sorted(expected - actual)
    unexpected = sorted(actual - expected)
    duplicates = sorted(name for name in actual if mnemonics.count(name) != 1)
    if missing or unexpected or duplicates:
        raise ValueError(f"Scalar timing inventory mismatch: missing={missing}, extra={unexpected}, duplicates={duplicates}")
