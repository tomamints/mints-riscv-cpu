#!/usr/bin/env python3
"""Bounded proof of the actual iterative multiply unit's completion schedule."""

import argparse
from pathlib import Path
import re
import subprocess


TOP = """\
module latency_miter(
  input clk, rst, request,
  input [63:0] a, b, c, d,
  output ok, ok_wrong
);
  wire first, second;
  mulunit #(.WIDTH(64)) one(clk, rst, request, a, b, first, );
  mulunit #(.WIDTH(64)) two(clk, rst, request, c, d, second, );

  reg [6:0] age;
  always @(posedge clk or negedge rst)
    if (!rst) age <= 0;
    else age <= age + 1'b1;

  // One request immediately after reset. Match both the independent schedule
  // and the two copies, for arbitrary operands. Exact timing prevents an
  // always-low (never completes) validity signal from satisfying the proof.
  assign ok = (first == second) && (first == (age == 66));
  assign ok_wrong = (first == second) && (first == (age == 65));
endmodule
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path)
    parser.add_argument("--yosys", default="yosys")
    args = parser.parse_args()
    src = Path("src/muldivunit.sv").read_text()
    matches = re.findall(r"^module mulunit\b.*?^endmodule\b", src, re.MULTILINE | re.DOTALL)
    if len(matches) != 1:
        raise SystemExit("Expected exactly one mulunit in the production RTL")
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "latency.sv").write_text(matches[0] + "\n" + TOP)
    prep = "read_verilog -formal -sv latency.sv; prep -top latency_miter -flatten; async2sync; opt; "
    sat = "sat -seq 70 -set rst 1 -set-at 1 rst 0 -set request 0 -set-at 2 request 1 -set-def-inputs "
    for prop, options, marker in (("ok", "-verify", "no model found: SUCCESS"),
                                    ("ok_wrong", "-falsify", "model found: FAIL")):
        res = subprocess.run(
            [args.yosys, "-p", prep + sat + options + " -prove " + prop + " 1 -prove-skip 1"],
            cwd=args.out, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120,
        )
        (args.out / f"{prop}.log").write_text(res.stdout)
        if res.returncode or marker not in res.stdout:
            raise SystemExit(f"Unexpected result for {prop}. See {args.out / (prop + '.log')}")
    print("MULUNIT_LATENCY_PASS: arbitrary 64-bit data, one request, 70 steps; wrong-cycle control rejected")


if __name__ == "__main__":
    main()
