import eei::*;
import corectrl::*;

module scalar_pipeline_path (
    input logic clk, rst, fetch_rvalid, expt_pending, mem_control_hazard, stall_mem, trap,
    input Inst incoming,
    input InstCtrl decode_ctrl,
    input UIntX op1, op2, alu_result,
    output logic fetch_rready, architectural_retire, register_write, multiply_complete, legal,
    output logic [11:0] flow,
    output logic [8:0] issue_state,
    output logic [7:0] mem_tag, wb_tag,
    output Inst ex_bits,
    output InstCtrl ex_control,
    output UIntX wb_payload
);
    typedef struct packed {
        Inst bits;
        InstCtrl ctrl;
    } instruction_packet;
    instruction_packet exq_rdata;
    wire instruction_packet exq_wdata = {incoming, decode_ctrl};
    logic exq_wvalid, exq_wready, exq_rvalid, exq_rready, memq_wvalid, memq_wready, control_hazard;
    logic mem_valid, mem_pop, wb_valid, wb_trap, alu_wait, mul_request;
    logic [1:0] mul_requests;
    logic [6:0] mul_phase;

    InstCtrl mem_ctrl, wb_ctrl;
    always_comb begin
        // The admitted scalar families write an integer rd or have no rd.
        // No vector, memory, CSR or FP operations enter these queues.
        mem_ctrl = '0;
        mem_ctrl.rwb_en = mem_tag[5];
        wb_ctrl = '0;
        wb_ctrl.rwb_en = wb_tag[5];
    end

    scalar_issue_slice execute (
        .clk(clk), .rst(rst), .exq_rvalid(exq_rvalid), .memq_wready(memq_wready),
        .mems_valid(mem_valid), .wbs_valid(wb_valid), .mem_trap(1'b0),
        .csru_raise_trap(trap), .wb_trap(wb_trap),
        .exs_rs1_addr(exq_rdata.bits[19:15]), .exs_rs2_addr(exq_rdata.bits[24:20]),
        .mems_rd_addr(mem_tag[4:0]), .wbs_rd_addr(wb_tag[4:0]),
        .exs_ctrl(exq_rdata.ctrl), .mems_ctrl(mem_ctrl), .wbs_ctrl(wb_ctrl),
        .exs_op1(op1), .exs_op2(op2), .exq_rready(exq_rready), .memq_wvalid(memq_wvalid),
        .exs_data_hazard(alu_wait), .exs_muldiv_accept(mul_request), .exs_muldiv_rvalid(multiply_complete),
        .formal_phase(mul_phase), .formal_legal(legal), .formal_requests(mul_requests)
    );

    scalar_ex_redirect_path redirect (
        .exs_inst_bits(exq_rdata.bits), .exs_ctrl(exq_rdata.ctrl), .exs_inst_expt(expt_pending),
        .exs_valid(exq_rvalid), .exq_rready(exq_rready), .mem_control_hazard(mem_control_hazard),
        .exs_pc(64'd0), .exs_imm(64'd0), .exs_predicted_next_pc(64'd0), .exs_predicted_taken(1'b0),
        .exs_brunit_take(1'b0), .exs_alu_result(alu_result), .control_hazard(control_hazard)
    );

    scalar_retire_path retire (
        .clk(clk), .rst(rst), .memq_wvalid(memq_wvalid), .mem_control_hazard(mem_control_hazard),
        .memu_stall(stall_mem), .mems_translation_flush_wait(1'b0), .mems_fence_wait(1'b0),
        .mems_fp_iter_wait(1'b0), .mems_wrs_wait(1'b0), .mems_vector_wait(1'b0),
        .csru_raise_trap(trap), .csru_trap_return(1'b0),
        .tag({2'b00, exq_rdata.ctrl.rwb_en, exq_rdata.bits[11:7]}), .payload(alu_result),
        .memq_wready(memq_wready), .memq_rvalid(mem_valid), .memq_rready(mem_pop), .wbq_rvalid(wb_valid),
        .architectural_retire(architectural_retire), .wb_trap(wb_trap),
        .mem_tag(mem_tag), .wb_tag(wb_tag), .wb_payload(wb_payload), .wb_gpr_write(register_write)
    );

    assign flow = {fetch_rready, exq_rvalid, exq_rready, memq_wvalid, memq_wready,
                   mem_valid, mem_pop, wb_valid, wb_trap, alu_wait, mul_request, control_hazard};
    assign issue_state = {mul_phase, mul_requests};
    assign ex_bits = exq_rdata.bits;
    assign ex_control = exq_rdata.ctrl;
    LIVE_SCALAR_FIFO
endmodule
