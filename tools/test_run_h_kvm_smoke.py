"""Check that the Linux smoke monitor rejects missing or reordered milestones."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


MONITOR = Path(__file__).with_name("run-h-kvm-smoke.py")
API = "MINTS-KVM: /dev/kvm API 12"
HOST = "KVM-HOST-SMOKE-PASS"
VECTOR = "KVM-VECTOR-CONTEXT-PASS"
BOOT = "KVM-GUEST-BOOT-BEGIN"
GUEST = "BUSYBOX-TEST-PASS"
DONE = "KVM-GUEST-SMOKE-PASS"


class SmokeMonitorTest(unittest.TestCase):
    def run_markers(self, lines, *flags):
        with tempfile.TemporaryDirectory() as tmp:
            return subprocess.run([
                sys.executable, str(MONITOR), "--log", str(Path(tmp) / "uart.log"),
                *flags, "--", sys.executable, "-c", f"print({chr(10).join(lines)!r})",
            ], capture_output=True, text=True)

    def test_complete(self):
        self.assertEqual(self.run_markers([API, HOST, BOOT, GUEST, DONE]).returncode, 0)
        self.assertEqual(self.run_markers([API, HOST, VECTOR, BOOT, GUEST, DONE], "--vector").returncode, 0)

    def test_host_only(self):
        self.assertEqual(self.run_markers([API, HOST], "--host-only").returncode, 0)
        self.assertEqual(self.run_markers([API, HOST], "--host-only", "--vector").returncode, 1)

    def test_incomplete_or_reordered(self):
        for lines, args in [
            ([HOST, BOOT, GUEST, DONE], ()),
            ([API, HOST, GUEST, BOOT, DONE], ()),
            ([API, HOST, BOOT, DONE], ()),
            ([API, HOST, BOOT, GUEST, DONE], ("--vector",)),
            ([API, HOST, VECTOR, BOOT, "Kernel panic", GUEST, DONE], ("--vector",)),
            ([API, HOST, BOOT, "Oops [#1]", GUEST, DONE], ()),
        ]:
            with self.subTest(lines=lines, args=args):
                self.assertEqual(self.run_markers(lines, *args).returncode, 1)

    def test_uart_with_interleaved_trace(self):
        lines = [
            API, HOST, BOOT,
            "BUSYBOX-[TRAP] pc=0000000000000000",
            "[RECENT] cycle=1",
            "[RETIRE] cycle=1",
            "TEST-[MEM-WATCH] cycle=2",
            "PASS", DONE,
        ]
        self.assertEqual(self.run_markers(lines).returncode, 0)
        lines[-2] = "FAIL"
        self.assertEqual(self.run_markers(lines).returncode, 1)

    def test_plain_linux(self):
        self.assertEqual(self.run_markers([GUEST], "--plain-linux").returncode, 0)
        self.assertEqual(self.run_markers([DONE], "--plain-linux").returncode, 1)

    def test_rvv(self):
        markers = [
            "RVV-DISCOVERY-PASS vlenb=16",
            "RVV-C-WORKLOAD-PASS lengths=12",
            "RVV-CONTEXT-PASS tasks=2 rounds_per_task=8 registers=32 csrs=4",
            "RVV-SIGNAL-PASS deliveries=8 registers=32 csrs=4",
            "RVV-TEST-PASS",
        ]
        self.assertEqual(self.run_markers(markers, "--rvv-userspace").returncode, 0)
        self.assertEqual(self.run_markers(markers[1:], "--rvv-userspace").returncode, 1)
        self.assertEqual(self.run_markers(markers[:-1], "--rvv-userspace").returncode, 1)
        error = [*markers[:-1], "RVV-TEST-FAIL context", markers[-1]]
        self.assertEqual(self.run_markers(error, "--rvv-userspace").returncode, 1)
        self.assertEqual(self.run_markers(markers, "--rvv-userspace", "--vector").returncode, 2)
        options = ("--rvv-userspace", "--candidate-discovery")
        self.assertEqual(self.run_markers(markers, *options).returncode, 1)
        supported = "RVA23-DISCOVERY-PASS V/B/Zicboz block=64"
        self.assertEqual(self.run_markers([markers[0], supported, *markers[1:]], *options).returncode, 0)
        self.assertEqual(self.run_markers(markers, "--candidate-discovery").returncode, 2)

    def test_discovery_negative(self):
        options = ("--discovery-negative",)
        passed = "RVA23-DISCOVERY-NEGATIVE-PASS no V/B/Zicboz"
        failed = "RVA23-DISCOVERY-NEGATIVE-FAIL baseline hardware probe"
        self.assertEqual(self.run_markers([passed], *options).returncode, 0)
        self.assertEqual(self.run_markers([failed, passed], *options).returncode, 1)
        self.assertEqual(self.run_markers(["RVV-TEST-PASS"], *options).returncode, 1)
        self.assertEqual(self.run_markers([passed], *options, "--vector").returncode, 2)


if __name__ == "__main__":
    unittest.main()
