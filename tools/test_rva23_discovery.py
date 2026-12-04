"""Fast checks of mismatched RTL builds and FDT announcements."""
from pathlib import Path
import runpy
import unittest


CHECKER = runpy.run_path(str(Path(__file__).with_name("check-rva23-discovery.py")))
CHECK = CHECKER["check"]
CANDIDATE = sorted(CHECKER["CANDIDATE"])
DEFINES = " ".join("-DSVCPU_EXPERIMENTAL_" + feature + "=1" for feature in CHECKER["NEEDED"])
COMBINED = f"PLATFORM_PROFILE=legacy RAM_BACKEND=sim -DSVCPU_CACHE_BLOCK_BYTES=64 {DEFINES}"
STANDARD = "PLATFORM_PROFILE=legacy RAM_BACKEND=sim"
CAND_DT = {
    "riscv,isa": ["rv64imafdcv_zba_zbb_zbs_zicbom_zicboz_zicntr_zicsr_zifencei"],
    "riscv,isa-base": ["rv64i"],
    "riscv,isa-extensions": CANDIDATE,
    "riscv,cbom-block-size": ["64"],
    "riscv,cboz-block-size": ["64"],
}
STD_DT = {"riscv,isa": ["rv64imac_zicsr"], "riscv,isa-base": [], "riscv,isa-extensions": [],
          "riscv,cbom-block-size": [], "riscv,cboz-block-size": []}


class DiscoveryTest(unittest.TestCase):
    def test_supported_pairs(self):
        CHECK(COMBINED, CAND_DT, True)
        CHECK(STANDARD, STD_DT, False)

    def test_different_hardware(self):
        with self.assertRaisesRegex(ValueError, "needs 64-byte"):
            CHECK(COMBINED.replace("BYTES=64", "BYTES=32"), CAND_DT, True)
        with self.assertRaisesRegex(ValueError, "missing architectural build flags"):
            CHECK(COMBINED.replace("-DSVCPU_EXPERIMENTAL_VECTOR_FP=1", ""), CAND_DT, True)
        with self.assertRaisesRegex(ValueError, "experimental units"):
            CHECK(STANDARD + " -DSVCPU_EXPERIMENTAL_VECTOR_CFG=0", STD_DT, False)

    def test_unqualified_extensions_cannot_be_advertised(self):
        for token in ("zkt", "zvkt", "sha", "supm", "rva23s64"):
            with self.subTest(token=token):
                with self.assertRaisesRegex(ValueError, "unqualified"):
                    CHECK(STANDARD, STD_DT | {"riscv,isa": [STD_DT["riscv,isa"][0] + "_" + token]}, False)
                with self.assertRaisesRegex(ValueError, "unqualified"):
                    CHECK(COMBINED, CAND_DT | {"riscv,isa-extensions": CANDIDATE + [token]}, True)

    def test_different_declaration(self):
        with self.assertRaisesRegex(ValueError, "does not match"):
            CHECK(COMBINED, CAND_DT | {"riscv,cboz-block-size": ["32"]}, True)
        with self.assertRaisesRegex(ValueError, "extension lists differ"):
            CHECK(COMBINED, CAND_DT | {"riscv,isa-extensions": sorted(set(CANDIDATE) - {"v"})}, True)
        with self.assertRaisesRegex(ValueError, "experimental features were advertised"):
            CHECK(STANDARD, STD_DT | {"riscv,isa": ["rv64imacb_zicsr"]}, False)
        with self.assertRaisesRegex(ValueError, "experimental features were advertised"):
            CHECK(STANDARD, CAND_DT, False)
        with self.assertRaisesRegex(ValueError, "candidate DT lacks"):
            CHECK(COMBINED, STD_DT, True)


if __name__ == "__main__":
    unittest.main()
