// Opt-in verification probe. This file is not part of the production file list.
module rvv_irq_probe (
    input logic clk, rst,
    input logic [63:0] cycle, pc,
    input logic vector_mem, vector_commit, element_start, element_wait, mtip, timer_trap
);
    logic enabled, active, saw_pending, saw_stall;
    logic [63:0] target_pc;

    initial enabled = $value$plusargs("RVV_IRQ_PC=%h", target_pc) != 0;

    always @(posedge clk) begin
        if (!rst) begin
            active <= 0;
            saw_pending <= 0;
            saw_stall <= 0;
        end else if (enabled) begin
            if (timer_trap && pc == target_pc + 64'd4)
                $display("[RVV-IRQ] taken cycle=%0d", cycle);
            if (vector_mem && pc == target_pc) begin
                if (!active && element_start) begin
                    active <= 1;
                    $display("[RVV-IRQ] start cycle=%0d mtip=%0b", cycle, mtip);
                end
                if (active && mtip && !saw_pending) begin
                    saw_pending <= 1;
                    $display("[RVV-IRQ] pending cycle=%0d", cycle);
                end
                if (active && mtip && element_wait && !saw_stall) begin
                    saw_stall <= 1;
                    $display("[RVV-IRQ] stalled cycle=%0d", cycle);
                end
                if (active && vector_commit) begin
                    active <= 0;
                    saw_pending <= 0;
                    saw_stall <= 0;
                    $display("[RVV-IRQ] complete cycle=%0d", cycle);
                end
            end
        end
    end
endmodule

bind core rvv_irq_probe rvv_irq_trace (
    .clk(clk), .rst(rst), .cycle(debug_cycle), .pc(mems_pc),
    .vector_mem(mems_vector_valid && mems_vector_mem),
    .vector_commit(mems_vector_commit), .element_start(vector_element_start),
    .element_wait(vector_element_request && memu_stall), .mtip(aclint.mtip),
    .timer_trap(mems_valid && csru_raise_trap && csru_trap_interrupt &&
                csru_trap_cause == eei::MACHINE_TIMER_INTERRUPT)
);
