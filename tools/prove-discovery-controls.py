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


def observe_vector_writes(src):
    # Substitute a write-port event for each real assignment, preserving
    # its original control and dynamic register/element selectors.
    src = once(src, "for (int r = 0; r < 32; r++) vregs[r] <= '0;", "")
    sites = 0

    def observe(match):
        nonlocal sites
        reg, part = match.groups()
        if part not in (None, "63:0", "element"):
            raise ValueError(f"Unrecognized vector register write slice: {part}")
        sites += 1
        if sites >= 16:
            raise ValueError("Vector write witness no longer fits four bits")
        bit = "element" if part == "element" else "'0"
        return (f"begin formal_write_site <= 4'd{sites}; "
                f"formal_write_reg <= {reg}; formal_write_bit <= {bit}; end")

    src = re.sub(r"\bvregs\[([^\[\]\n]+)\](?:\[([^\[\]\n]+)\])?\s*<=\s*[^;]+;", observe, src)
    if not sites or re.search(r"vregs[^;]*<=", src):
        raise ValueError("Unrecognized register-file write in vector scheduler")
    return once(src, "\talways_ff @(posedge clk or negedge rst) begin\n",
                "\talways_ff @(posedge clk or negedge rst) begin\n"
                "\t\tformal_write_site <= '0;\n"
                "\t\tformal_write_reg <= '0;\n"
                "\t\tformal_write_bit <= '0;\n")


def vector():
    src = (ROOT / "rtl/vector/vector_intunit.sv").read_text()
    # Cut the mask at its use as public execution control, not where v0
    # is read as an operand by merge/carry instructions.
    src = once(src, "bits[25] || select_mask);", "bits[25] || formal_mask_bit);")
    # Any concrete register-file read sequence is represented by these
    # unconstrained data snapshots. Only the selected public mask control
    # is shared. The miter checks the restricted operation classes, so
    # specialize these out-of-scope control predicates to false.
    src = observe_vector_writes(src)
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
    output logic [2:0] formal_state, formal_field,
    output logic [6:0] formal_element, formal_mul_phase,
    output logic [3:0] formal_write_site,
    output logic [4:0] formal_write_reg,
    output logic [6:0] formal_write_bit,
    output logic formal_schedule_legal, formal_mul_legal,
    output logic formal_mul_launch, formal_mul_reply""",
        f"""
    for (genvar r = 0; r < 32; r++)
        assign vregs[r] = formal_vregs[r*VECTOR_VLEN +: VECTOR_VLEN];
    assign formal_state = state;
    assign formal_field = field;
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


RETIRE_PATH = """
module scalar_retire_path (
    input logic clk, rst, memq_wvalid, mem_control_hazard,
    input logic memu_stall, mems_translation_flush_wait, mems_fence_wait,
    input logic mems_fp_iter_wait, mems_wrs_wait, mems_vector_wait,
    input logic csru_raise_trap, csru_trap_return,
    input logic [7:0] tag,
    input logic [63:0] payload,
    output logic memq_wready, memq_rvalid, memq_rready, wbq_rvalid, architectural_retire, wb_trap,
    output logic [7:0] wb_tag,
    output logic [63:0] wb_payload,
    output logic wb_gpr_write,
    output logic [4:0] wb_gpr_target
);
    typedef struct packed {
        logic [7:0] tag;
        logic [63:0] alu_result;
        logic raise_trap;
    } packet_t;
    packet_t memq_wdata, memq_rdata, wbq_wdata, wbq_rdata;
    logic wbq_wready, wbq_wvalid, wbq_rready;
    logic wbs_valid;
    struct packed { logic rwb_en; } wbs_ctrl;
    logic [4:0] wbs_rd_addr;
    wire [31:0] wbs_inst_bits = {20'd0, wb_tag[4:0], 7'd0};
    assign wbs_ctrl.rwb_en = wb_tag[5];
    assign memq_wdata = {tag, payload, 1'b0};
    assign wbq_wdata.tag = memq_rdata.tag;
    assign wb_tag = wbq_rdata.tag;
    assign wb_trap = wbq_rdata.raise_trap;
    assign wb_payload = wbq_rdata.alu_result;
"""


def scalar_retire():
    src = (ROOT / "src/core.sv").read_text()

    def exact(pattern, point, flags=0):
        found = re.findall(pattern, src, flags)
        if len(found) != 1:
            raise ValueError(f"Expected one live retirement point for {point}")
        return found[0]

    data = ("wbq_wdata.raise_trap", "wbq_wdata.alu_result")
    names = ("memq_rready", "wbq_wvalid", "wbq_rready")
    assigns = [exact(rf"(?m)^\s*({re.escape(name)}\s*=[^;]+;)", name) for name in names]
    assigns += [exact(rf"(?m)^\s*({re.escape(name)}\s*=[^;]+;)", name) for name in data[:1]]
    # This is the integer data copy only, not the optional FP result path.
    assigns.append(exact(r"(?m)^\s*(wbq_wdata\.alu_result\s*=\s*memq_rdata\.alu_result;)", data[1]))
    assigns.append(exact(r"\bassign architectural_retire\s*=[^;]+;", "architectural retirement").removeprefix("assign "))
    for name in ("wbs_valid", "wbs_rd_addr"):
        assigns.append(exact(rf"\bassign ({name}\s*=[^;]+;)", name))
    gpr_write, gpr_target = exact(r"\bif\s*\(([^\n]+)\)\s*begin\s*regfile\[([^]]+)\]\s*<=\s*wbs_wb_data;",
                                  "architectural register-file write")
    assigns += [f"wb_gpr_write = {gpr_write};", f"wb_gpr_target = wb_gpr_write ? {gpr_target} : 5'd0;"]
    fifo = []
    for width, name in (("memq_type", "ex_mem_fifo"), ("wbq_type", "mem_wbq_fifo")):
        found = exact(rf"\bfifo#\(\s*\.DATA_WIDTH\(\$bits\({width}\)\)[^(]+"
                      rf"\(1\)\s*\){name}\s*\([^;]+;", name)
        fifo.append(once(found, f"$bits({width})", "$bits(packet_t)"))
    return RETIRE_PATH + "\n".join([f"assign {line}" for line in assigns] + fifo + ["endmodule"])


def vector_handoff():
    src = (ROOT / "src/core.sv").read_text()

    def assignment(name, source=src):
        matches = re.findall(rf"\b{re.escape(name)}\s*=\s*([^;]+);", source)
        if len(matches) != 1:
            raise ValueError(f"Expected one live vector handoff assignment for {name}")
        return matches[0]

    vector = src[src.index("wire mems_vector_valid"):src.index("vector_intunit vint")]
    names = (
        "mems_valid", "mems_vector_valid", "mems_vector_commit", "mems_vector_wait",
        "memq_rready", "wbq_wvalid",
    )
    assigns = [f"assign {name} = {assignment(name, vector if name == 'mems_vector_wait' else src)};"
               for name in names]
    payload = assignment("wbq_wdata.csr_rdata")
    payload = once(payload, "`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT", "")
    payload = once(payload, "`endif", "")
    return """module vector_handoff_path (
    input corectrl::InstCtrl mems_ctrl,
    input logic memq_rvalid, vector_done, wbq_wready, csru_raise_trap, memu_stall,
    input logic mems_translation_flush_wait, mems_fence_wait, mems_fp_iter_wait, mems_wrs_wait,
    input logic [63:0] vector_scalar_result, csru_rdata,
    output logic mems_vector_valid, mems_vector_commit, mems_vector_wait,
    output logic memq_rready, wbq_wvalid, output logic [63:0] payload
);
    import corectrl::*;
    logic mems_valid;
""" + "\n".join(assigns) + f"\nassign payload = {payload};\nendmodule\n"


def scalar_pipeline():
    src = (ROOT / "src/core.sv").read_text()
    body = (ROOT / "tb/formal/scalar_pipeline_path.svh").read_text()
    found = re.findall(r"\bfifo#\(\s*\.DATA_WIDTH\(\$bits\(exq_type\)\)[^(]+"
                       r"\(1\)\s*\)id_ex_fifo\s*\([^;]+;", src)
    if len(found) != 1:
        raise ValueError("Expected one live scalar ID/EX FIFO")
    fifo = once(found[0], "$bits(exq_type)", "$bits(instruction_packet)")
    live = [fifo]
    for name in ("i_membus.rready", "exq_wvalid"):
        found = re.findall(rf"(?m)^\s*({re.escape(name)}\s*=[^;]+;)", src)
        if len(found) != 1:
            raise ValueError(f"Expected one live scalar fetch assignment for {name}")
        live.append("assign " + found[0].replace("i_membus.", "fetch_"))
    retire = once(scalar_retire(), "output logic [7:0] wb_tag,",
                  "output logic [7:0] wb_tag, mem_tag,")
    retire = once(retire, "assign wb_tag = wbq_rdata.tag;",
                  "assign wb_tag = wbq_rdata.tag;\n    assign mem_tag = memq_rdata.tag;")
    return "\n".join((scalar_issue(), scalar_ex_redirect(), retire, once(body, "LIVE_SCALAR_FIFO", "\n".join(live))))


def vector_register_chain():
    src = (ROOT / "rtl/vector/vector_intunit.sv").read_text()
    # The fixture asserts that the actual decoder selects only these five
    # operations. Omit pure data ALU cases outside that set before Yosys
    # expands loops such as bit scans. Keep the register array, every
    # write site, mask compare, scheduler and operand routing intact.
    start = src.index("\tlogic [XLEN-1:0] elem_result;")
    end = src.index("\n\twire src_mask_left", start)
    original = src[start:end]
    kept = []
    for opcode in ("VINT_MOV", "VINT_ADD", "VINT_MERGE"):
        cases = re.findall(rf"(?m)^\s*[^:;\n]*\b{opcode}\b[^:;\n]*: elem_result = ([^;]+);$", original)
        if len(cases) != 1:
            raise ValueError(f"Expected one live ALU expression for {opcode}")
        kept.append(f"{opcode}: elem_result = {cases[0]};")
    src = src[:start] + "\n".join((
        "    logic [XLEN-1:0] elem_result;",
        "    always_comb case (op)",
        *kept,
        "      default: elem_result = '0;",
        "    endcase",
    )) + "\n" + src[end:]
    # The fixed e32,m1 sequence uses physical v0/v8/v16/v24/v28.
    # Keep all 128 bits and the live writes of those five registers.
    # Route any other address to an extra slot, and check the addresses
    # of actual operand/write accesses separately in the harness.
    src = once(src, "logic [VECTOR_VLEN-1:0] vregs [32];",
               "logic [VECTOR_VLEN-1:0] vregs [6];")
    src = once(src, "for (int r = 0; r < 32; r++) vregs[r] <= '0;", "FORMAL_REGISTER_RESET")
    src, count = re.subn(r"\bvregs\[([^]\n]+)\]", r"vregs[formal_reg(5'(\1))]", src)
    if count < 12:
        raise ValueError("Expected the live vector register accesses")
    src = once(src, "FORMAL_REGISTER_RESET", "for (int r = 0; r < 6; r++) vregs[r] <= '0;")
    return observe_module(
        src, "vector_intunit (", "output UIntX scalar_result",
        """    output logic [2:0] observed_state,
    output logic [6:0] observed_element,
    output logic observed_register_route""",
        """
    function automatic logic [2:0] formal_reg(input logic [4:0] address);
        case (address)
            0: return 0;
            8: return 1;
            16: return 2;
            24: return 3;
            28: return 4;
            default: return 5;
        endcase
    endfunction
    assign observed_state = state;
    assign observed_element = element;
    wire known_src = formal_reg(5'(vs2 + source_register_offset)) != 5;
    wire known_rhs = formal_reg(5'(vs1 + rhs_register_offset)) != 5;
    wire known_dst = formal_reg(write_reg) != 5;
    always_comb case (op)
        VINT_MOV: observed_register_route = known_dst;
        VINT_ADD: observed_register_route = known_src && known_rhs && known_dst;
        VINT_MASK_CMP: observed_register_route = known_src && formal_reg(vd) != 5;
        VINT_MERGE: observed_register_route = known_src && known_dst;
        VINT_EXTRACT: observed_register_route = formal_reg(vs2) != 5;
        default: observed_register_route = 0;
    endcase
""",
    )


def vector_pipeline():
    src = (ROOT / "src/core.sv").read_text()
    shell = (ROOT / "tb/formal/vector_pipeline_path.svh").read_text()
    live = []
    for name in ("i_membus.rready", "exq_wvalid", "exq_rready", "memq_wvalid", "wbq_rready",
                 "wbq_wdata.raise_trap", "architectural_retire", "wbs_rd_addr"):
        found = re.findall(rf"(?m)^\s*(?:assign\s+)?({re.escape(name)}\s*=[^;]+;)", src)
        if len(found) != 1:
            raise ValueError(f"Expected one live vector pipeline assignment for {name}")
        live.append("assign " + found[0].replace("i_membus.", "fetch_"))
    live_control = vector_handoff()
    for name, width in (("id_ex_fifo", "exq_type"), ("ex_mem_fifo", "memq_type"),
                        ("mem_wbq_fifo", "wbq_type")):
        found = re.findall(rf"\bfifo#\(\s*\.DATA_WIDTH\(\$bits\({width}\)\)[^(]+"
                           rf"\(1\)\s*\){name}\s*\([^;]+;", src)
        if len(found) != 1:
            raise ValueError(f"Expected one live vector pipeline FIFO for {name}")
        live.append(once(found[0], f"$bits({width})",
                         "$bits(wb_packet)" if name == "mem_wbq_fifo" else "$bits(Inst)"))
    writes = re.findall(r"\bif\s*\(([^\n]+)\)\s*begin\s*regfile\[([^]]+)\]\s*<=\s*wbs_wb_data;", src)
    if len(writes) != 1 or writes[0][1] != "wbs_rd_addr":
        raise ValueError("Vector pipeline GPR write point changed")
    live.append(f"assign gpr_write = {writes[0][0]};")
    checks = (ROOT / "tb/formal/vector_timing_contract.sv").read_text()
    scope = re.findall(r"wire eligible = decoded inside \{[^}]+\};", checks)
    if len(scope) != 1:
        raise ValueError("Vector timing scope changed")
    shell = once(shell, "LIVE_VECTOR_SCOPE", scope[0])
    shell = once(shell, "LIVE_FIFO_CONTROL", "\n".join(live))
    return vector() + "\n" + live_control + "\n" + shell


def scalar_ram_lanes():
    src = (ROOT / "src/memunit.sv").read_text()

    def exact(pattern):
        values = re.findall(pattern, src, re.S)
        if len(values) != 1:
            raise ValueError(f"Expected one live scalar RAM lane point: {pattern}")
        return values[0]

    funcs = [exact(rf"function automatic [^;]+\b{name}\s*\([^;]+;.*?endfunction")
             for name in ("access_size_bytes", "byte_mask", "extract_load_data", "split_store_second_wdata")]
    first_data = exact(r"req_wdata\s*<=\s*(rs2\s*<<[^;]+);")
    crossing = exact(r"req_crosses_word\s*<=\s*(!ctrl\.is_amo\s*&&[^;]+);")
    first_mask = exact(r"(if\s*\(!ctrl\.is_amo\s*&&[^;]+req_wmask\s*<=\s*[^;]+;\s*end else begin\s*req_wmask\s*<=\s*[^;]+;\s*end)")
    second_data = exact(r"membus\.wdata\s*=\s*(req_wen\s*\?\s*split_store_second_wdata[^;]+);")
    second_mask = exact(r"membus\.wmask\s*=\s*(req_wen\s*\?\s*byte_mask[^;]+);")
    substitutions = {
        "rs2": "store_data", "addr[2:0]": "offset", "ctrl.funct3": "funct3",
        "ctrl.is_amo": "1'b0", "req_wmask": "mask[7:0]", "req_wen": "crosses",
        "req_rs2": "store_data", "req_offset": "offset", "req_size": "size",
    }

    def subst(expr):
        for old, new in substitutions.items():
            expr = re.sub(rf"(?<![\w.]){re.escape(old)}(?!\w)", lambda _: new, expr)
        return expr

    return """import eei::*;
module scalar_ram_lanes_path (
    input logic [2:0] offset, funct3,
    input UIntX store_data,
    input logic [127:0] ram_data,
    output UIntX load_data, store_first, store_second,
    output logic [15:0] mask,
    output logic crosses
);
    logic [3:0] size;
""" + "\n".join(funcs) + f"""
    assign size = access_size_bytes(funct3[1:0]);
    assign crosses = {subst(crossing)};
    assign store_first = {subst(first_data)};
    assign store_second = {subst(second_data)};
    assign mask[15:8] = {subst(second_mask)};
    always_comb begin
        {subst(first_mask).replace('<=', '=')}
    end
    assign load_data = extract_load_data(ram_data, offset, funct3);
endmodule
"""


def scalar_ex_redirect():
    src = (ROOT / "src/core.sv").read_text()
    names = (
        "ex_early_jalr_pc_next", "ex_early_jalr_misaligned", "ex_early_branch_pc_next",
        "ex_early_branch_taken", "ex_early_branch_misaligned", "ex_early_branch_prediction_correct",
        "ex_early_jalr_prediction_correct", "ex_early_jal_redirect", "ex_early_jalr_redirect",
        "ex_early_branch_redirect", "control_hazard",
    )
    assigns = []
    for name in names:
        live = re.findall(rf"\bassign\s+{name}\s*=[^;]+;", src)
        if len(live) != 1:
            raise ValueError(f"Expected one live EX redirect assignment for {name}")
        assigns.append(live[0].replace("exq_rdata.expt.valid", "exs_inst_expt"))
    return """import eei::*;
import corectrl::*;
module scalar_ex_redirect_path (
    input Inst exs_inst_bits,
    input InstCtrl exs_ctrl,
    input logic exs_inst_expt, exs_valid, exq_rready, mem_control_hazard,
    input Addr exs_pc, exs_imm, exs_predicted_next_pc, exs_alu_result,
    input logic exs_predicted_taken, exs_brunit_take,
    output logic control_hazard
);
    Addr ex_early_jalr_pc_next, ex_early_branch_pc_next;
    logic ex_early_jalr_misaligned, ex_early_branch_taken, ex_early_branch_misaligned;
    logic ex_early_branch_prediction_correct, ex_early_jalr_prediction_correct;
    logic ex_early_jal_redirect, ex_early_jalr_redirect, ex_early_branch_redirect;
""" + "\n".join(assigns) + "\nendmodule\n"


def aligned_fetch():
    src = (ROOT / "src/inst_fetcher.sv").read_text()
    rvc = (ROOT / "src/rvc_converter.sv").read_text()

    def case(source, pattern, tag):
        groups = re.findall(pattern, source, re.S)
        if len(groups) != 1:
            raise ValueError(f"Expected one live aligned-fetch point for {tag}")
        return groups[0]

    parcel = case(src, r"(unique case \(issue_pc_offset\)\s+3'd0: rvcc_inst16.+?endcase)", "16-bit parcel")
    parcel = once(parcel.replace("fetch_fifo_rdata.bits", "rdata"), "unique case (issue_pc_offset)",
                  "case (offset)")
    word = case(src, r"(case \(offset\)\s+3'd0: issue_fifo_wdata_raw\.bits.+?endcase)", "32-bit word")
    kind = case(rvc, r"\bis_rvc = (.*?);", "compressed length")
    return (
        "module aligned_fetch_path(input logic [63:0] rdata, input logic [2:0] offset,\n"
        "    output logic [15:0] rvcc_inst16, output logic [31:0] instr_word, output logic is_rvc);\n"
        "always_comb begin\n" + parcel + "\n" + word.replace("issue_fifo_wdata_raw.bits", "instr_word") +
        "\nend\nassign is_rvc = " + kind.replace("inst16[", "rvcc_inst16[") + ";\nendmodule\n"
    )


def discovery_ram_map():
    def extract(name, pattern):
        items = re.findall(pattern, (ROOT / "src" / name).read_text(), re.S)
        if len(items) != 1:
            raise ValueError(f"Expected one address-classification point in {name}: {pattern}")
        return items[0]

    mem = "memunit.sv"
    body = [
        extract(mem, r"localparam Addr MMAP_RAM_END\s*=\s*[^;]+;"),
        extract(mem, r"function automatic logic is_ram_memory\b.*?endfunction"),
        extract(mem, r"function automatic logic is_normal_memory\b.*?endfunction"),
        extract("inst_fetcher.sv", r"function automatic logic fetch_is_executable\b.*?endfunction"),
        extract("top.sv", r"function automatic logic \[RAM_ADDR_WIDTH-1:0\] addr_to_ramaddr\b.*?endfunction"),
    ]
    return "\n".join([
        "module discovery_ram_map(input eei::Addr pa, input eei::Addr dbg_addr,",
        "    output logic routed_ram, normal_data, ram_data, executable,",
        "    output logic [eei::RAM_ADDR_WIDTH-1:0] word_index);",
        "    import eei::*;",
        *body,
        "    assign routed_ram = mmap_decode(pa, dbg_addr) == MMAP_RAM;",
        "    assign ram_data = is_ram_memory(pa);",
        "    assign normal_data = is_normal_memory(pa);",
        "    assign executable = fetch_is_executable(pa);",
        "    assign word_index = addr_to_ramaddr(pa - MMAP_RAM_BEGIN);",
        "endmodule",
    ])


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



LRSC_PATH_PREFIX = """
import eei::*;
module lrsc_progress_path (
    input logic clk, rst,
    core_data_if.slave upstream,
    Membus.slave i_membus, dma_ram_membus,
    Membus.master arb_ram_membus,
    output logic reservation, cpu_ram_fire, data_mmio_fire, sc_handoff
);
    Membus d_membus(), mmio_membus(), mmio_ram_membus(), mmio_rom_membus(),
           dbg_membus(), aclint_membus(), plic_membus(), mmio_dma_membus(), uart_membus();
    logic memarb_last_i, memarb_issue_is_i, memarb_select_d, d_membus_low_priority;
    wire fence_drain = 1'b0;
    wire Addr MMAP_DBG_ADDR = Addr'(64'h40000000);
    wire amou_master_is_sc, amou_hold_dma_zaamo_write;
    assign cpu_ram_fire = mmio_ram_membus.valid && mmio_ram_membus.ready;
    assign data_mmio_fire = d_membus.valid && d_membus.ready;
    assign sc_handoff = amou_master_is_sc && d_membus.ready;
    lrsc_unused_device rom(mmio_rom_membus), dbg(dbg_membus), timer(aclint_membus),
                       plic(plic_membus), dma_regs(mmio_dma_membus), uart(uart_membus);
    amounit atomic (
        .clk(clk), .rst(rst), .reservation_clear(1'b0),
        .reservation_valid(reservation), .slave(upstream),
        .slave_low_priority(1'b0), .master_low_priority(d_membus_low_priority),
        .master(d_membus), .master_is_sc(amou_master_is_sc),
        .hold_dma_zaamo_write(amou_hold_dma_zaamo_write),
        DMA_CONNECTIONS
    );
"""

LRSC_PATH_SUFFIX = """
endmodule

module lrsc_unused_device (Membus.slave device);
    assign device.ready = 1'b0;
    assign device.rvalid = 1'b0;
    assign device.rdata = 0;
endmodule
"""


def ram_path_components():
    top = (ROOT / "src/top.sv").read_text()

    def exact(pattern, label):
        matches = re.findall(pattern, top, re.MULTILINE | re.DOTALL)
        if len(matches) != 1:
            raise ValueError(f"Expected one live RAM-path component for {label}, found {len(matches)}")
        return matches[0]

    # Preserve the actual CPU request mux and its separate response-owner FF.
    owner = exact(r"(^    always_ff @\(posedge clk or negedge rst\) begin\n"
                  r"        if \(!rst\) begin\n            memarb_last_i.*?^    end$)", "instruction/data response owner")
    mux = exact(r"(^    always_comb begin\n(?:(?!^    end$).)*?"
                r"^        memarb_select_d = .*?^    end$)", "instruction/data request mux")
    mmio = exact(r"(^    mmio_controller mmioc\s*\([^;]+;)", "MMIO wiring")
    arb = exact(r"(^    ram_arbiter_cpu_prio ram_arb\s*\([^;]+;)", "RAM arbitration wiring")
    return exact, (owner, mux, mmio, arb)


def lrsc_progress():
    exact, path = ram_path_components()
    # Copy the actual address translation and DMA accepted-write event.
    dma = exact(r"(^        \.dma_write_fire\([^\n]+\),\n(?: *//[^\n]*\n)*"
                r"^        \.dma_write_addr\([^\n]+\)),", "DMA reservation wiring")
    return "\n".join((
        amo_source(), (ROOT / "src/mmio_controller.sv").read_text(),
        (ROOT / "src/ram_arbiter.sv").read_text(),
        once(LRSC_PATH_PREFIX, "DMA_CONNECTIONS", dma), *path, LRSC_PATH_SUFFIX,
    ))


RAM_SERVICE_PREFIX = """
import eei::*;
module urgent_ram_service_path (
    input logic clk, rst, d_membus_low_priority, fence_drain,
    input logic amou_master_is_sc, amou_hold_dma_zaamo_write,
    Membus.slave i_membus, d_membus, dma_ram_membus,
    Membus.master arb_ram_membus,
    output logic cpu_ram_accept
);
    Membus mmio_membus(), mmio_ram_membus(), mmio_rom_membus(), dbg_membus(),
           aclint_membus(), plic_membus(), mmio_dma_membus(), uart_membus();
    logic memarb_last_i, memarb_issue_is_i, memarb_select_d;
    wire Addr MMAP_DBG_ADDR = Addr'(64'h40000000);
    assign cpu_ram_accept = mmio_ram_membus.valid && mmio_ram_membus.ready;
    lrsc_unused_device rom(mmio_rom_membus), dbg(dbg_membus), timer(aclint_membus),
                       plic(plic_membus), dma_regs(mmio_dma_membus), uart(uart_membus);
"""


def urgent_ram_service():
    _, path = ram_path_components()
    return "\n".join((
        (ROOT / "src/mmio_controller.sv").read_text(), (ROOT / "src/ram_arbiter.sv").read_text(),
        RAM_SERVICE_PREFIX, *path, LRSC_PATH_SUFFIX,
    ))


def sim_ram_service():
    src = (ROOT / "src/memory.sv").read_text()
    # Keep the live request/response FFs and case logic at full width.
    # The array value is unconstrained: its contents cannot affect service.
    src = once(src, "import util::*;\n", "")
    src = once(src, "DataType mem [0:(1<<ADDR_WIDTH)-1];", "")
    start = src.index("// メモリ初期化")
    end = src.index("// 応答・状態制御", start)
    # Skip image initialization and the array update, but preserve the
    # actual ready logic verbatim, even if it changes in a later revision.
    match = re.findall(r"(?ms)^\s*(always_comb begin\n.*?^\s*end)\s*$", src[start:end])
    if len(match) != 1:
        raise ValueError("Simulation RAM readiness block changed")
    src = src[:start] + match[0] + "\n\n" + src[end:]
    src = src.replace("mem[membus.addr[ADDR_WIDTH-1:0]]", "array_data")
    if "mem[" in src or src.count("<= array_data;") != 2:
        raise ValueError("Simulation RAM has an unmodeled array read or write")
    return observe_module(src, "memory#(", "membus_if.slave membus",
                          "    input logic [DATA_WIDTH-1:0] array_data", "")


def dcache_storage_cut():
    src = (ROOT / "rtl/cache/dcache.sv").read_text()
    # Remove simulator-only assertions before sv2v lowering. A change to
    # their boundaries must be reviewed rather than silently ignored.
    for pattern in (r"(?ms)^\s*// synthesis translate_off\n.*?^\s*// synthesis translate_on\n",
                    r"(?ms)^\tinitial begin\n\t\tif \(LINE_BYTES != 32 .*?^\tend\n"):
        src, count = re.subn(pattern, "\n", src)
        if count != 1:
            raise ValueError("D-cache assertion block changed")

    # Storage reads are arbitrary snapshots at the actual geometry. This
    # overapproximates the concrete arrays without replacing the queue,
    # hit decisions, control stages or downstream transaction payloads.
    src = once(src, "\tlogic [LINE_COUNT-1:0] valid;\n\tlogic [LINE_COUNT-1:0] dirty;\n"
               "\tlogic [TAG_WIDTH-1:0] tags [LINE_COUNT];", "")
    src = re.sub(r"(?<![.\w])(?:valid|dirty|tags)\[[^]\n]+\]\s*<=[^;]+;", ";", src)
    src, count = re.subn(r"(?ms)^\tfunction automatic logic dirty_any\(\);.*?^\tendfunction",
                         "\tfunction automatic logic dirty_any(); return cut_flags[7]; endfunction", src)
    if count != 1:
        raise ValueError("D-cache dirty scan changed")
    for i, access in enumerate(("valid[cpu_index]", "dirty[cpu_index]", "valid[fast_load_index]",
                                "valid[fast_store_index]", "valid[flush_index]", "dirty[flush_index]")):
        if access not in src:
            raise ValueError(f"D-cache metadata read changed: {access}")
        src = src.replace(access, f"cut_flags[{i}]")
    for i, index in enumerate(("cpu_index", "fast_load_index", "fast_store_index", "flush_index")):
        access = f"tags[{index}]"
        if access not in src:
            raise ValueError(f"D-cache tag read changed: {access}")
        src = src.replace(access, f"cut_tags[{i}][TAG_WIDTH-1:0]")
    if re.search(r"(?<![.\w])(?:valid|dirty|tags)\[", src):
        raise ValueError("Unrecognized D-cache metadata access")
    src, count = re.subn(r"(?ms)^\tgenvar data_w;.*?^\tendgenerate", """
    assign data_rd_hit_word = cut_data[0];
    assign data_fast_load_word = cut_data[1];
    assign data_writeback_word = cut_data[2];
    // The qualification profile uses DATA_RAM_STYLE=0, not sync banks.
    for (genvar i = 0; i < WORDS_PER_LINE; i++) begin : g_cut_no_bank
        assign data_bank_rdata[i] = '0;
    end
""", src)
    if count != 1:
        raise ValueError("D-cache data storage changed")
    return src


def dcache_observer(name, declarations):
    return observe_module(
        dcache_storage_cut(), "dcache #(", "output logic flush_busy",
        """    input logic [7:0] cut_flags,
    input logic [3:0][63:0] cut_tags,
    input logic [2:0][63:0] cut_data,
""" + declarations,
        (ROOT / "tb/formal" / (name + "_observer.svh")).read_text(),
    )


def dcache_atomic():
    return dcache_observer("dcache_atomic", "    output logic invariant, saw_full_drain, saw_held_atomic, saw_reply")


def dcache_ptw_read():
    return dcache_observer("dcache_ptw_read",
                           "    output logic invariant, saw_drain, saw_hit, saw_miss, saw_uncached")


def translated_atomic_cache():
    src = (ROOT / "src/memunit.sv").read_text()
    match = re.findall(r"(?s)\bdata_translation translation \([^;]+;", src)
    if len(match) != 1:
        raise ValueError("Expected one live data translation instance")
    wiring = match[0]

    def connection(name, *, output=False):
        expression = r"[^()\n]+" if output else r"[A-Za-z_]\w*"
        found = re.findall(rf"\.{re.escape(name)}\(\s*({expression})\s*\)", wiring)
        if len(found) != 1:
            raise ValueError(f"Expected one live data translation connection for {name}")
        return found[0]

    # Replace only the address-translation engine. Preserve the unmodified
    # MemUnit FSM, physical PMP/PMA check, arbitration and owner register.
    inputs = {
        "req_ready": "test_req_ready", "rsp_valid": "test_rsp_valid",
        "rsp_pa": "test_pa", "rsp_pbmt": "PBMT_PMA",
        "rsp_fault": "1'b0", "rsp_fault_detail": "SV39_FAULT_NONE",
        "rsp_fault_cause": "CsrCause'(0)", "rsp_fault_value": "'0",
        "rsp_fault_gpa_shift": "'0", "rsp_fault_inst": "'0",
        "ptw_mem_valid": "test_ptw_offer", "ptw_mem_addr": "test_ptw_pa", "ptw_mem_pbmt": "test_ptw_pbmt",
    }
    outputs = {
        "test_req_valid": "req_valid", "test_rsp_ready": "rsp_ready",
        "test_ptw_ready": "ptw_mem_ready", "test_ptw_rvalid": "ptw_mem_rvalid", "test_ptw_rdata": "ptw_mem_rdata",
    }
    glue = [f"assign {connection(port)} = {signal};" for port, signal in inputs.items()]
    glue += [f"assign {signal} = {connection(port, output=True)};" for signal, port in outputs.items()]
    src = once(src, wiring, "\n    ".join(glue))
    src = observe_module(src, "memunit (", "core_data_if.master membus",
                         """    input logic test_req_ready, test_rsp_valid, test_ptw_offer,
    input Addr test_pa, test_ptw_pa,
    input Pbmt test_ptw_pbmt,
    output logic test_req_valid, test_rsp_ready, test_ptw_ready, test_ptw_rvalid,
    output UIntX test_ptw_rdata""", "")
    # Use the same array-data cut as the separate D-cache proof.
    # Store/fill counters, queue payload, priority and routing remain live.
    cache = observe_module(dcache_storage_cut(), "dcache #(", "output logic flush_busy",
                           """    input logic [7:0] cut_flags,
    input logic [3:0][63:0] cut_tags,
    input logic [2:0][63:0] cut_data""", "")
    return src + "\n" + cache


def guest_walk_progress():
    ptw = observe_module(
        (ROOT / "src/sv39_ptw.sv").read_text(), "sv39_ptw #(", "output logic perf_state_done",
        """    output logic [1:0] observed_level,
    output logic [3:0] observed_work,
    output logic observed_legal, observed_mxr""",
        """
    assign observed_mxr = req_mxr;
    assign observed_level = level;
    assign observed_legal = level <= 2 && state inside {Idle, Req, WaitResp, Check, Done} &&
                            mem_outstanding == (state == WaitResp);
    assign observed_work = (state == Req) ? 4'(level * 3 + 3) :
                           (state == WaitResp) ? 4'(level * 3 + 2) :
                           (state == Check) ? 4'(level * 3 + 1) : 4'd0;
""",
    )
    guest = (ROOT / "rtl/mmu/guest_address_walk.sv").read_text()
    for child in ("vs", "g"):
        start = guest.index(f" {child}_walk (")
        end = guest.index("\n    );", start)
        original = guest[start:end]
        changed = once(original, ".perf_state_req(), .perf_state_wait_resp(), .perf_state_check(), .perf_state_done()",
                       f".perf_state_req({child}_req), .perf_state_wait_resp({child}_wait), "
                       f".perf_state_check({child}_check), .perf_state_done(), "
                       f".observed_level({child}_level), .observed_work({child}_work), .observed_legal({child}_legal), "
                       + (".observed_mxr(g_latched_mxr)" if child == "g" else ".observed_mxr()"))
        guest = guest[:start] + changed + guest[end:]
    declarations = """
    logic [1:0] vs_level, g_level;
    logic [3:0] vs_work, g_work;
    logic vs_req, vs_wait, vs_check, vs_legal, g_req, g_wait, g_check, g_legal, g_latched_mxr;
"""
    guest = once(guest, "    State state;", "    State state;\n" + declarations)
    guest = observe_module(
        guest, "guest_address_walk (", "input logic [MEMBUS_DATA_WIDTH-1:0] mem_rdata",
        """    output logic observed_legal, observed_wait,
    output logic [6:0] observed_work,
    output logic [4:0] observed_reads_left,
    output logic observed_implicit_mxr, observed_explicit_mxr""",
        (ROOT / "tb/formal/guest_walk_progress_observer.svh").read_text(),
    )
    return ptw + "\n" + guest


def lower(args, top, observed, inputs):
    obs_path = args.out / "observed.sv"
    obs_path.write_text(observed())
    source_files = [str(ROOT / f) for f in inputs]
    if top in ("ram_arbiter_contract", "zaamo_bus_contract", "lrsc_reservation_contract", "lrsc_progress_contract", "lrsc_retry_contract",
               "lrsc_repeated_retry_contract", "dcache_atomic_contract", "dcache_ptw_read_contract", "translated_atomic_cache_contract",
               "urgent_ram_service_contract", "sim_ram_service_contract"):
        interfaces = ["membus_if.sv"]
        if top not in ("ram_arbiter_contract", "urgent_ram_service_contract", "sim_ram_service_contract"):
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
    if top in ("lrsc_progress_contract", "lrsc_retry_contract", "lrsc_repeated_retry_contract",
               "discovery_ram_map_contract", "dcache_atomic_contract",
               "guest_walk_progress_contract", "urgent_ram_service_contract", "sim_ram_service_contract",
               "dcache_ptw_read_contract", "translated_atomic_cache_contract"):
        flags += ["-DSVCPU_RAM_SIZE_BYTES=134217728"]
    if top in ("dcache_atomic_contract", "dcache_ptw_read_contract", "translated_atomic_cache_contract"):
        flags += ["-DSVCPU_EXPERIMENTAL_SVPBMT=1", "-DSVCPU_EXPERIMENTAL_ZICBOM=1"]
    if top == "translated_atomic_cache_contract":
        flags += [f"-DSVCPU_EXPERIMENTAL_{name}=1" for name in ("H_G_SV39X4", "H_VMEM", "CMO", "ZICCLSM")]
    if top == "guest_walk_progress_contract":
        flags += [f"-DSVCPU_EXPERIMENTAL_{name}=1" for name in ("H_VMEM", "SVPBMT", "SVNAPOT")]
    if top in ("vector_timing_contract", "scalar_issue_contract", "vector_handoff_contract",
               "vector_pipeline_contract", "scalar_pipeline_contract", "scalar_ex_redirect_contract",
               "translated_atomic_cache_contract", "vector_register_chain_contract"):
        flags += [f"-DSVCPU_EXPERIMENTAL_VECTOR_{name}=1" for name in ("CFG", "INT", "LDST", "FP")]
        # Express the existing file-scope import inside the package as well
        # for sv2v's package-function type lookup.
        corectrl = args.out / "corectrl.sv"
        source = (ROOT / "src/corectrl.sv").read_text()
        corectrl.write_text(once(source, "package corectrl;", "package corectrl;\nimport eei::*;"))
        source_files[source_files.index(str(ROOT / "src/corectrl.sv"))] = str(corectrl)
    if top in ("scalar_ex_redirect_contract", "scalar_pipeline_contract"):
        flags += [f"-DSVCPU_EXPERIMENTAL_{name}=1" for name in
                  ("RV64GC", "FP_STATE", "FP_ARITH", "ZFA", "ZFHMIN", "BITMANIP", "MOP", "CMO",
                   "ZICBOM", "ZICBOZ", "H_VMEM", "H_VS_SV39", "H_G_SV39X4", "SVINVAL")]
    result = subprocess.run(
        [args.sv2v, "--top", top, *flags, *source_files, str(obs_path),
         str(ROOT / "tb" / "formal" / (top + ".sv"))],
        capture_output=True, text=True, timeout=120,
    )
    (args.out / "lower.log").write_text(result.stderr)
    if result.returncode or not result.stdout:
        raise SystemExit(f"sv2v did not lower {top}; see {args.out / 'lower.log'}")
    (args.out / "design.v").write_text(result.stdout)


def run_check(args, name, command, markers=(), timeout=180):
    log = args.out / (name + ".log")
    try:
        with log.open("w") as handle:
            result = subprocess.run(command, cwd=args.out, stdout=handle,
                                    stderr=subprocess.STDOUT, timeout=timeout)
    except subprocess.TimeoutExpired:
        raise SystemExit(f"{name} timed out; see {log}") from None
    pending = set(markers)
    with log.open() as handle:
        for line in handle:
            pending = {marker for marker in pending if marker not in line}
            if not pending:
                break
    if result.returncode or pending:
        raise SystemExit(f"{name} did not finish as expected; see {log}")


def run_sat(args, top, name, sat, marker, *, map_memory=False, omit_outputs=()):
    prep = "read_verilog -formal -noautowire design.v; "
    if omit_outputs:
        selection = " ".join(f"{top}/o:{port}" for port in omit_outputs)
        prep += f"hierarchy -top {top}; delete -output {selection}; "
    prep += f"prep -top {top} -flatten; async2sync; "
    if map_memory:
        # Yosys may lower the live byte-mask case table to a small ROM.
        prep += "memory_map; "
    prep += "opt; "
    run_check(args, name, [args.yosys, "-p", prep + sat], (marker,))


def prove_lrsc_progress(args, top, cover_bound):
    # Expose only the bad-state output to PDR, not the positive cover goals.
    lower_aig = (
        f"read_verilog -formal -noautowire design.v; hierarchy -top {top}; "
        "delete -output o:saw_contended_word o:saw_contended_doubleword; "
        "select -assert-count 1 o:*; select -assert-count 1 o:bad; "
        "proc; flatten; async2sync; opt -full; techmap; opt -full; "
        "abc -g AND; dffunmap; aigmap; opt_clean; write_aiger -zinit -symbols progress.aig"
    )
    run_check(args, "progress-aig", [args.yosys, "-p", lower_aig])
    # ABC can exit zero even if PDR times out or finds a counterexample.
    run_check(args, "progress", [args.abc, "-c", "read_aiger progress.aig; pdr -T 125"],
              ("Verification of invariant with", "Property proved."))
    for mode in ("word", "doubleword"):
        observed = f"saw_contended_{mode}"
        run_sat(args, top, f"cover-{mode}",
                f"sat -falsify -seq {cover_bound} -prove {observed} 0 -show {observed} -show rst",
                "model found: FAIL")
    print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; inductive deadline and both contended covers")



def prove_urgent_ram_service(args, top):
    covers = ("saw_queued_fetch_and_dma", "saw_data_write")
    lower_aig = (
        f"read_verilog -formal -noautowire design.v; hierarchy -top {top}; "
        f"delete -output {' '.join(f'o:{port}' for port in covers)}; "
        "select -assert-count 1 o:*; select -assert-count 1 o:bad; "
        "proc; flatten; async2sync; opt -full; techmap; opt -full; "
        "abc -g AND; dffunmap; aigmap; opt_clean; write_aiger -zinit -symbols service.aig"
    )
    run_check(args, "service-aig", [args.yosys, "-p", lower_aig])
    run_check(args, "service", [args.abc, "-c", "read_aiger service.aig; pdr -T 125"],
              ("Verification of invariant with", "Property proved."))
    for event in covers:
        run_sat(args, top, "cover-" + event,
                f"sat -falsify -seq 31 -set-def-inputs -prove {event} 0 -show {event}",
                "model found: FAIL", omit_outputs=("bad", *(x for x in covers if x != event)))
    print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; inductive RAM service and both covers")



def transport_lower_aig(args, top, port, other_outputs, name, *, timeout=180):
    lower_aig = (
        f"read_verilog -formal -noautowire design.v; hierarchy -top {top}; "
        f"delete -output {' '.join(f'{top}/o:{p}' for p in other_outputs)}; "
        "proc; flatten; "
        f"select -assert-count 1 {top}/o:*; select -assert-count 1 {top}/o:{port}; "
        "async2sync; memory_map; opt -full; techmap; opt -full; "
        f"abc -g AND; dffunmap; aigmap; opt_clean; write_aiger -zinit -symbols {name}.aig"
    )
    run_check(args, name + "-aig", [args.yosys, "-p", lower_aig], timeout=timeout)


def transport_cover(args, top, covers, frame_limit):
    for event in covers:
        others = ("bad", *(x for x in covers if x != event))
        label = "cover-" + event
        transport_lower_aig(args, top, event, others, label,
                            timeout=420 if top == "vector_register_chain_contract" else 180)
        run_check(args, label, [args.abc, "-c", f"read_aiger {label}.aig; bmc3 -F {frame_limit} -T 90"],
                  ("Output 0 of miter", "was asserted in frame"), timeout=100)


def cover_translated_atomic_cache(args, top):
    transport_cover(args, top, ("saw_cached_lr", "saw_ordered_sc"), 30)


def prove_lrsc_retry(args, top):
    covers = ("saw_retry", "saw_first_try")
    transport_lower_aig(args, top, "bad", covers, "retry")
    run_check(args, "retry", [args.abc, "-c", "read_aiger retry.aig; pdr -v -T 540"],
              ("Verification of invariant with", "Property proved."), timeout=570)
    transport_cover(args, top, covers, 42)
    print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; overlap failure, retry success and quiet control")


def prove_translated_atomic_cache(args, top):
    transport_lower_aig(args, top, "bad", ("saw_cached_lr", "saw_ordered_sc"), "transport")
    run_check(args, "transport", [args.abc, "-c", "read_aiger transport.aig; pdr -v -T 540"],
              ("Verification of invariant with", "Property proved."), timeout=570)
    cover_translated_atomic_cache(args, top)
    print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; composed PTE and atomic transport")


def prove_vector_register_chain(args, top):
    covers = ("saw_distinct_held_completion",)
    transport_lower_aig(args, top, "bad", covers, "register-chain", timeout=420)
    run_check(args, "register-chain", [args.abc, "-c", "read_aiger register-chain.aig; pdr -v -T 540"],
              ("Verification of invariant with", "Property proved."), timeout=570)
    transport_cover(args, top, covers, 55)
    print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; live register timing and distinct-result cover")


def prove(args, top, witness, bound):
    if top == "vector_register_chain_contract":
        prove_vector_register_chain(args, top)
        return
    if top in ("lrsc_retry_contract", "lrsc_repeated_retry_contract"):
        prove_lrsc_retry(args, top)
        return
    if top == "translated_atomic_cache_contract":
        prove_translated_atomic_cache(args, top)
        return
    if top == "scalar_pipeline_contract":
        covers = ("saw_backpressure", "saw_distinct_retire", "saw_multiply")
        run_sat(args, top, "induction",
                "sat -verify -tempinduct -seq 2 -maxsteps 7 -prove invariant 1",
                "Induction step proven: SUCCESS", omit_outputs=covers)
        for event in covers:
            settings = "-set opcode 41091763" if event == "saw_multiply" else "-set opcode 7537331"
            run_sat(args, top, f"cover-{event}",
                    f"sat -falsify -seq 10 {settings} -set-def-inputs -prove {event} 0 -show {event}",
                    "model found: FAIL", omit_outputs=("invariant", *(x for x in covers if x != event)))
        print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; scalar issue and retire across live queues")
        return
    if top == "vector_pipeline_contract":
        covers = ("saw_backpressure", "saw_distinct_retire", "saw_flush")
        run_sat(args, top, "induction",
                "sat -verify -tempinduct -seq 2 -maxsteps 7 -prove invariant 1",
                "Induction step proven: SUCCESS", omit_outputs=covers)
        for event in covers:
            run_sat(args, top, f"cover-{event}",
                    f"sat -falsify -seq 9 -set-def-inputs -prove {event} 0 -show {event}",
                    "model found: FAIL", omit_outputs=("invariant", *(x for x in covers if x != event)))
        print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; vector schedule through live pipeline queues")
        return
    if top == "sim_ram_service_contract":
        events = ("saw_read", "saw_write")
        run_sat(args, top, "base",
                "sat -verify -seq 5 -set-def-inputs -prove invariant 1",
                "SAT proof finished - no model found: SUCCESS", omit_outputs=events)
        run_sat(args, top, "induction",
                "sat -verify -tempinduct -seq 2 -maxsteps 5 -prove invariant 1",
                "Induction step proven: SUCCESS", omit_outputs=events)
        for event in events:
            run_sat(args, top, f"cover-{event}",
                    f"sat -falsify -seq 6 -set-def-inputs -prove {event} 0 -show {event}",
                    "model found: FAIL", omit_outputs=("invariant", *(x for x in events if x != event)))
        print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; one-clock read and two-clock write response")
        return
    if top == "urgent_ram_service_contract":
        prove_urgent_ram_service(args, top)
        return
    if top == "guest_walk_progress_contract":
        events = ("saw_wait", "saw_success", "saw_fault", "saw_implicit_mxr", "saw_explicit_mxr")
        run_sat(args, top, "reset-base",
                "sat -verify -seq 5 -set-def-inputs -prove invariant 1",
                "SAT proof finished - no model found: SUCCESS", omit_outputs=events)
        # With defined inputs, the reset base checks four-state lowering.
        # The inductive step ranges over arbitrary *binary* hardware states.
        run_sat(args, top, "rank-induction",
                "sat -verify -tempinduct -seq 2 -maxsteps 6 -prove invariant 1",
                "Induction step proven: SUCCESS", omit_outputs=events)
        for event in events:
            run_sat(args, top, f"cover-{event}",
                    f"sat -falsify -seq 24 -set-def-inputs -prove {event} 0 -show {event}",
                    "model found: FAIL", omit_outputs=("invariant", *(x for x in events if x != event)))
        print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; nested walk progress, MXR scope and five covers")
        return
    if top in ("dcache_atomic_contract", "dcache_ptw_read_contract"):
        covers = (("saw_full_drain", "saw_held_atomic", "saw_reply") if top == "dcache_atomic_contract" else
                  ("saw_drain", "saw_hit", "saw_miss", "saw_uncached"))
        run_sat(args, top, "transition",
                "sat -verify -seq 2 -set rst 1 -set-init-def -set-def-inputs -prove invariant 1 -prove-skip 1",
                "SAT proof finished - no model found: SUCCESS", map_memory=True, omit_outputs=covers)
        for event in covers:
            omitted = ("invariant", *(other for other in covers if other != event))
            run_sat(args, top, f"cover-{event}",
                    f"sat -falsify -seq 14 -set rst 1 -set-at 1 rst 0 -set-def-inputs -prove {event} 0 "
                    f"-prove-skip 1 -show {event} -show rst",
                    "model found: FAIL", map_memory=True, omit_outputs=omitted)
        print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; arbitrary-state transition and {len(covers)} covers")
        return
    if top == "lrsc_progress_contract":
        prove_lrsc_progress(args, top, bound)
        return
    if top == "scalar_ex_redirect_contract":
        run_sat(args, top, "redirect", "sat -verify -set-def-inputs -prove invariant 1",
                "SAT proof finished - no model found: SUCCESS", map_memory=True)
        for name in ("saw_ordinary", "saw_older", "saw_control"):
            run_sat(args, top, f"cover-{name}", f"sat -falsify -set-def-inputs -prove {name} 0 -show {name}",
                    "model found: FAIL", map_memory=True)
        print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; arithmetic EX redirect cut with three covers")
        return
    if top == "scalar_ram_lanes_contract":
        run_sat(args, top, "lanes", "sat -verify -set-def-inputs -prove invariant 1",
                "SAT proof finished - no model found: SUCCESS", map_memory=True)
        for name in ("saw_split", "saw_signed", "saw_single"):
            run_sat(args, top, f"cover-{name}", f"sat -falsify -set-def-inputs -prove {name} 0 -show {name}",
                    "model found: FAIL", map_memory=True)
        print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; symbolic byte lanes with three covers")
        return
    if top == "vector_handoff_contract":
        run_sat(args, top, "handoff", "sat -verify -set-def-inputs -prove invariant 1",
                "SAT proof finished - no model found: SUCCESS")
        for name in ("saw_wait", "saw_hold", "saw_commit", "saw_trap"):
            run_sat(args, top, f"cover-{name}", f"sat -falsify -set-def-inputs -prove {name} 0 -show {name}",
                    "model found: FAIL")
        print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; symbolic handoff with four covers")
        return
    if top == "discovery_ram_map_contract":
        run_sat(args, top, "map", "sat -verify -set-def-inputs -prove invariant 1",
                "SAT proof finished - no model found: SUCCESS")
        for condition in ("saw_last_ram_word", "saw_test_mailbox"):
            run_sat(args, top, f"cover-{condition}",
                    f"sat -falsify -set-def-inputs -prove {condition} 0 -show-inputs",
                    "model found: FAIL")
        print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; complete physical decoding, both covers")
        return
    if top == "aligned_fetch_contract":
        run_sat(args, top, "alignment", "sat -verify -set-def-inputs -prove invariant 1",
                "SAT proof finished - no model found: SUCCESS")
        for condition in ("saw_last_parcel", "saw_high_word"):
            run_sat(args, top, f"cover-{condition}",
                    f"sat -falsify -set-def-inputs -prove {condition} 0 -show-inputs",
                    "model found: FAIL")
        print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; symbolic word and parcel selection, both covers")
        return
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
    vector_cover = ("invariant", "saw_register_write") if top == "vector_timing_contract" else ()
    run_sat(args, top, "cover",
            f"sat -falsify -seq {bound} {controls} -set-at 1 rst 0 -set-def-inputs "
            f"-prove {witness} 0 -prove-skip 1 -show {witness} -show rst",
            "model found: FAIL", omit_outputs=vector_cover)
    if top == "vector_timing_contract":
        # vadd.vx v24,v8,a0, e8/m1, one lane. Exercise a real write
        # independently of the long-running multiplier cover above.
        run_sat(args, top, "cover-write",
                "sat -falsify -seq 6 -set rst 1 -set-at 1 rst 0 -set-def-inputs "
                "-set valid 1 -set accept 1 -set public_mask 1 "
                "-set bits 42290263 -set vtype 0 -set vl 1 -set vstart 0 -set vxrm 0 "
                "-prove saw_register_write 0 -prove-skip 1 -show saw_register_write -show rst",
                "model found: FAIL", omit_outputs=("invariant", "saw_mul_completion"))
    print(f"DISCOVERY_CONTROL_PROOF_PASS: {top}; induction and {witness} cover")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("phase", choices=("lower", "prove"))
    parser.add_argument("design", choices=("multiply", "arbiter", "vector", "vector-handoff", "vector-pipeline", "vector-register-chain", "scalar-issue", "scalar-retire", "scalar-ex-redirect", "scalar-pipeline", "ram-lanes", "aligned-fetch", "ram-map", "zaamo", "lrsc", "lrsc-progress", "lrsc-retry", "lrsc-repeated-retry", "dcache-atomic", "dcache-ptw-read", "translated-atomic-cache", "guest-walk-progress", "urgent-ram-service", "sim-ram-service"))
    parser.add_argument("out", type=Path)
    parser.add_argument("--sv2v", default="sv2v")
    parser.add_argument("--yosys", default="yosys")
    parser.add_argument("--abc", default="yosys-abc")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    if args.design == "multiply":
        config = ("muldiv_timing_contract", multiplier, ("src/eei.sv",), "two_completions", 144)
    elif args.design == "arbiter":
        config = ("ram_arbiter_contract", arbiter, ("src/eei.sv",), "saw_both_masters", 8)
    elif args.design == "vector":
        config = ("vector_timing_contract", vector, ("src/eei.sv", "src/corectrl.sv"), "saw_mul_completion", 74)
    elif args.design == "vector-pipeline":
        config = ("vector_pipeline_contract", vector_pipeline,
                  ("src/eei.sv", "src/corectrl.sv", "src/fifo.sv"), None, 0)
    elif args.design == "vector-register-chain":
        config = ("vector_register_chain_contract", vector_register_chain,
                  ("src/eei.sv", "src/corectrl.sv", "src/muldivunit.sv"), None, 0)
    elif args.design == "vector-handoff":
        config = ("vector_handoff_contract", vector_handoff, ("src/eei.sv", "src/corectrl.sv"), None, 0)
    elif args.design == "scalar-issue":
        config = ("scalar_issue_contract", scalar_issue, ("src/eei.sv", "src/corectrl.sv"), "saw_execution", 76)
    elif args.design == "scalar-pipeline":
        config = ("scalar_pipeline_contract", scalar_pipeline,
                  ("src/eei.sv", "src/corectrl.sv", "src/fifo.sv", "src/inst_decoder.sv"), None, 0)
    elif args.design == "scalar-ex-redirect":
        config = ("scalar_ex_redirect_contract", scalar_ex_redirect,
                  ("src/eei.sv", "src/corectrl.sv", "src/inst_decoder.sv"), None, 0)
    elif args.design == "scalar-retire":
        config = ("scalar_retire_contract", scalar_retire, ("src/fifo.sv",), "saw_control_and_retire", 14)
    elif args.design == "ram-lanes":
        config = ("scalar_ram_lanes_contract", scalar_ram_lanes, ("src/eei.sv",), None, 0)
    elif args.design == "aligned-fetch":
        config = ("aligned_fetch_contract", aligned_fetch, (), None, 0)
    elif args.design == "ram-map":
        config = ("discovery_ram_map_contract", discovery_ram_map, ("src/eei.sv",), None, 0)
    elif args.design == "zaamo":
        config = ("zaamo_bus_contract", zaamo, ("src/eei.sv",), "saw_protected_write", 10)
    elif args.design == "lrsc":
        config = ("lrsc_reservation_contract", lrsc, ("src/eei.sv",), "saw_preserve_and_clear", 12)
    elif args.design in ("lrsc-retry", "lrsc-repeated-retry"):
        top = args.design.replace("-", "_") + "_contract"
        config = (top, lrsc_progress, ("src/eei.sv",), None, 0)
    elif args.design == "dcache-atomic":
        config = ("dcache_atomic_contract", dcache_atomic, ("src/eei.sv",), None, 0)
    elif args.design == "translated-atomic-cache":
        config = ("translated_atomic_cache_contract", translated_atomic_cache,
                  ("src/eei.sv", "src/corectrl.sv", "src/pmp_checker.sv"), None, 0)
    elif args.design == "dcache-ptw-read":
        config = ("dcache_ptw_read_contract", dcache_ptw_read, ("src/eei.sv",), None, 0)
    elif args.design == "sim-ram-service":
        config = ("sim_ram_service_contract", sim_ram_service, ("src/eei.sv",), None, 0)
    elif args.design == "urgent-ram-service":
        config = ("urgent_ram_service_contract", urgent_ram_service, ("src/eei.sv",), None, 0)
    elif args.design == "guest-walk-progress":
        config = ("guest_walk_progress_contract", guest_walk_progress, ("src/eei.sv",), None, 0)
    else:
        config = ("lrsc_progress_contract", lrsc_progress, ("src/eei.sv",), None, 32)
    top, observed, inputs, witness, bound = config
    if args.phase == "lower":
        lower(args, top, observed, inputs)
    else:
        prove(args, top, witness, bound)


if __name__ == "__main__":
    main()
