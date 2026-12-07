from dataclasses import replace
import unittest

from check_lrsc_dma_retry_trace import Retire, Write, check_retry


class CheckLRSCTraceTests(unittest.TestCase):
    def setUp(self):
        self.base = 0x80000200
        addr = self.base + 4
        self.events = [
            Retire(10, 0, 5, False, addr),
            Retire(30, 4, 1, False, addr),
            Retire(50, 0, 42, False, addr),
            Retire(70, 4, 0, True, addr),
        ]
        self.writes = [Write(20, self.base, 0x0000002a0000002a, 0xff), Write(60, addr, 43 << 32, 0xf0)]
        self.args = dict(width=2, lr_pc=0, sc_pc=4, destination=self.base)

    def test_accepts_exact_single_write_after_retry(self):
        self.assertEqual(check_retry(self.events, self.writes, **self.args)[1:3],
                         (self.writes[0], self.events[1]))

    def test_guest_uses_the_virtual_alias(self):
        guest_events = [replace(e, addr=e.addr - 0x40000000) for e in self.events]
        self.assertEqual(check_retry(guest_events, self.writes, guest=True, **self.args)[1],
                         self.writes[0])
        with self.assertRaises(ValueError):
            check_retry(guest_events, self.writes, **self.args)

    def test_rejects_early_dma_lost_write_or_extra_write(self):
        extra = Write(24, self.base + 4, 6 << 32, 0xf0)
        for writes in ([replace(self.writes[0], cycle=9), self.writes[1]],
                       self.writes[:1], [*self.writes, extra]):
            with self.subTest(writes=writes), self.assertRaises(ValueError):
                check_retry(self.events, writes, **self.args)

    def test_rejects_incorrect_high_word_mask(self):
        with self.assertRaises(ValueError):
            check_retry(self.events, [self.writes[0], replace(self.writes[1], mask=0x0f)], **self.args)


if __name__ == "__main__":
    unittest.main()
