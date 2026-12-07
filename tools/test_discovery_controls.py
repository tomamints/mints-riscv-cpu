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

    def test_retirement_uses_live_two_stage_path(self):
        lowered = PROOFS["scalar_retire"]()
        for marker in (
            "ex_mem_fifo(",
            "mem_wbq_fifo(",
            "assign architectural_retire = wbq_rvalid && wbq_rready && !wbq_rdata.raise_trap;",
            "assign wbq_wdata.alu_result = memq_rdata.alu_result;",
        ):
            self.assertIn(marker, lowered)

    def test_retirement_rejects_a_stale_control_observation(self):
        original = Path.read_text

        def changed(path, *args, **kwargs):
            source = original(path, *args, **kwargs)
            return source.replace("assign architectural_retire =", "assign renamed_retire =") if path.name == "core.sv" else source

        with patch.object(Path, "read_text", changed):
            with self.assertRaisesRegex(ValueError, "architectural retirement"):
                PROOFS["scalar_retire"]()

    def test_aligned_fetch_uses_word_parcel_and_length_from_rtl(self):
        lowered = PROOFS["aligned_fetch"]()
        self.assertIn("3'd6: rvcc_inst16 = rdata[63:48];", lowered)
        self.assertIn("3'd4: instr_word = rdata[63:32];", lowered)
        self.assertIn("assign is_rvc = (rvcc_inst16[1:0] != 2'b11);", lowered)

    def test_ram_map_uses_the_shared_production_decode_and_index(self):
        lowered = PROOFS["discovery_ram_map"]()
        self.assertIn("mmap_decode(pa, dbg_addr) == MMAP_RAM", lowered)
        self.assertIn("addr_to_ramaddr(pa - MMAP_RAM_BEGIN)", lowered)
        self.assertIn("MMAP_RAM_END = MMAP_RAM_NORMAL_END", lowered)
        self.assertIn("mmap_is_ram(pa) || mmap_is_rom(pa)", lowered)

    def test_lrsc_progress_uses_the_live_ram_path(self):
        lowered = PROOFS["lrsc_progress"]()
        for connection in (
            "memarb_last_i     <= memarb_issue_is_i",
            "d_membus.rvalid = mmio_membus.rvalid && !memarb_last_i",
            ".dma_write_addr(MMAP_RAM_BEGIN + dma_ram_membus.addr)",
            ".hold_dma((amou_master_is_sc && d_membus.ready) ||",
            ".req_core    (mmio_membus)",
        ):
            self.assertIn(connection, lowered)

    def test_lrsc_progress_rejects_a_missing_mux(self):
        original = Path.read_text

        def changed(path, *args, **kwargs):
            source = original(path, *args, **kwargs)
            return source.replace("memarb_select_d =", "not_the_live_mux =") if path.name == "top.sv" else source

        with patch.object(Path, "read_text", changed):
            with self.assertRaisesRegex(ValueError, "request mux"):
                PROOFS["lrsc_progress"]()

    def test_live_vector_register_chain_keeps_operand_and_write_logic(self):
        lowered = PROOFS["vector_register_chain"]()
        for kept in (
            "VINT_MOV: elem_result = rhs;",
            "VINT_ADD: elem_result = add_result;",
            "VINT_MERGE: elem_result = select_mask ? rhs : lhs;",
            "logic [VECTOR_VLEN-1:0] vregs [6];",
            "vregs[formal_reg(5'(vd))][element] <= mask_result;",
            "formal_reg(5'(vs2 + source_register_offset))",
            "VINT_ADD: observed_register_route = known_src && known_rhs && known_dst;",
        ):
            self.assertIn(kept, lowered)

    def test_translated_atomic_cache_uses_live_owner_logic(self):
        lowered = PROOFS["translated_atomic_cache"]()
        for retained in (
            "assign test_ptw_rvalid = translation_mem_rvalid;",
            "assign translation_mem_rvalid = membus.rvalid && mem_owner == MemOwnerTranslation;",
            "assign data_mem_rvalid = membus.rvalid && mem_owner == MemOwnerData;",
            "store_buffer_drain_urgent",
        ):
            self.assertIn(retained, lowered)
        self.assertNotIn("data_translation translation (", lowered)

    def test_translated_atomic_cache_rejects_unmapped_ptw_port(self):
        original = Path.read_text

        def changed(path, *args, **kwargs):
            data = original(path, *args, **kwargs)
            return (data.replace(".ptw_mem_rvalid(translation_mem_rvalid)",
                                 ".ptw_mem_rvalid(wrapped(translation_mem_rvalid))")
                    if path.name == "memunit.sv" else data)

        with patch.object(Path, "read_text", changed):
            with self.assertRaisesRegex(ValueError, "connection for ptw_mem_rvalid"):
                PROOFS["translated_atomic_cache"]()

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
