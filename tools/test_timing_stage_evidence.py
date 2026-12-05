"""Trace checker controls and independent Zvkt encoding-form inventory tests."""
from pathlib import Path
import runpy
import unittest

from timing_stage_evidence import check_stages, parse_stages
from zvkt_vector_scope import check_vector_forms


TIMING = runpy.run_path(str(Path(__file__).with_name("test-zkt-timing.py")))
OPS = TIMING["vector_ops"]
SYMBOLS = {"check_0": 16}
RETIRE = [(16, 0x33, 80, 0)]
MUL = [(16, "ID", 2), (16, "MDU_START", 3), (16, "MDU_DONE", 75), (16, "EX", 75), (16, "MEM", 78)]


class StageEvidence(unittest.TestCase):
    def test_no_trace_or_bad_phase_is_rejected(self):
        self.assertEqual(parse_stages(["ignored", "[TIMING_STAGE] kind=EX cycle=29 pc=10"]), [(16, "EX", 29)])
        with self.assertRaisesRegex(ValueError, "Malformed"):
            parse_stages(["[TIMING_STAGE] kind=bogus cycle=29 pc=10"])

    def test_multiply_requires_all_accepted_events(self):
        def check(a, b):
            return check_stages(["mul t0,t1,t2"], SYMBOLS, 1, False, a, b, RETIRE)

        self.assertEqual(check(MUL, MUL), 5)
        with self.assertRaisesRegex(ValueError, "missing or differ"):
            check(MUL, [*MUL[:2], (16, "MDU_DONE", 76), *MUL[3:]])
        with self.assertRaisesRegex(ValueError, "phases differ"):
            check(MUL[:-1], MUL[:-1])
        swapped = [(pc, label, (81 if label == "MEM" else cycle)) for pc, label, cycle in MUL]
        with self.assertRaisesRegex(ValueError, "stage events are not ordered"):
            check(swapped, swapped)

    def test_vector_commit_event_is_required(self):
        good = [(16, "ID", 10), (16, "EX", 11), (16, "MEM", 78), (16, "VEC_DONE", 78)]
        self.assertEqual(check_stages(["vadd.vv v24,v8,v16"], SYMBOLS, 1, True, good, good, RETIRE), 4)
        with self.assertRaisesRegex(ValueError, "phases differ"):
            check_stages(["vadd.vv v24,v8,v16"], SYMBOLS, 1, True, good[:-1], good[:-1], RETIRE)


class ScalarForms(unittest.TestCase):
    def test_aliases_preserve_sources_and_compressed_validity(self):
        encode = TIMING["scalar_encoding"]
        self.assertEqual(encode("mul t0,s0,s1", "source1", False), "mul s0,s0,s1")
        self.assertEqual(encode("mul t0,s0,s1", "source2", False), "mul s1,s0,s1")
        self.assertEqual(encode("c.add s0,s1", "discard", False), "c.add s0,s1")
        self.assertFalse(TIMING["operand_result_can_change"](encode("mul t0,s0,s1", "discard", False)))
        self.assertEqual(encode("c.srai s0,17", "distinct", True), "c.srai s0,63")
        self.assertEqual(encode("roriw t0,s0,17", "source2", True), "roriw s1,s0,31")


class VectorScope(unittest.TestCase):
    def test_four_legal_width_sets(self):
        for sew, total in ((8, 279), (16, 283), (32, 291), (64, 219)):
            with self.subTest(sew=sew):
                self.assertEqual(check_vector_forms(sew, OPS(sew) + OPS(sew, True)), total)

    def test_missing_masked_form_is_not_hidden_by_unmasked_form(self):
        asm = [op for op in OPS(32) + OPS(32, True) if op != "vadd.vv v24,v8,v16,v0.t"]
        with self.assertRaisesRegex(ValueError, r"\('vadd.vv', True\)"):
            check_vector_forms(32, asm)


if __name__ == "__main__":
    unittest.main()
