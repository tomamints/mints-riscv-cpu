import tempfile
import unittest
from pathlib import Path

from audit_rva23_replay import WFI_CASE, WFI_ELF, verify_wfi_disposition


class GuestWfiDisposition(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.direct = Path(tmp.name)
        for vu in (0, 1):
            for tw in (0, 1):
                for vtw in (0, 1):
                    (self.direct / f"vu-{vu}-tw-{tw}-vtw-{vtw}.elf.bin.hex.txt").write_text("test success!\n")
        self.row = {"case": WFI_CASE, "sha256": WFI_ELF, "status": "fail", "returncode": 1}
        self.log = self.direct / "act4.log"
        self.uart = (
            'RVCP-SUMMARY: TEST FAILED - Test File "InterruptsS_wfi_timeout_VS-00.S"\n'
            'RVCP: Failure: "Mismatch in trap signature!"\n'
            'RVCP: Trap handler mode: S-mode\n'
            'RVCP: Expected value: 0xdeadbeefdeadbeef\n'
            'RVCP: XCAUSE: 0x16\n'
            'RVCP: XTVAL: 0x10500073\n'
            'test failed!\n'
        )
        self.log.write_text(self.uart)

    def audit(self):
        return verify_wfi_disposition(self.row, self.log, self.direct)

    def test_preserves_the_upstream_verdict(self):
        result = self.audit()
        self.assertEqual(result["raw_status"], "fail")
        self.assertEqual(result["upstream_disposition"], "not-a-waiver")
        self.assertEqual(len(result["directed_irq_matrix"]), 8)

    def test_rejects_other_traps_or_other_binaries(self):
        self.log.write_text(self.uart.replace("0x16", "0x2"))
        with self.assertRaisesRegex(ValueError, "does not match"):
            self.audit()
        self.log.write_text(self.uart)
        self.row["sha256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "not the pinned WFI"):
            self.audit()

    def test_rejects_missing_or_failed_directed_evidence(self):
        log = self.direct / "vu-0-tw-0-vtw-1.elf.bin.hex.txt"
        log.write_text("test failed!\n")
        with self.assertRaisesRegex(ValueError, "did not complete"):
            self.audit()
        log.unlink()
        with self.assertRaisesRegex(ValueError, "Incomplete"):
            self.audit()
