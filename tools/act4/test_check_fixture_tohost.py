import unittest

from check_fixture_tohost import find_symbols, verdicts_at


class FixtureTohostTests(unittest.TestCase):
    def test_extract_symbols(self):
        self.assertEqual(find_symbols("80001000 D tohost\n80000280 t halt\n80002000 D unrelated"),
                         {"tohost": 0x80001000, "halt": 0x80000280})

    def test_reject_missing_or_duplicate_symbols(self):
        with self.assertRaises(ValueError):
            find_symbols("80001000 D tohost")
        with self.assertRaises(ValueError):
            find_symbols("80001000 D tohost\n80000280 t halt\n80000300 t halt")

    def test_return_each_word_written_to_exact_mailbox(self):
        trace = """mem[W,0x0000000080001004] <- 0x00000001
mem[R,0x0000000080001000] -> 0x00000001
mem[W,0x0000000080001000] <- 0x0000000000000003
mem[W,0x0000000080001000] <- 0x00000001
"""
        self.assertEqual(verdicts_at(trace, 0x80001000), [3, 1])
        self.assertEqual(verdicts_at(trace, 0x80001004), [1])


if __name__ == "__main__":
    unittest.main()
