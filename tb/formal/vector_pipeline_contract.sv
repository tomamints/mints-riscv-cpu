import eei::*;
import corectrl::*;

// Two live scheduler/FIFO paths. The input code, configuration, flushes
// and other pipeline stalls are public and shared. Operand and datapath
// results are left independent, including vector register read snapshots.
module vector_pipeline_contract (
    input logic clk, offer, execute_stall, redirect_id, redirect_mem,
    input logic memory_stall, translation_wait, fence_wait, fp_wait, wrs_wait, trap, trap_return,
    input logic public_mask,
    input Inst opcode,
    input UIntX vtype, slide_amount, gpr_a, gpr_b, fp_a, fp_b, alu_a, alu_b,
    input logic [7:0] vl,
    input logic [6:0] vstart,
    input logic [1:0] vxrm,
    input logic [32*VECTOR_VLEN-1:0] vector_a, vector_b,
    output logic invariant, saw_backpressure, saw_distinct_retire, saw_flush
);
    logic rst = 0;
    always_ff @(posedge clk) rst <= 1;

    wire [1:0][12:0] flow;
    wire [1:0][38:0] schedule;
    wire [1:0] legal, retired, written, wb_trap;
    wire [1:0][4:0] destination;
    wire [1:0][31:0] ex_bits, mem_bits, wb_bits;
    wire [1:0][63:0] payload;
    for (genvar i = 0; i < 2; i++) begin : copy
        vector_pipeline_path dut (
            .clk(clk), .rst(rst), .fetch_rvalid(offer), .exs_stall(execute_stall),
            .control_hazard(redirect_id || redirect_mem), .mem_control_hazard(redirect_mem),
            .memu_stall(memory_stall), .mems_translation_flush_wait(translation_wait),
            .mems_fence_wait(fence_wait), .mems_fp_iter_wait(fp_wait), .mems_wrs_wait(wrs_wait),
            .csru_raise_trap(trap), .csru_trap_return(trap_return), .public_mask(public_mask),
            .incoming(opcode), .vtype(vtype), .slide_amount(slide_amount),
            .gpr(i == 0 ? gpr_a : gpr_b), .fp(i == 0 ? fp_a : fp_b), .alu_data(i == 0 ? alu_a : alu_b),
            .vl(vl), .vstart(vstart), .vxrm(vxrm), .vreg_data(i == 0 ? vector_a : vector_b),
            .flow(flow[i]), .vector_state(schedule[i]), .legal(legal[i]),
            .architectural_retire(retired[i]), .gpr_write(written[i]), .wb_trap(wb_trap[i]),
            .wbs_rd_addr(destination[i]), .ex_bits(ex_bits[i]), .mem_bits(mem_bits[i]),
            .wb_bits(wb_bits[i]), .result(payload[i])
        );
    end

    logic prior_flush, prior_occupied_flush;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            prior_flush <= 0;
            prior_occupied_flush <= 0;
        end else begin
            prior_flush <= redirect_mem;
            prior_occupied_flush <= redirect_mem && flow[0][7] && flow[0][3] && flow[0][1];
        end
    end

    assign invariant = !rst || ((&legal) && flow[0] == flow[1] && schedule[0] == schedule[1] &&
        ex_bits[0] == ex_bits[1] && mem_bits[0] == mem_bits[1] && wb_bits[0] == wb_bits[1] &&
        retired[0] == retired[1] && written[0] == written[1] && wb_trap[0] == wb_trap[1] &&
        destination[0] == destination[1] &&
        (!prior_flush || (!flow[0][10] && !flow[0][7])));
    assign saw_backpressure = rst && flow[0][7] && flow[0][1] && !flow[0][12] && offer;
    assign saw_distinct_retire = rst && (&retired) && (&written) && payload[0] != payload[1];
    assign saw_flush = rst && prior_occupied_flush && !flow[0][10] && !flow[0][7];
endmodule
