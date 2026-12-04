"""Negative and positive controls for the RAM latency evidence check."""
import unittest

from ram_shim_evidence import check_schedule


class RamShimEvidenceTest(unittest.TestCase):
    schedule = ["memory: initializing", "RAM_SHIM seed=89 ready_max=7 rsp=5..28 refresh=211/12"]

    def test_no_delay_arguments_required_for_plain_or_trace_only_runs(self):
        self.assertIsNone(check_schedule([], []))
        self.assertIsNone(check_schedule(["+RAM_SHIM_TRACE0_LO=ff"], []))

    def test_requested_fields_match_startup_evidence(self):
        self.assertIsNone(check_schedule(["+RAM_SHIM_SEED=89", "+RAM_SHIM_RSP_MIN=5",
                                          "+RAM_SHIM_RSP_MAX=28", "+RAM_SHIM_REFRESH_LEN=12"],
                                         self.schedule))

    def test_missing_shim_cannot_pass_with_an_architectural_success_marker(self):
        self.assertIn("no RAM_SHIM schedule marker",
                      check_schedule(["+RAM_SHIM_SEED=89"], ["test success!"]))

    def test_mismatched_or_conflicting_delay_is_rejected(self):
        self.assertIn("requested 40, observed 5",
                      check_schedule(["+RAM_SHIM_RSP_MIN=40"], self.schedule))
        self.assertIn("conflicting", check_schedule(
            ["+RAM_SHIM_SEED=23", "+RAM_SHIM_SEED=89"], self.schedule))
        self.assertIn("invalid", check_schedule(["+RAM_SHIM_REFRESH_PERIOD=x"], self.schedule))


if __name__ == "__main__":
    unittest.main()
