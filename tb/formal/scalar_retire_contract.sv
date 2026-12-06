// The two copies receive the same control/metadata and different ALU
// payloads. An independent scoreboard checks one-slot FIFO semantics
// even when a hold, trap or flush is supplied at an arbitrary cycle.
module scalar_retire_contract (
    input logic clk, rst, offer, mem_control_hazard,
    input logic memu_stall, mems_translation_flush_wait, mems_fence_wait,
    input logic mems_fp_iter_wait, mems_wrs_wait, mems_vector_wait,
    input logic csru_raise_trap, csru_trap_return,
    input logic [7:0] tag,
    input logic [63:0] payload_a, payload_b,
    output logic invariant, saw_control_and_retire
);
    wire [1:0] ex_ready, mem_valid, mem_pop, wb_valid, retired, wb_trap, gpr_write;
    wire [1:0][7:0] wb_tag;
    wire [1:0][63:0] wb_payload;
    wire [1:0][4:0] gpr_target;
    for (genvar i = 0; i < 2; i++) begin : replica
        scalar_retire_path dut (
            .clk(clk), .rst(rst), .memq_wvalid(offer), .mem_control_hazard(mem_control_hazard),
            .memu_stall(memu_stall), .mems_translation_flush_wait(mems_translation_flush_wait),
            .mems_fence_wait(mems_fence_wait), .mems_fp_iter_wait(mems_fp_iter_wait),
            .mems_wrs_wait(mems_wrs_wait), .mems_vector_wait(mems_vector_wait),
            .csru_raise_trap(csru_raise_trap), .csru_trap_return(csru_trap_return),
            .tag(tag), .payload(i == 0 ? payload_a : payload_b),
            .memq_wready(ex_ready[i]), .memq_rvalid(mem_valid[i]), .memq_rready(mem_pop[i]),
            .wbq_rvalid(wb_valid[i]), .architectural_retire(retired[i]),
            .wb_tag(wb_tag[i]), .wb_trap(wb_trap[i]), .wb_payload(wb_payload[i]),
            .wb_gpr_write(gpr_write[i]), .wb_gpr_target(gpr_target[i])
        );
    end

    // Independently track the metadata at the head of each queue.
    logic saw_reset = 1'b0;
    logic mem_full, wb_full, expect_trap, saw_hold, saw_flush, saw_wb_trap, saw_retire;
    logic [7:0] pending_tag, expected_tag;
    wire hold_mem = memu_stall || mems_translation_flush_wait || mems_fence_wait ||
                    mems_fp_iter_wait || mems_wrs_wait || mems_vector_wait;
    wire enqueue = offer && (!mem_full || !hold_mem);
    wire forward = mem_full && !hold_mem;
    wire expected_write = wb_full && !expect_trap && expected_tag[5] && expected_tag[4:0] != 0;
    wire [4:0] expected_target = expected_write ? expected_tag[4:0] : 0;
    always_ff @(posedge clk or negedge rst)
        if (!rst) saw_reset <= 1'b1;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            mem_full <= 0;
            wb_full <= 0;
            expect_trap <= 0;
            pending_tag <= 0;
            expected_tag <= 0;
            saw_hold <= 0;
            saw_flush <= 0;
            saw_wb_trap <= 0;
            saw_retire <= 0;
        end else begin
            if (mem_control_hazard)
                mem_full <= 0;
            else if (enqueue) begin
                mem_full <= 1;
                pending_tag <= tag;
            end else if (forward)
                mem_full <= 0;
            wb_full <= forward;
            if (forward) begin
                expected_tag <= pending_tag;
                expect_trap <= csru_raise_trap && !csru_trap_return;
            end
            if (mem_full && hold_mem) saw_hold <= 1;
            if (mem_full && hold_mem && mem_control_hazard) saw_flush <= 1;
            if (wb_full && expect_trap) saw_wb_trap <= 1;
            if ((&gpr_write) && wb_payload[0] != wb_payload[1]) saw_retire <= 1;
        end
    end

    assign invariant = !saw_reset || (
        ex_ready == {2{!mem_full || !hold_mem}} && mem_valid == {2{mem_full}} &&
        mem_pop == {2{!hold_mem}} && wb_valid == {2{wb_full}} &&
        retired == {2{wb_full && !expect_trap}} &&
        gpr_write == {2{expected_write}} && gpr_target == {2{expected_target}} &&
        (!wb_full || ({wb_tag[0], wb_trap[0]} == {expected_tag, expect_trap} &&
                      {wb_tag[1], wb_trap[1]} == {expected_tag, expect_trap}))
    );
    assign saw_control_and_retire = saw_reset && saw_hold && saw_flush && saw_wb_trap && saw_retire;
endmodule
