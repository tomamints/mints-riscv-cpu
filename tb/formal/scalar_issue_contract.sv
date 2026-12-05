import eei::*;
import corectrl::*;

module scalar_issue_contract (
    input logic clk, rst, valid, downstream_ready,
    input logic mems_valid, wbs_valid, mem_trap, csr_trap, wb_trap,
    input logic [4:0] exs_rs1_addr, exs_rs2_addr, mems_rd_addr, wbs_rd_addr,
    input InstCtrl execute_control, mems_ctrl, wbs_ctrl,
    input UIntX a, b, c, d,
    output logic invariant, saw_execution
);
    // Workloads in this slice may use ordinary ALU and multiply operations.
    // The public function bit selects division outside this contract.
    InstCtrl exs_ctrl;
    always_comb begin
        exs_ctrl = execute_control;
        exs_ctrl.funct3[2] = 0;
    end

    wire [1:0] accept_stage, send_stage, hazard, request, complete, legal;
    wire [1:0][1:0] request_latches;
    wire [1:0][6:0] phase;
    for (genvar i = 0; i < 2; i++) begin : replica
        scalar_issue_slice dut (
            .clk(clk), .rst(rst), .exq_rvalid(valid), .memq_wready(downstream_ready),
            .exs_ctrl(exs_ctrl), .mems_ctrl(mems_ctrl), .wbs_ctrl(wbs_ctrl),
            .mems_valid(mems_valid), .wbs_valid(wbs_valid), .mem_trap(mem_trap),
            .csru_raise_trap(csr_trap), .wb_trap(wb_trap),
            .exs_rs1_addr(exs_rs1_addr), .exs_rs2_addr(exs_rs2_addr),
            .mems_rd_addr(mems_rd_addr), .wbs_rd_addr(wbs_rd_addr),
            .exs_op1(i == 0 ? a : c), .exs_op2(i == 0 ? b : d),
            .exq_rready(accept_stage[i]), .memq_wvalid(send_stage[i]),
            .exs_data_hazard(hazard[i]), .exs_muldiv_accept(request[i]),
            .exs_muldiv_rvalid(complete[i]), .formal_phase(phase[i]),
            .formal_legal(legal[i]), .formal_requests(request_latches[i])
        );
    end

    logic saw_reset = 1'b0;
    logic saw_request;
    always_ff @(posedge clk or negedge rst)
        if (!rst) saw_reset <= 1'b1;
    always_ff @(posedge clk or negedge rst)
        if (!rst) saw_request <= 1'b0;
        else if (request[0]) saw_request <= 1'b1;

    assign invariant = !saw_reset || (
        (&legal) && phase[0] == phase[1] && request_latches[0] == request_latches[1] &&
        accept_stage[0] == accept_stage[1] && send_stage[0] == send_stage[1] &&
        hazard[0] == hazard[1] && request[0] == request[1] && complete[0] == complete[1]
    );
    assign saw_execution = saw_reset && saw_request && complete[0] && accept_stage[0] && send_stage[0];
endmodule
