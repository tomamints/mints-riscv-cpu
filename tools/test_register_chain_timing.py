import unittest

from register_chain_timing import (
    SCALAR, VECTOR, chain_program, check_chain_results, expected_results, sail_register_writes,
)


class RegisterChainTimingTests(unittest.TestCase):
    def test_vector_keeps_instruction_chain_adjacent(self):
        asm = chain_program(True, 32, [(0, 0)], lmul=1).splitlines()
        start = asm.index("check_0:")
        self.assertEqual(asm[start:start + 12:2], [f"check_{i}:" for i in range(6)])
        self.assertEqual(asm[start + 1:start + 12:2], list(VECTOR))

    def test_vector_and_scalar_independent_result_model(self):
        self.assertEqual(expected_results(True, 8, 2, 3), (5, 10, 7, 5, 0, 5))
        self.assertEqual(expected_results(True, 64, 0, 0), (0, 0, 0, 0, 1, 7))
        self.assertEqual(expected_results(False, 64, 1, 0), (0, 1, 1, 1, 2))

    def test_sail_writes_are_bound_to_instruction_pc(self):
        trace = ["[9] [M]: 0x0000000080000028 (0x0002A293) addi ...",
                 "CSR ignored", "x5 <- 0xFFFFFFFFFFFFFFFF"]
        self.assertEqual(list(sail_register_writes(trace)), [(0x80000028, 0x2a293, 9, (1 << 64) - 1)])

    def test_reject_missing_or_wrong_result(self):
        syms = {f"check_{i}": i * 4 for i in range(len(SCALAR))}
        trace = [(i * 4, 0, 0, value) for i, value in enumerate((0, 1, 1, 1, 2))]
        check_chain_results(False, 64, [(1, 0)], syms, trace)
        for invalid in (trace[:-1], [*trace[:-1], (16, 0, 1, 3)]):
            with self.assertRaisesRegex(ValueError, "operation 4"):
                check_chain_results(False, 64, [(1, 0)], syms, invalid)


if __name__ == "__main__":
    unittest.main()
