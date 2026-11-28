"""Tests for validating and extracting the cache benchmark counter records."""

from pathlib import Path
import runpy
import tempfile
import unittest

from benchmark_results import cache_plan, cache_sample


TRACE = """[RETIRE] cycle=10 order=4 pc=80000000
[RETIRE] cycle=30 order=12 pc=80000020
test success!
[PERF-ICACHE] req=100 cacheable=100 hit=80 fill_hit=10 miss=10
[PERF-ICACHE] mem_req=40 mem_resp=40 lines=64 line_bytes=64
[PERF-ICACHE-STALL] demand_miss=20
[PERF-DCACHE] mem_req=24 mem_resp=24 lines=64 line_bytes=64
[PERF-DCACHE-MIX] load_hit=5 load_miss=3 store_hit=0 store_miss=11
[PERF-DCACHE-MEMWAIT] fill_req=3 fill_rsp=12
[PERF-MEMARB-STALL] d_high_wait=2
"""


class CachePlanTests(unittest.TestCase):
    def test_plan_keeps_byte_capacity_constant(self):
        self.assertEqual(cache_plan("2,1", "12,0"), [
            (32, 32, [0, 12]), (64, 16, [0, 12]),
            (32, 64, [0, 12]), (64, 32, [0, 12]),
        ])

    def test_invalid_points_rejected(self):
        for sizes, delays in (("1,3", "0"), ("1,1", "0"), ("16", "129"), ("2", "1,")):
            with self.subTest(sizes=sizes, delays=delays), self.assertRaises(ValueError):
                cache_plan(sizes, delays)


class CacheWayModelTests(unittest.TestCase):
    def test_extra_way_avoids_a_conflict_in_a_single_set(self):
        module = runpy.run_path(str(Path(__file__).with_name("estimate-cache-ways.py")))
        model = module["resident_load"]
        stream = [(0, False), (128, False), (0, True), (128, True)]
        self.assertEqual(model(stream, 128, 32, 1)["hits"], 0)
        self.assertEqual(model(stream, 128, 32, 2)["hits"], 2)


class CacheSampleTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.trace = Path(temp.name) / "sample.trace"
        self.symbols = self.trace.with_suffix(".symbols")
        self.symbols.write_text("80000000 T bench_start\n80000020 T bench_end\n")
        self.trace.write_text(TRACE)

    def test_counts_and_scopes(self):
        values = cache_sample(self.trace, self.symbols, block=64, lines=64)
        self.assertEqual((values["cycles"], values["instructions"]), (20, 8))
        self.assertEqual(values["cpi"], 2.5)
        self.assertEqual(values["icache_hit_rate"], 0.9)
        self.assertEqual(values["dcache_load_hit_rate"], 0.625)
        self.assertEqual(values["dcache_fill_response_wait"], 12)

    def test_wrong_geometry(self):
        with self.assertRaisesRegex(ValueError, "geometry"):
            cache_sample(self.trace, self.symbols, block=32, lines=64)

    def test_missing_success_marker(self):
        self.trace.write_text(TRACE.replace("test success!\n", ""))
        with self.assertRaisesRegex(ValueError, "did not finish"):
            cache_sample(self.trace, self.symbols, block=64, lines=64)

    def test_duplicate_counter(self):
        self.trace.write_text(TRACE + "[PERF-ICACHE-STALL] demand_miss=21\n")
        with self.assertRaisesRegex(ValueError, "Duplicate"):
            cache_sample(self.trace, self.symbols, block=64, lines=64)
