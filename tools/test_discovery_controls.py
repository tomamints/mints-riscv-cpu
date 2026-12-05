"""Check that formal lowering rejects stale points instead of silently omitting them."""

from pathlib import Path
import re
import runpy
import unittest
from unittest.mock import patch


PROOFS = runpy.run_path(str(Path(__file__).with_name("prove-discovery-controls.py")))


class FormalLoweringTests(unittest.TestCase):
    def test_trace_point_must_match_exactly_once(self):
        once = PROOFS["once"]
        self.assertEqual(once("a point z", "point", "observation"), "a observation z")
        for source in ("a z", "point point"):
            with self.subTest(source=source), self.assertRaisesRegex(ValueError, "exactly one"):
                once(source, "point", "observation")

    def test_selected_module_alone_gets_observed(self):
        source = "module other(output logic ready); endmodule\nmodule dut(output logic ready); endmodule"
        lowered = PROOFS["observe_module"](
            source, "dut(", "output logic ready", "output logic observed", "assign observed = ready;"
        )
        self.assertEqual(lowered.splitlines()[0], source.splitlines()[0])
        self.assertIn("module dut(output logic ready,\noutput logic observed)", lowered)
        self.assertIn("assign observed = ready;", lowered)

    def test_vector_keeps_mask_as_operand_but_cuts_public_enable(self):
        lowered = PROOFS["vector"]()
        self.assertIn("bits[25] || formal_mask_bit", lowered)
        self.assertIn("wire src_mask_left = vregs[vs2][element];", lowered)
        self.assertIn("wire UIntX elem_result = formal_alu_result;", lowered)
        self.assertIsNone(re.search(r"vregs\s*(?:\[[^\]]+\])+\s*<=", lowered))
        for excluded in ("memory_op", "divrem", "compress", "fp_iter"):
            self.assertIn(f"wire {excluded} = 1'b0;", lowered)

    def test_changed_production_hold_wiring_is_rejected(self):
        original = Path.read_text

        def changed(path, *args, **kwargs):
            result = original(path, *args, **kwargs)
            if path.name == "top.sv":
                result = result.replace("amou_hold_dma_zaamo_write && dma_ram_membus.wen",
                                        "amou_hold_dma_zaamo_write || dma_ram_membus.wen")
            return result

        with patch.object(Path, "read_text", changed):
            with self.assertRaisesRegex(ValueError, "hold wiring"):
                PROOFS["zaamo"]()


if __name__ == "__main__":
    unittest.main()
