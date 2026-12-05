#!/usr/bin/env python3
"""Prove the actual iterative multiply unit's completion schedule."""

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


INDUCTION_TOP = """\
module latency_induction(
  input clk, rst, request,
  input [63:0] a, b, c, d,
  output invariant,
  output two_completions
);
  wire first, second, legal_first, legal_second;
  wire [6:0] phase_first, phase_second;
  mulunit #(.WIDTH(64)) one(
    .clk(clk), .rst(rst), .valid(request), .op1(a), .op2(b), .rvalid(first),
    .formal_phase(phase_first), .formal_legal(legal_first)
  );
  mulunit #(.WIDTH(64)) two(
    .clk(clk), .rst(rst), .valid(request), .op1(c), .op2(d), .rvalid(second),
    .formal_phase(phase_second), .formal_legal(legal_second)
  );

  // Independent deadline model: accept only when idle, signal a single
  // completion at the end, ignore requests while a product is in flight.
  reg [6:0] countdown;
  reg [1:0] completions;
  reg seen_reset = 1'b0;
  always @(posedge clk or negedge rst)
    if (!rst) seen_reset <= 1'b1;

  always @(posedge clk or negedge rst)
    if (!rst) begin
      countdown <= 0;
      completions <= 0;
    end else begin
      if (countdown != 0) countdown <= countdown - 1'b1;
      else if (request) countdown <= 66;
      if (first && completions != 2) completions <= completions + 1'b1;
    end

  assign invariant = !seen_reset || (
    legal_first && legal_second && countdown <= 66 &&
    phase_first == countdown && phase_second == countdown &&
    first == (countdown == 1) && second == (countdown == 1)
  );
  assign two_completions = seen_reset && (completions == 2);
endmodule
"""


def observe_control(rtl):
    # Add read-only ports to the extracted module, not product RTL. State and
    # count are used to strengthen induction, not treated as assumptions.
    original = "output logic [(WIDTH*2)-1:0]  result"
    if rtl.count(original) != 1 or rtl.count("endmodule") != 1:
        raise ValueError("Multiplier trace points changed")
    return rtl.replace(original, original + """,
    output logic [6:0] formal_phase,
    output logic formal_legal""").replace("endmodule", """\
    assign formal_legal = state == Idle || state == Finish ||
                         (state == AddLoop && add_count >= 0 && add_count <= WIDTH);
    assign formal_phase = state == Idle ? 7'd0 : state == Finish ? 7'd1 :
                          (7'd66 - add_count[6:0]);
endmodule""")


def prove(yosys, out, property_name, command, marker):
    res = subprocess.run([yosys, "-p", command], cwd=out, text=True,
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
    log = out / (property_name + ".log")
    log.write_text(res.stdout)
    if res.returncode or marker not in res.stdout:
        raise SystemExit(f"Unexpected result for {property_name}. See {log}")


def prove_repeated(yosys, out, rtl):
    (out / "induction.sv").write_text(observe_control(rtl) + "\n" + INDUCTION_TOP)
    prep = "read_verilog -formal -sv induction.sv; prep -top latency_induction -flatten; async2sync; opt; "
    prove(yosys, out, "induction", prep +
          "sat -verify -tempinduct -seq 2 -maxsteps 4 -set-def-inputs -prove invariant 1",
          "Induction step proven: SUCCESS")
    # Ensure that the assertion isn't only true because no request completes.
    prove(yosys, out, "repeated_cover", prep +
          "sat -falsify -seq 140 -set rst 1 -set-at 1 rst 0 -set request 1 "
          "-set-def-inputs -prove two_completions 0 -prove-skip 1",
          "model found: FAIL")
    print("MULUNIT_INDUCTION_PASS: arbitrary operand/request sequences after reset; two completions reachable")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path)
    parser.add_argument("--yosys", default="yosys")
    parser.add_argument("--induct", action="store_true", help="also prove repeated requests by induction")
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
        prove(args.yosys, args.out, prop, prep + sat + options + " -prove " + prop + " 1 -prove-skip 1", marker)
    print("MULUNIT_LATENCY_PASS: arbitrary 64-bit data, one request, 70 steps; wrong-cycle control rejected")
    if args.induct:
        prove_repeated(args.yosys, args.out, matches[0])


if __name__ == "__main__":
    main()
