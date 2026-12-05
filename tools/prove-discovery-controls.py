#!/usr/bin/env python3
"""Lower production RTL plus verification observations, then prove with Yosys."""

import argparse
from pathlib import Path
import re
import subprocess


ROOT = Path(__file__).resolve().parent.parent


def once(source, old, new):
    if source.count(old) != 1:
        raise ValueError(f"Expected exactly one trace point: {old}")
    return source.replace(old, new, 1)


def observe_module(source, name, port, added_ports, assignments):
    begin = source.index(f"module {name}")
    finish = source.index("endmodule", begin)
    observed = once(source[begin:finish], port, port + ",\n" + added_ports)
    return source[:begin] + observed + assignments + "\n" + source[finish:]


def observed_mul_leaf():
    src = (ROOT / "src/muldivunit.sv").read_text()
    return observe_module(
        src, "mulunit #(", "output logic [(WIDTH*2)-1:0]  result",
        "    output logic [6:0] formal_phase,\n    output logic formal_legal",
        """
    assign formal_phase = state == Idle ? 7'd0 : state == Finish ? 7'd1 :
                          7'd66 - add_count[6:0];
    assign formal_legal = state == Idle || state == Finish ||
                         (state == AddLoop && add_count >= 0 && add_count <= WIDTH);
""")


def multiplier():
    src = observed_mul_leaf()
    child_out = "\t\t.result(mu_result)"
    src = once(src, child_out, child_out +
               ",\n\t\t.formal_phase(formal_child_phase),\n\t\t.formal_legal(formal_child_legal)")
    src = once(src, "\tmulunit #(", "\twire [6:0] formal_child_phase;\n"
               "\twire formal_child_legal;\n\tmulunit #(")
    return observe_module(
        src, "muldivunit(", "output UIntX      result",
        "    output logic [6:0] formal_phase,\n    output logic formal_legal",
        """
    assign formal_phase = state == Idle ? 7'd0 : state == Finish ? 7'd1 :
                          formal_child_phase + 1'b1;
    assign formal_legal = formal_child_legal && (state == Idle ?
                          (formal_child_phase == 0) : state == Finish ?
                          (formal_child_phase == 0) : state == WaitValid &&
                          formal_child_phase != 0 && is_mul);
""")


def arbiter():
    src = (ROOT / "src/ram_arbiter.sv").read_text()
    return observe_module(
        src, "ram_arbiter_cpu_prio (", "Membus.master out",
        "    output logic formal_busy, formal_owner_cpu, formal_legal",
        """
    assign formal_busy = astate == A_WAIT;
    assign formal_owner_cpu = last_is_cpu;
    assign formal_legal = astate == A_IDLE || astate == A_WAIT;
""")


def vector():
    src = (ROOT / "rtl/vector/vector_intunit.sv").read_text()
    # Cut the mask at its use as public execution control, not where v0
    # is read as an operand by merge/carry instructions.
    src = once(src, "bits[25] || select_mask);", "bits[25] || formal_mask_bit);")
    # Any concrete register-file read sequence is represented by these
    # unconstrained data snapshots. Only the selected public mask control
    # is shared. The miter checks the restricted operation classes, so
    # specialize these out-of-scope control predicates to false.
    src, write_sites = re.subn(r"vregs(?:\[[^\[\]]+\])+\s*<=\s*[^;]+;", ";", src)
    if not write_sites or re.search(r"vregs[^;]*<=", src):
        raise ValueError("Unrecognized register-file write in vector scheduler")
    for predicate in ("vector_is_memory(op)", "op == VINT_DIVREM", "op == VINT_COMPRESS", "op == VINT_FP_ITER"):
        names = {"vector_is_memory(op)": "memory_op", "op == VINT_DIVREM": "divrem",
                 "op == VINT_COMPRESS": "compress", "op == VINT_FP_ITER": "fp_iter"}
        src = once(src, f"wire {names[predicate]} = {predicate};", f"wire {names[predicate]} = 1'b0;")
    # Replace the pure ALU data result with an independent snapshot, before
    # Yosys elaborates the per-bit data loops. The data is not set to zero:
    # a future control dependency remains visible to the proof.
    start = src.index("\tlogic [XLEN-1:0] elem_result;")
    end = src.index("\n\twire src_mask_left", start)
    block = src[start:end]
    if not block.count("elem_result =") or re.search(r"\b(?!elem_result\b)([A-Za-z_][A-Za-z0-9_]*)\s*(?<![=!<>])=(?!=)", block):
        raise ValueError("Vector result block no longer writes only elem_result")
    src = src[:start] + "\twire UIntX elem_result = formal_alu_result;\n" + src[end:]
    launch = "valid && state == Run && multiply && lane_enabled"
    src = once(src, f".valid({launch}),", ".valid(formal_mul_launch),")
    src = once(src, ".rvalid(mul_reply), .result(mul_magnitude)",
               ".rvalid(mul_reply), .result(mul_magnitude), "
               ".formal_phase(formal_mul_phase), .formal_legal(formal_mul_legal)")
    src = observe_module(
        src, "vector_intunit (", "output UIntX scalar_result",
        """    input logic formal_mask_bit,
    input UIntX formal_alu_result,
    input logic [32*VECTOR_VLEN-1:0] formal_vregs,
    output logic [2:0] formal_state,
    output logic [6:0] formal_element, formal_mul_phase,
    output logic formal_schedule_legal, formal_mul_legal,
    output logic formal_mul_launch, formal_mul_reply""",
        f"""
    for (genvar r = 0; r < 32; r++)
        assign vregs[r] = formal_vregs[r*VECTOR_VLEN +: VECTOR_VLEN];
    assign formal_state = state;
    assign formal_element = element;
    assign formal_schedule_legal = state inside {{Idle, Run, MulWait, Done}};
    assign formal_mul_launch = {launch};
    assign formal_mul_reply = mul_reply;
""")
    return observed_mul_leaf() + "\n" + src


ISSUE_SLICE = """
import eei::*;
import corectrl::*;
module scalar_issue_slice (
    input logic clk, rst, exq_rvalid, memq_wready,
    input logic mems_valid, wbs_valid, mem_trap, csru_raise_trap, wb_trap,
    input logic [4:0] exs_rs1_addr, exs_rs2_addr, mems_rd_addr, wbs_rd_addr,
    input InstCtrl exs_ctrl, mems_ctrl, wbs_ctrl,
    input UIntX exs_op1, exs_op2,
    output logic exq_rready, memq_wvalid, exs_data_hazard,
    output logic exs_muldiv_accept, exs_muldiv_rvalid,
    output logic [6:0] formal_phase,
    output logic formal_legal,
    output logic [1:0] formal_requests
);
    struct packed { logic valid; } mems_expt;
    struct packed { logic raise_trap; } wbq_rdata;
    assign mems_expt.valid = mem_trap;
    assign wbq_rdata.raise_trap = wb_trap;
    logic mems_forward_valid, wbs_forward_valid;
    logic exs_rs1_mem_match, exs_rs2_mem_match, exs_rs1_wb_match, exs_rs2_wb_match;
    logic exs_rs1_mem_forward, exs_rs2_mem_forward, exs_rs1_wb_forward, exs_rs2_wb_forward;
    logic exs_mem_data_hazard, exs_wb_data_hazard;
    logic exs_valid, exs_stall, exs_muldiv_stall, exs_muldiv_valid, exs_muldiv_ready;
    logic exs_muldiv_is_requested, exs_muldiv_rvalided;
    UIntX exs_muldiv_result;
    assign formal_requests = {exs_muldiv_is_requested, exs_muldiv_rvalided};
"""


def scalar_issue():
    src = (ROOT / "src/core.sv").read_text()
    names = (
        "mems_forward_valid", "wbs_forward_valid", "exs_rs1_mem_match", "exs_rs2_mem_match",
        "exs_rs1_wb_match", "exs_rs2_wb_match", "exs_rs1_mem_forward", "exs_rs2_mem_forward",
        "exs_rs1_wb_forward", "exs_rs2_wb_forward", "exs_mem_data_hazard", "exs_wb_data_hazard",
        "exs_data_hazard", "exs_valid", "exs_muldiv_valid", "exs_muldiv_accept",
        "exs_muldiv_stall", "exs_stall",
    )

    def exact(pattern, label, flags=0):
        matches = re.findall(pattern, src, flags)
        if len(matches) != 1:
            raise ValueError(f"Expected one live issue control for {label}, found {len(matches)}")
        return matches[0]

    assigns = [exact(rf"\bassign\s+{name}\s*=[^;]+;", name) for name in names]
    regs = re.findall(r"^\talways_ff @\(posedge clk or negedge rst\) begin.*?^\tend\s*$",
                      src, flags=re.MULTILINE | re.DOTALL)
    blocks = []
    for reg in ("exs_muldiv_is_requested", "exs_muldiv_rvalided"):
        match = [block for block in regs if re.search(rf"\b{reg}\s*<=", block)]
        if len(match) != 1:
            raise ValueError(f"Expected one sequential driver for {reg}")
        blocks += match
    wrapper = exact(r"\bmuldivunit\s+mdu\s*\([^;]+;", "actual MDU instance")
    wrapper = once(wrapper, ".result (exs_muldiv_result)", ".result (exs_muldiv_result), "
                   ".formal_phase(formal_phase), .formal_legal(formal_legal)")
    for op in ("exq_rready", "memq_wvalid"):
        assigns.append("assign " + exact(rf"(?m)^\s*({op}\s*=[^;]+;)", op))
    return multiplier() + "\n" + ISSUE_SLICE + "\n".join(assigns + blocks + [wrapper, "endmodule"])


def amo_source():
    src = (ROOT / "src/amounit.sv").read_text()
    data_if = (ROOT / "src/core_data_if.sv").read_text()
    method = re.findall(r"function logic is_Zaamo\(\);\s*return ([^;]+);\s*endfunction", data_if)
    if len(method) != 1 or not src.count("slave.is_Zaamo()"):
        raise ValueError("Zaamo interface predicate changed")
    # Inline the actual interface predicate for sv2v's modport limitations.
    predicate = re.sub(r"\b(is_amo|amoop)\b", r"slave.\1", method[0])
    return src.replace("slave.is_Zaamo()", f"({predicate})")


def lrsc():
    return observe_module(
        amo_source(), "amounit (", "output logic           idle",
        "    output Addr formal_reserved_addr",
        "\n    assign formal_reserved_addr = reserved_addr;\n")


def zaamo():
    circuit = observe_module(
        amo_source(), "amounit (", "output logic           idle",
        "    output logic formal_between, formal_active, formal_zaamo_state,\n    output Addr formal_saved_addr",
        """
    assign formal_between = state == AMOLoadValid || state == AMOStoreReady;
    assign formal_active = state != Init;
    assign formal_saved_addr = slave_saved.addr;
    assign formal_zaamo_state = state inside {Init, AMOLoadReady, AMOLoadValid, AMOStoreReady, AMOStoreValid};
""")
    if "(amou_hold_dma_zaamo_write && dma_ram_membus.wen)" not in (ROOT / "src/top.sv").read_text():
        raise ValueError("Top-level Zaamo hold wiring no longer matches the composition")
    return circuit + "\n" + arbiter()


def lower(args, top, observed, inputs):
    obs_path = args.out / "observed.sv"
    obs_path.write_text(observed())
    source_files = [str(ROOT / f) for f in inputs]
    if top in ("ram_arbiter_contract", "zaamo_bus_contract", "lrsc_reservation_contract"):
        interfaces = ["membus_if.sv"]
        if top != "ram_arbiter_contract":
            interfaces.append("core_data_if.sv")
        for name in interfaces:
            # sv2v cannot parse imports in modports. Only signal ports are
            # elaborated here; the used is_Zaamo method is inlined above.
            source = (ROOT / "src" / name).read_text()
            source = "\n".join(line for line in source.splitlines()
                               if line.strip().split()[:1] != ["import"] or line.strip() == "import eei::*;")
            interface = args.out / name
            interface.write_text(re.sub(r",(?=\s*\);)", "", source) + "\n")
            source_files.append(str(interface))
    flags = ["-DSYNTHESIS=1", "-DSVCPU_CACHE_BLOCK_BYTES=64", "-DSVCPU_EXPERIMENTAL_ZAWRS=1"]
    if top in ("vector_timing_contract", "scalar_issue_contract"):
        flags += [f"-DSVCPU_EXPERIMENTAL_VECTOR_{name}=1" for name in ("CFG", "INT", "LDST", "FP")]
        # Express the existing file-scope import inside the package as well
        # for sv2v's package-function type lookup.
        corectrl = args.out / "corectrl.sv"
        source = (ROOT / "src/corectrl.sv").read_text()
        corectrl.write_text(once(source, "package corectrl;", "package corectrl;\nimport eei::*;"))
        source_files[source_files.index(str(ROOT / "src/corectrl.sv"))] = str(corectrl)
    result = subprocess.run(
        [args.sv2v, "--top", top, *flags, *source_files, str(obs_path),
         str(ROOT / "tb" / "formal" / (top + ".sv"))],
        capture_output=True, text=True, timeout=120,
    )
    (args.out / "lower.log").write_text(result.stderr)
    if result.returncode or not result.stdout:
        raise SystemExit(f"sv2v did not lower {top}; see {args.out / 'lower.log'}")
    (args.out / "design.v").write_text(result.stdout)


def run_sat(args, top, name, sat, marker):
    prep = f"read_verilog -formal -noautowire design.v; prep -top {top} -flatten; async2sync; opt; "
    log = args.out / (name + ".log")
    with log.open("w") as handle:
        result = subprocess.run([args.yosys, "-p", prep + sat], cwd=args.out,
                                stdout=handle, stderr=subprocess.STDOUT, timeout=180)
    with log.open() as handle:
        matched = any(marker in line for line in handle)
    if result.returncode or not matched:
        raise SystemExit(f"{top} {name} did not finish as expected; see {log}")


def prove(args, top, witness, bound):
    # LR/SC induction ranges over arbitrary binary flop states. Also check
    # the reset base separately with Yosys's explicit undefined-value model,
    # so unknown initial state does not mask a post-reset violation.
    lrsc_contract = top == "lrsc_reservation_contract"
    defined_inputs = "" if lrsc_contract else " -set-def-inputs"
    if lrsc_contract:
        run_sat(args, top, "reset-base",
                "sat -verify -seq 12 -set-at 1 rst 0 -set-def-inputs -prove invariant 1 -prove-skip 1",
                "SAT proof finished - no model found: SUCCESS")
    run_sat(args, top, "induction",
            f"sat -verify -tempinduct -seq 2 -maxsteps 5{defined_inputs} -prove invariant 1",
            "Induction step proven: SUCCESS")
    controls = {
        "muldiv_timing_contract": "-set rst 1 -set request 1 -set operation 0 -set word_op 0",
        "vector_timing_contract": (
            # vmul.vv v24,v8,v16, e8/m1, one lane, no public masking.
            "-set rst 1 -set valid 1 -set accept 1 -set public_mask 1 "
            "-set bits 2525506647 -set vtype 0 -set vl 1 -set vstart 0 -set vxrm 0 -set source_a 0 -set source_b 0"
        ),
        "scalar_issue_contract": "-set rst 1 -set valid 1 -set downstream_ready 1 "
                                 "-set mems_valid 0 -set wbs_valid 0",
    }.get(top, "")
    run_sat(args, top, "cover",
            f"sat -falsify -seq {bound} {controls} -set-at 1 rst 0 -set-def-inputs "
            f"-prove {witness} 0 -prove-skip 1 -show {witness} -show rst",
            "model found: FAIL")
    print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; induction and {witness} cover")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("phase", choices=("lower", "prove"))
    parser.add_argument("design", choices=("multiply", "arbiter", "vector", "scalar-issue", "zaamo", "lrsc"))
    parser.add_argument("out", type=Path)
    parser.add_argument("--sv2v", default="sv2v")
    parser.add_argument("--yosys", default="yosys")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    if args.design == "multiply":
        config = ("muldiv_timing_contract", multiplier, ("src/eei.sv",), "two_completions", 144)
    elif args.design == "arbiter":
        config = ("ram_arbiter_contract", arbiter, ("src/eei.sv",), "saw_both_masters", 8)
    elif args.design == "vector":
        config = ("vector_timing_contract", vector, ("src/eei.sv", "src/corectrl.sv"), "saw_mul_completion", 74)
    elif args.design == "scalar-issue":
        config = ("scalar_issue_contract", scalar_issue, ("src/eei.sv", "src/corectrl.sv"), "saw_execution", 76)
    elif args.design == "zaamo":
        config = ("zaamo_bus_contract", zaamo, ("src/eei.sv",), "saw_protected_write", 10)
    else:
        config = ("lrsc_reservation_contract", lrsc, ("src/eei.sv",), "saw_preserve_and_clear", 12)
    top, observed, inputs, witness, bound = config
    if args.phase == "lower":
        lower(args, top, observed, inputs)
    else:
        prove(args, top, witness, bound)


if __name__ == "__main__":
    main()
