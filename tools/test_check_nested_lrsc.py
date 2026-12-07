"""Guard the evidence checker against missing or reordered test events."""
import unittest

from check_nested_lrsc import check, read_symbols


SYMBOLS = {
    "VS_CODE": 0x40000000, "VS_DATA": 0x40001000, "VS_PTES": 0x40002000,
    "GPA_DATA": 0x8000001000, "GPA_ROOT": 0x8000002000,
    "GPA_MID": 0x8000003000, "GPA_LEAF": 0x8000004000,
    "g_root": 0x80004000, "g_mid": 0x80008000, "g_leaf": 0x80009000,
    "guest_payload": 0x8000D000, "posted_tail": 0x8000D030,
    "lrsc_first": 0x8000D034, "sc_first": 0x8000D058, "page_alt": 0x8000F000,
}
# Expected two-stage path for the test's data word. Spell out all
# boundaries independently of the checker's address-generation code.
WALK = (
    (2, 0x8000002008, 0x80005000), (1, 0x8000002008, 0x80008000),
    (0, 0x8000002008, 0x80009010), (2, 0x40001000, 0x8000002008),
    (2, 0x8000003000, 0x80005000), (1, 0x8000003000, 0x80008000),
    (0, 0x8000003000, 0x80009018), (1, 0x40001000, 0x8000003000),
    (2, 0x8000004008, 0x80005000), (1, 0x8000004008, 0x80008000),
    (0, 0x8000004008, 0x80009020), (0, 0x40001000, 0x8000004008),
    (2, 0x8000001000, 0x80005000), (1, 0x8000001000, 0x80008000),
    (0, 0x8000001000, 0x80009008),
)


def retired(pc, inst, *, write=0, address=None, data=0):
    return (f"[RETIRE] cycle=1 pc={pc:x} inst={inst:x} rd_data=0 "
            f"mem_valid={int(address is not None)} mem_write={write} "
            f"mem_addr={address or 0:x} mem_mask=ff mem_data={data:016x}")


def trace():
    stores = [retired(0x40000014 + i * 4, 0x02573023, write=1,
                      address=0x40002000 + i * 8, data=0x65) for i in range(8)]
    reads = [f"[SV39] REQ level={level} va={va:x} pte_addr={pa:x}" for level, va, pa in WALK]
    acks = [f"RAM_SHIM_TRACE cyc={30 + i} ev=URSP wen=1 "
            f"addr={0xF000 + i * 8:x} wdata=65 wmask=ff rdata=0" for i in range(8)]
    between = [retired(0x40000038, 0x285)]
    between += [retired(0x4000003A + i * 4, 0x28293) for i in range(5)]
    between += [retired(0x4000004E + i * 2, 1) for i in range(5)]
    return (stores + reads + acks + [retired(0x40000034, 0x1405B2AF, address=0x40001000)]
            + between + reads + [retired(0x40000058, 0x1A55B7AF, write=1, address=0x40001000)])


class NestedLRSCTraceTests(unittest.TestCase):
    def verify(self, lines):
        return check("\n".join(lines), SYMBOLS, 8, 0, posted=True, long_pair=True, require_delayed_drain=True)

    def test_valid_trace_and_symbol_set(self):
        nm = "\n".join(f"{value:x} d {name}" for name, value in SYMBOLS.items())
        self.assertEqual(read_symbols(nm, posted=True, long_pair=True), SYMBOLS)
        self.assertEqual(self.verify(trace()), (15, 15))

    def test_missing_intervening_retirement_fails(self):
        log = [line for line in trace() if "pc=4000004e " not in line]
        with self.assertRaisesRegex(ValueError, "retiring instructions"):
            self.verify(log)

    def test_missing_store_acknowledgement_fails(self):
        log = [line for line in trace() if "ev=URSP wen=1 addr=f030 " not in line]
        with self.assertRaisesRegex(ValueError, "pending store acknowledgements"):
            self.verify(log)

    def test_wrong_implicit_pte_address_fails(self):
        log = [line.replace("pte_addr=80009020", "pte_addr=80009028") for line in trace()]
        with self.assertRaisesRegex(ValueError, "wrong cold walk"):
            self.verify(log)
