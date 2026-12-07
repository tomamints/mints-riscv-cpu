import eei::*;
import corectrl::*;

module scalar_pipeline_contract (
    input logic clk, offer, trap, prior_redirect, stall_mem,
    input Inst opcode,
    input UIntX a, b, c, d, alu_a, alu_b,
    output logic invariant, saw_backpressure, saw_distinct_retire, saw_multiply
);
    logic rst = 0;
    always_ff @(posedge clk) rst <= 1;
    InstCtrl ctrl;
    logic decoded;
    inst_decoder decode (.bits(opcode), .is_rvc(1'b0), .valid(decoded), .ctrl(ctrl), .imm());
    wire in_scope = decoded &&
        (opcode[6:0] inside {OP_LUI, OP_AUIPC, OP_OP_IMM, OP_OP, OP_OP_IMM_32, OP_OP_32}) &&
        !(ctrl.is_muldiv && ctrl.funct3[2]);

    wire [1:0][11:0] flow;
    wire [1:0][8:0] issue_state;
    wire [1:0] ready, retire, write, multiply_complete, legal;
    wire [1:0][7:0] mem_tag, wb_tag;
    wire [1:0][31:0] ex_bits;
    wire [1:0][63:0] result;
    InstCtrl ex_control [2];
    for (genvar i = 0; i < 2; i++) begin : copy
        scalar_pipeline_path dut (
            .clk(clk), .rst(rst), .fetch_rvalid(offer && in_scope), .expt_pending(1'b0),
            .mem_control_hazard(prior_redirect), .stall_mem(stall_mem), .trap(trap),
            .incoming(opcode), .decode_ctrl(ctrl),
            .op1(i == 0 ? a : c), .op2(i == 0 ? b : d), .alu_result(i == 0 ? alu_a : alu_b),
            .fetch_rready(ready[i]), .architectural_retire(retire[i]), .register_write(write[i]),
            .multiply_complete(multiply_complete[i]), .legal(legal[i]), .flow(flow[i]),
            .issue_state(issue_state[i]), .mem_tag(mem_tag[i]), .wb_tag(wb_tag[i]),
            .ex_bits(ex_bits[i]), .ex_control(ex_control[i]), .wb_payload(result[i])
        );
    end

    assign invariant = !rst || ((&legal) && flow[0] == flow[1] && issue_state[0] == issue_state[1] &&
        ex_bits[0] == ex_bits[1] && ex_control[0] == ex_control[1] &&
        (!flow[0][10] || !(ex_control[0].is_muldiv && ex_control[0].funct3[2])) &&
        mem_tag[0] == mem_tag[1] && wb_tag[0] == wb_tag[1] &&
        retire[0] == retire[1] && write[0] == write[1] && multiply_complete[0] == multiply_complete[1]);
    assign saw_backpressure = rst && offer && in_scope && !ready[0] && flow[0][6] && stall_mem;
    assign saw_distinct_retire = rst && (&retire) && (&write) && result[0] != result[1];
    assign saw_multiply = rst && flow[0][1] && flow[1][1] && {a, b} != {c, d};
endmodule
