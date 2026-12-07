"""Check the new acceptance gates without needing a simulator build."""

from fractions import Fraction
import hashlib
import io
import json
from pathlib import Path
import runpy
import sys
import tempfile
import unittest
from unittest.mock import patch


def load(name):
    return runpy.run_path(str(Path(__file__).with_name(name + ".py")))


MATRIX = load("replay-zvkt-matrix")
LINUX = load("check-rva23-linux-evidence")
LP64D = load("run-linux-lp64d")


class VectorMatrixTests(unittest.TestCase):
    SYMBOLS = {"witness_0": 1, "witness_1": 2, "case_0": 3}

    @staticmethod
    def trace(a=0, b=0):
        return [
            f"[RETIRE] cycle=1 pc=1 inst=1 rd_data={a:x}",
            f"[RETIRE] cycle=2 pc=2 inst=1 rd_data={b:x}",
            "[TIMING_STAGE] kind=ID cycle=3 pc=3",
            "[TIMING_STAGE] kind=EX cycle=4 pc=3",
            "[TIMING_STAGE] kind=VEC_DONE cycle=7 pc=3",
            "[TIMING_STAGE] kind=MEM cycle=8 pc=3",
            "[RETIRE] cycle=9 pc=3 inst=2 rd_data=0",
        ]

    def test_geometry_matrix(self):
        shapes = MATRIX["GEOMETRIES"]
        self.assertEqual(len(shapes), 22)
        self.assertIn((8, Fraction(1, 8)), shapes)
        self.assertNotIn((64, Fraction(1, 2)), shapes)
        total = 0
        for sew, lmul in shapes:
            cases = list(MATRIX["shape_cases"](sew, lmul))
            self.assertEqual(len(cases), len(set(cases)))
            self.assertEqual({c[1] for c in cases}, {0, 1, int(128 * lmul / sew) // 2, int(128 * lmul / sew)})
            self.assertEqual({c[2:4] for c in cases}, set(MATRIX["POLICY"]))
            self.assertTrue(all(c[4] == 0 or c[1] > c[4] for c in cases))
            total += len(cases)
        self.assertEqual(total, 88_704)

    def test_group_and_control_rules(self):
        legal = MATRIX["legal_for_group"]
        self.assertFalse(legal("vwaddu.vv unused", 32, Fraction(8)))
        self.assertFalse(legal("vnsrl.wv unused", 16, Fraction(8)))
        self.assertFalse(legal("vrgatherei16.vv unused", 8, Fraction(8)))
        self.assertFalse(legal("vsext.vf8 unused", 64, Fraction(1, 2)))
        self.assertTrue(legal("vsext.vf8 unused", 64, Fraction(1)))
        self.assertFalse(MATRIX["explicit_mask"]("vadd.vv v24,v8,v16,v0.t"))
        self.assertTrue(MATRIX["explicit_mask"]("vadc.vvm v24,v8,v16,v0"))

    def test_public_index_edges_are_independent_of_data(self):
        shape = (8, Fraction(8))
        cases = list(MATRIX["shape_cases"](*shape, True))
        self.assertNotIn("vrgatherei16.vv", {case[0].split()[0] for case in cases})
        fixed = MATRIX["program"](*shape, cases, False, True)
        varied = MATRIX["program"](*shape, cases, True, True)
        self.assertIn("li a1,0xffffffffffffffff", fixed)
        self.assertIn("vl8re8.v v16,(s9)", fixed)
        self.assertEqual(fixed.split("public_index:", 1)[1], varied.split("public_index:", 1)[1])
        self.assertNotEqual(fixed.split("source_a:", 1)[1], varied.split("source_a:", 1)[1])
        self.assertEqual(MATRIX["index_pattern"](128, 8), (0, 127, 128, 255, 64))

    def test_matrix_requires_matching_traces_and_both_witnesses(self):
        def decode(lines):
            return self.SYMBOLS, MATRIX["decode"](lines, self.SYMBOLS, 1)

        fixed = decode(self.trace())
        MATRIX["check_pair"](fixed, decode(self.trace(2, 3)))
        with self.assertRaisesRegex(ValueError, "Both operand witnesses must vary"):
            MATRIX["check_pair"](fixed, decode(self.trace(2)))
        later = self.trace(2, 3)
        later[4] = later[4].replace("cycle=7", "cycle=8")
        with self.assertRaisesRegex(ValueError, "Accepted stage trace differs"):
            MATRIX["check_pair"](fixed, decode(later))
        with self.assertRaisesRegex(ValueError, "duplicate matrix retirement"):
            decode(later + later[-1:])
        with self.assertRaisesRegex(ValueError, "unordered accepted vector stage"):
            decode(later[:4] + later[5:])


class LinuxAuditTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.sim = self.root / "candidate"
        self.results = {}
        for name, data in (("candidate", b"sim"), ("saved-sim", b"sim"), ("rom", b"rom"), ("ram", b"ram")):
            (self.root / name).write_bytes(data)
        for kind, markers in LINUX["REQUIRED_MARKERS"].items():
            directory = self.root / kind
            directory.mkdir()
            self.results[kind] = directory
            (directory / "simulator.sha256").write_text(self.hash_line("saved-sim"))
            (directory / "inputs.sha256").write_text(self.hash_line("rom") + self.hash_line("ram"))
            (directory / "run.log").write_text("\n".join(sorted(markers)) + "\n")
            (directory / "uart.log").write_text("\n".join(sorted(markers - {LINUX["FINAL_MARKER"][kind]})) + "\n")
            (directory / "result.json").write_text(json.dumps({
                "status": "PASS", "exit_code": 0, "observed_markers": sorted(markers),
            }))

    def hash_line(self, name):
        return f"{hashlib.sha256((self.root / name).read_bytes()).hexdigest()}  {name}\n"

    def audit(self):
        return LINUX["audit"](self.root, self.sim, self.results)

    def test_retained_result_is_not_reported_as_fresh(self):
        result = self.audit()
        self.assertEqual(result["simulator_sha256"], hashlib.sha256(b"sim").hexdigest())
        self.assertEqual({r["status"] for r in result["replays"].values()}, {"verified-retained-run"})

    def test_rejects_an_incomplete_record(self):
        (self.results["kvm"] / "result.json").write_text('{"status":"PASS","exit_code":0,"observed_markers":[]}')
        with self.assertRaisesRegex(ValueError, "required pass markers missing"):
            self.audit()

    def test_rejects_a_pass_report_without_matching_uart(self):
        (self.results["supm"] / "uart.log").write_text("not the original UART\n")
        with self.assertRaisesRegex(ValueError, "missing in uart.log"):
            self.audit()

    def test_rejects_an_input_change(self):
        (self.root / "ram").write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "input ram no longer matches"):
            self.audit()

    def test_rejects_a_changed_candidate(self):
        self.sim.write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "different simulator bytes"):
            self.audit()


class LP64DReplayTests(unittest.TestCase):
    def replay(self, lines, require_mixed=False):
        script = f"import sys; sys.stdout.buffer.write({lines!r}); sys.stdout.buffer.flush()"
        with tempfile.TemporaryDirectory() as tmp:
            with patch.object(sys, "stdout", io.TextIOWrapper(io.BytesIO(), encoding="utf-8")):
                return LP64D["replay"]([sys.executable, "-c", script], Path(tmp) / "uart.log", require_mixed)

    def test_requires_the_context_and_abi_markers_before_accepting(self):
        context = b"LP64D-CONTEXT-PASS tasks=2 rounds_per_task=64 fprs_per_task=32 fcsr=checked\n"
        self.assertEqual(self.replay(b"LP64D-ABI-PASS\r\n" + context + b"LP64D-TEST-PASS\n"), 0)
        self.assertEqual(self.replay(b"LP64D-TEST-FAIL fcsr\n"), 1)
        with self.assertRaisesRegex(RuntimeError, "without all required LP64D markers"):
            self.replay(b"LP64D-ABI-PASS\nLP64D-TEST-PASS\n")

    def test_optional_mixed_marker_is_required_for_new_images(self):
        context = b"LP64D-CONTEXT-PASS tasks=2 rounds_per_task=64 fprs_per_task=32 fcsr=checked\n"
        begin = b"LP64D-ABI-PASS\n" + context
        final = b"LP64D-TEST-PASS\n"
        self.assertEqual(self.replay(begin + LP64D["MIXED"] + b"\n" + final, True), 0)
        with self.assertRaisesRegex(RuntimeError, "without all required LP64D markers"):
            self.replay(begin + final, True)


if __name__ == "__main__":
    unittest.main()
