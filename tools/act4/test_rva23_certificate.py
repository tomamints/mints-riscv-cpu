from pathlib import Path
import tempfile
import unittest

from run_rva23_certificate import classify, reconcile, selected_counts


class CertificateGateTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.log = Path(tmp.name) / "log.txt"

    def test_selected_counts_reject_duplicate_or_empty_input(self):
        self.log.write_text("| Suite | Tests |\n| --- | ---: |\n| H | 2 |\n")
        self.assertEqual(selected_counts(self.log), {"H": 2})
        self.log.write_text("| H | 2 |\n| H | 2 |\n")
        with self.assertRaisesRegex(ValueError, "Invalid suite"):
            selected_counts(self.log)
        self.log.write_text("no rows\n")
        with self.assertRaisesRegex(ValueError, "no suite counts"):
            selected_counts(self.log)

    def test_consistent_summary_requires_matching_elf_name_and_simulator_exit(self):
        self.log.write_text('RVCP-SUMMARY: TEST PASSED - Test File "suite/one.S"\ntest success!\n')
        self.assertEqual(classify(self.log, "one.S", 0)[0], "pass")
        self.assertEqual(classify(self.log, "two.S", 0)[0], "unconfirmed")
        self.assertEqual(classify(self.log, "one.S", 1)[0], "unconfirmed")
        self.log.write_text('test success!\n')
        self.assertEqual(classify(self.log, "one.S", 0)[0], "unconfirmed")

    def test_reported_failure_is_not_a_timeout_or_pass(self):
        self.log.write_text('RVCP-SUMMARY: TEST FAILED - Test File "one.S"\ntest failed!\n')
        self.assertEqual(classify(self.log, "one.S", 1)[0], "fail")
        self.log.write_text('RVCP-SUMMARY: TEST FAILED - Test File "one.S"\ntest success!\n')
        self.assertEqual(classify(self.log, "one.S", 0)[0], "unconfirmed")

    def test_reconcile_keeps_cases_without_an_elf_in_the_denominator(self):
        rows = [
            {"case": "priv/H/one.elf", "status": "pass"},
            {"case": "priv/H/two.elf", "status": "timeout"},
        ]
        report = reconcile({"H": 3, "S": 1}, rows)
        self.assertEqual(report["total"], {"selected": 4, "pass": 1, "timeout": 1, "not_run": 2})
        with self.assertRaisesRegex(ValueError, "Duplicate result"):
            reconcile({"H": 3}, rows + rows[:1])
        with self.assertRaisesRegex(ValueError, "More results than selected"):
            reconcile({"H": 1}, rows)
        with self.assertRaisesRegex(ValueError, "outside the selected suites"):
            reconcile({"S": 3}, rows)


if __name__ == "__main__":
    unittest.main()
