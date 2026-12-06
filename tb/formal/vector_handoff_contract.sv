// The scheduler's done signal and the other pipeline controls are public at
// this boundary. Vector results are arbitrary and unrelated across copies.
module vector_handoff_contract (
    input corectrl::InstCtrl ctrl,
    input logic slot_valid, vector_done, wb_ready, trap, mem_stall,
    input logic translation_wait, fence_wait, fp_wait, wrs_wait,
    input logic [63:0] result_a, result_b, csr_result,
    output logic invariant, saw_wait, saw_hold, saw_commit, saw_trap
);
    import corectrl::*;

    wire [1:0] launch, commit, vector_wait, pop, forward;
    wire [1:0][63:0] payload;
    for (genvar i = 0; i < 2; i++) begin : copy
        vector_handoff_path live (
            .mems_ctrl(ctrl), .memq_rvalid(slot_valid), .vector_done(vector_done),
            .wbq_wready(wb_ready), .csru_raise_trap(trap), .memu_stall(mem_stall),
            .mems_translation_flush_wait(translation_wait), .mems_fence_wait(fence_wait),
            .mems_fp_iter_wait(fp_wait), .mems_wrs_wait(wrs_wait),
            .vector_scalar_result(i == 0 ? result_a : result_b), .csru_rdata(csr_result),
            .mems_vector_valid(launch[i]), .mems_vector_commit(commit[i]),
            .mems_vector_wait(vector_wait[i]), .memq_rready(pop[i]), .wbq_wvalid(forward[i]),
            .payload(payload[i])
        );
    end

    wire vector_slot = ctrl.vector_int_op != VINT_NONE;
    wire active = vector_slot && slot_valid && !trap;
    wire pending = active && !vector_done;
    wire available = !(mem_stall || translation_wait || fence_wait || fp_wait || wrs_wait || pending);

    assign invariant = launch == {2{active}} && vector_wait == {2{pending}} &&
        pop == {2{wb_ready && available}} && forward == {2{slot_valid && available}} &&
        commit == {2{active && vector_done && wb_ready && available}} &&
        payload[0] == (vector_slot ? result_a : csr_result) &&
        payload[1] == (vector_slot ? result_b : csr_result);

    wire distinct_vector_slot = vector_slot && slot_valid && result_a != result_b;
    assign saw_wait   = distinct_vector_slot && !trap && !vector_done && launch[0] && !pop[0];
    assign saw_hold   = distinct_vector_slot && !trap && vector_done && !wb_ready && forward[0] && !commit[0];
    assign saw_commit = distinct_vector_slot && !trap && (&commit) && payload[0] != payload[1];
    assign saw_trap   = distinct_vector_slot && trap && vector_done && wb_ready && !launch[0] && !commit[0];
endmodule
