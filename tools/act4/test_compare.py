"""Contract tests for comparing ACT4 runs without changing the input fixtures."""

from contextlib import redirect_stdout
from hashlib import sha256
from io import StringIO
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from compare import ELFS, compare, report, stage, triage


class TestCompare(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.old = Path(tmp.name) / "old"
        self.new = Path(tmp.name) / "new"
        for run in (self.old, self.new):
            (run / ELFS).mkdir(parents=True)
            (run / "config").mkdir()
            (run / "results").mkdir()
            (run / "source-revision").write_text("upstream-pin\n")
            (run / "generator-image").write_text("generator-id\n")
            (run / "config/sail.json").write_text("{}")
            (run / ELFS / "case.elf").write_bytes(b"ELF fixture")
            (run / "elf.sha256").write_text(f"{sha256(b'ELF fixture').hexdigest()}  {run / ELFS}/case.elf\n")
            self.result(run, "PASS")

    @staticmethod
    def result(run, status):
        (run / "results/result.txt").write_text(
            f"Test Result : {int(status == 'PASS')} / 1\n{status} : {run / ELFS}/case.elf.bin.hex\n"
        )

    def test_regression(self):
        self.result(self.new, "FAIL")
        output = StringIO()
        with redirect_stdout(output):
            self.assertEqual(compare(self.old, self.new), 1)
        self.assertIn("REGRESSION case.elf", output.getvalue())

    def test_config_change_is_not_regression(self):
        (self.new / "config/sail.json").write_text('{"different":true}')
        with self.assertRaisesRegex(ValueError, "configuration"):
            compare(self.old, self.new)

    def test_missing_result_rejected(self):
        (self.new / "results/result.txt").write_text("Test Result : 0 / 0\n")
        with self.assertRaisesRegex(ValueError, "incomplete"):
            compare(self.old, self.new)

    def test_profile_change_is_not_regression(self):
        (self.new / "profile").write_text("rv64gc\n")
        with self.assertRaisesRegex(ValueError, "profiles differ"):
            compare(self.old, self.new)

    def test_replay_preserves_profile(self):
        (self.old / "profile").write_text("rv64gc\n")
        out = self.old.parent / "replay"
        out.mkdir()
        stage(self.old, out)
        self.assertEqual((out / "profile").read_text(), "rv64gc\n")

    def test_report_lists_failures(self):
        (self.new / "profile").write_text("rv64gc\n")
        self.result(self.new, "FAIL")
        output = StringIO()
        with redirect_stdout(output):
            report(self.new)
        self.assertIn("ACT4 rv64gc: 0/1 pass", output.getvalue())
        self.assertIn("FAIL case.elf", output.getvalue())

    def test_triage_distinguishes_no_output_from_self_check(self):
        self.result(self.new, "FAIL")
        log = self.new / "results/_repo_generated_mints-rv64_elfs_case.elf.bin.hex.txt"
        for content, status in (("", "no-output=1"), ("test failed!\n%Error", "self-check-failed=1")):
            with self.subTest(status=status):
                log.write_text(content)
                output = StringIO()
                with redirect_stdout(output):
                    triage(self.new)
                self.assertIn(status, output.getvalue())

    def test_replay_detects_modified_elf(self):
        (self.old / ELFS / "case.elf").write_bytes(b"Changed")
        out = self.old.parent / "replay"
        out.mkdir()
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            stage(self.old, out)


if __name__ == "__main__":
    unittest.main()
