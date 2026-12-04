"""Controls for auditing mode-dependent ACT4 fixture selection."""

from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from audit_priv_selection import audit, unsupported_modes


def make_header(required, params=""):
    return (
        "##### START_TEST_CONFIG #####\n"
        f"# REQUIRED_EXTENSIONS: {required!r}\n{params}"
        "##### END_TEST_CONFIG #####\n"
    )


class PrivilegedSelectionTest(unittest.TestCase):
    def test_recognizes_unsupported_translation_metadata(self):
        self.assertEqual(unsupported_modes(make_header(["I", "Sv48"])), ["Sv48"])
        self.assertEqual(
            unsupported_modes(make_header(["I", "H"], "#   SV57X4_TRANSLATION: true\n")),
            ["SV57X4_TRANSLATION"],
        )

    def test_supported_modes_and_unrelated_constraints_are_not_excluded(self):
        self.assertEqual(
            unsupported_modes(make_header(["I", "Sv39"], "#   SV39X4_TRANSLATION: true\n")),
            [],
        )
        self.assertEqual(unsupported_modes(make_header(["I", "Sv57ish"])), [])

    def test_checks_that_every_applicable_case_was_selected(self):
        with TemporaryDirectory() as path:
            root = Path(path)
            (root / "generated-cases").write_text("applicable\nunsupported\n")
            (root / "applicable.S").write_text(make_header(["I", "Sv39"]))
            (root / "unsupported.S").write_text(make_header(["I", "Sv57"]))
            (root / "selected-cases").write_text("applicable\n")
            self.assertTrue(audit(root, root))
            (root / "selected-cases").write_text("")
            self.assertFalse(audit(root, root))


if __name__ == "__main__":
    unittest.main()
