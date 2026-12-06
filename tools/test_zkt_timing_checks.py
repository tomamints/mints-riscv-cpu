"""Positive and negative controls for the timing inventory and trace checker."""
from pathlib import Path
import runpy
import unittest

from zkt_scalar_scope import SCALAR_ZKT, EXTRA_SCALAR, validate_scalar_scope


PROBE = runpy.run_path(str(Path(__file__).with_name("test-zkt-timing.py")))
CHECK = PROBE["check_trace"]
FIXED = [(16, 0x33, 20, 9), (16, 0x33, 24, 9)]
VARIED = [(16, 0x33, 20, 7), (16, 0x33, 24, 3)]


class ScalarInventory(unittest.TestCase):
    def test_complete_simulation_inventory_for_both_builds(self):
        for bitmanip in (False, True):
            with self.subTest(bitmanip=bitmanip):
                groups = ("BASE", "COMPRESSED", "ZICOND") + (("BITMANIP",) if bitmanip else ())
                names = [op.split()[0] for group in groups for op in PROBE[group]]
                validate_scalar_scope(names, bitmanip=bitmanip)

    def test_missing_duplicate_or_unlisted_form_is_rejected(self):
        names = sorted(EXTRA_SCALAR.union(*SCALAR_ZKT.values()))
        for bad, message in (
            ([mn for mn in names if mn != "mulhu"], "missing=\\['mulhu'"),
            (names + ["mulhu"], "duplicates=\\['mulhu'"),
            (names + ["div"], "extra=\\['div'"),
        ):
            with self.subTest(message=message), self.assertRaisesRegex(ValueError, message):
                validate_scalar_scope(bad, bitmanip=True)


class ExplicitMaskData(unittest.TestCase):
    def test_only_explicit_v0_data_changes(self):
        ops = PROBE["VECTOR_MASK_DATA"]
        self.assertEqual(len(ops), 13)
        self.assertTrue(all(op.endswith(",v0") and ",v0.t" not in op for op in ops))
        fixed, varied = (
            PROBE["program"](ops, change, True, 8, 16, lmul=1, vl=3, mask_data=True).splitlines()
            for change in (False, True)
        )
        changes = [(a, b) for a, b in zip(fixed, varied, strict=True) if a != b]
        self.assertEqual(changes, [
            (".dword 0x0000000000000000,0x0000000000000000",
             ".dword 0x0000000000000000,0xffffffffffffffff")
        ] * 16)


class TraceEvidence(unittest.TestCase):
    def verify(self, second):
        syms = {"check_0": 16}
        CHECK(["add t0,s0,s1"], 2, False, syms, FIXED, syms, second)

    def test_positive_pair_changes_data_not_timing(self):
        self.verify(VARIED)

    def test_cycle_opcode_and_trace_loss_each_fail(self):
        for altered in (
            [(16, 0x33, 21, 7), VARIED[1]],
            [(16, 0xB3, 20, 7), VARIED[1]],
            VARIED[:-1],
        ):
            with self.subTest(altered=altered), self.assertRaisesRegex(SystemExit, "timing or instruction"):
                self.verify(altered)

    def test_no_operand_effect_fails(self):
        with self.assertRaisesRegex(SystemExit, "differing results"):
            self.verify(FIXED)

    def test_inactive_only_requires_visible_source_change_and_known_active_result(self):
        syms = {"check_0": 16, "result_0": 20, "inactive_a": 24, "inactive_b": 28}
        control = [(24, 0x57, 2, 0), (28, 0x57, 4, 0), (16, 0x57, 8, 0), (20, 0x57, 9, 12)]
        pair = [(24, 0x57, 2, 4), (28, 0x57, 4, 7), *control[2:]]
        def check(first, second):
            CHECK(["vadd.vv v24,v8,v16"], 1, True, syms, first, syms, second, inactive_only=True)

        check(control, pair)
        with self.assertRaisesRegex(SystemExit, "not observed to vary"):
            check(control, control)
        with self.assertRaisesRegex(SystemExit, "Unexpected active result"):
            check(control, [*pair[:-1], (20, 0x57, 9, 13)])
        with self.assertRaisesRegex(SystemExit, "had 0 result samples"):
            check(control[:-1], pair[:-1])


if __name__ == "__main__":
    unittest.main()
