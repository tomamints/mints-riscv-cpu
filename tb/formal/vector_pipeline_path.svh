import eei::*;
import corectrl::*;

module vector_pipeline_path (
    input logic clk, rst, fetch_rvalid, exs_stall, control_hazard, mem_control_hazard,
    input logic memu_stall, mems_translation_flush_wait, mems_fence_wait, mems_fp_iter_wait,
    input logic mems_wrs_wait, csru_raise_trap, csru_trap_return, public_mask,
    input Inst incoming,
    input UIntX vtype, gpr, fp, slide_amount, alu_data,
    input logic [7:0] vl,
    input logic [6:0] vstart,
    input logic [1:0] vxrm,
    input logic [32*VECTOR_VLEN-1:0] vreg_data,
    output logic [12:0] flow,
    output logic [38:0] vector_state,
    output logic legal, architectural_retire, gpr_write, wb_trap,
    output logic [4:0] wbs_rd_addr,
    output Inst ex_bits, mem_bits, wb_bits,
    output UIntX result
);
    Inst exq_rdata, memq_rdata;
    wire Inst exq_wdata = incoming;
    wire Inst memq_wdata = exq_rdata;
    typedef struct packed {
        Inst bits;
        logic raise_trap;
        UIntX csr_rdata;
    } wb_packet;
    wb_packet wbq_rdata, wbq_wdata;
    logic fetch_rready, exq_wready, exq_wvalid, exq_rready, exq_rvalid;
    logic memq_wready, memq_wvalid, memq_rready, memq_rvalid;
    logic wbq_wready, wbq_wvalid, wbq_rready, wbq_rvalid;
    wire Inst wbs_inst_bits = wbq_rdata.bits;
    wire wbs_valid = wbq_rvalid;
    wire [31:0] mems_inst_bits = memq_rdata;

    wire VecIntOp decoded = decode_vector_int(mems_inst_bits);
    LIVE_VECTOR_SCOPE
    InstCtrl mems_ctrl, wbs_ctrl;
    always_comb begin
        mems_ctrl = '0;
        mems_ctrl.vector_int_op = eligible ? decoded : VINT_NONE;
        wbs_ctrl = '0;
        wbs_ctrl.vector_int_op = decode_vector_int(wbs_inst_bits);
        // Mirror the live vector decoder's write enable. VSET is outside
        // the observed arithmetic scope.
        wbs_ctrl.rwb_en = vector_writes_gpr(wbs_ctrl.vector_int_op);
    end
    assign wbq_wdata.bits = mems_inst_bits;
    assign wb_trap = wbq_rvalid && wbq_rdata.raise_trap;
    assign result = wbq_rdata.csr_rdata;
    assign ex_bits = exq_rdata;
    assign mem_bits = memq_rdata;
    assign wb_bits = wbs_inst_bits;

    logic mems_vector_valid, mems_vector_commit, mems_vector_wait, done, illegal;
    logic schedule_legal, mul_legal, mul_launch, mul_reply;
    logic [2:0] state, field_no;
    logic [6:0] element, mul_phase, write_bit;
    logic [3:0] write_site;
    logic [4:0] write_reg;
    UIntX vector_scalar_result;
    wire controlled_offset = mems_inst_bits[14:12] == 3'b100 &&
        (decoded inside {VINT_SLIDEUP, VINT_SLIDEDOWN});
    vector_intunit execute (
        .clk(clk), .rst(rst), .valid(mems_vector_valid), .accept(mems_vector_commit),
        .op(mems_ctrl.vector_int_op), .bits(mems_inst_bits), .scalar(controlled_offset ? slide_amount : gpr),
        .vtype(vtype), .vl(vl), .vstart(vstart), .vxrm(vxrm), .fp_scalar(fp),
        .fp_result(64'd0), .fp_lane_flags(5'd0), .fp_iter_done(1'b0), .stride(64'd0),
        .element_rdata(64'd0), .element_complete(1'b0), .element_trim(1'b0),
        .illegal(illegal), .done(done), .scalar_result(vector_scalar_result),
        .formal_mask_bit(public_mask), .formal_vregs(vreg_data), .formal_alu_result(alu_data),
        .formal_state(state), .formal_field(field_no), .formal_element(element),
        .formal_schedule_legal(schedule_legal), .formal_mul_legal(mul_legal),
        .formal_write_site(write_site), .formal_write_reg(write_reg), .formal_write_bit(write_bit),
        .formal_mul_phase(mul_phase), .formal_mul_launch(mul_launch), .formal_mul_reply(mul_reply)
    );
    vector_handoff_path handoff (
        .mems_ctrl(mems_ctrl), .memq_rvalid(memq_rvalid), .vector_done(done), .wbq_wready(wbq_wready),
        .csru_raise_trap(csru_raise_trap), .memu_stall(memu_stall),
        .mems_translation_flush_wait(mems_translation_flush_wait), .mems_fence_wait(mems_fence_wait),
        .mems_fp_iter_wait(mems_fp_iter_wait), .mems_wrs_wait(mems_wrs_wait),
        .vector_scalar_result(vector_scalar_result), .csru_rdata(64'd0),
        .mems_vector_valid(mems_vector_valid), .mems_vector_commit(mems_vector_commit),
        .mems_vector_wait(mems_vector_wait), .memq_rready(memq_rready), .wbq_wvalid(wbq_wvalid),
        .payload(wbq_wdata.csr_rdata)
    );
    assign flow = {fetch_rready, exq_wvalid, exq_rvalid, exq_rready, memq_wvalid,
                   memq_rvalid, memq_rready, wbq_wvalid, wbq_rvalid, mems_vector_valid,
                   mems_vector_commit, mems_vector_wait, done};
    assign vector_state = {state, element, mul_phase, write_site, write_reg, write_bit, mul_launch, mul_reply, illegal, field_no};
    assign legal = schedule_legal && mul_legal && field_no == 0;
    LIVE_FIFO_CONTROL
endmodule
