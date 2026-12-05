import eei::*;

// Multiplication operations only. Division is outside Zkt.
module muldiv_timing_contract (
    input logic clk, rst, request,
    input logic [1:0] operation,
    input logic word_op,
    input UIntX a, b, c, d,
    output logic invariant, two_completions
);
    wire ready_a, ready_b, done_a, done_b, legal_a, legal_b;
    wire [6:0] phase_a, phase_b;
    muldivunit one (
        .clk(clk), .rst(rst), .ready(ready_a), .valid(request),
        .funct3({1'b0, operation}), .is_op32(word_op), .op1(a), .op2(b),
        .rvalid(done_a), .formal_phase(phase_a), .formal_legal(legal_a)
    );
    muldivunit two (
        .clk(clk), .rst(rst), .ready(ready_b), .valid(request),
        .funct3({1'b0, operation}), .is_op32(word_op), .op1(c), .op2(d),
        .rvalid(done_b), .formal_phase(phase_b), .formal_legal(legal_b)
    );

    logic saw_reset = 1'b0;
    logic [6:0] deadline;
    logic [1:0] completions;
    always_ff @(posedge clk or negedge rst)
        if (!rst) saw_reset <= 1'b1;

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            deadline <= 0;
            completions <= 0;
        end else begin
            if (deadline != 0) deadline <= deadline - 1'b1;
            else if (request) deadline <= 67;
            if (done_a && completions != 2) completions <= completions + 1'b1;
        end
    end

    assign invariant = !saw_reset || (
        legal_a && legal_b && deadline <= 67 &&
        phase_a == deadline && phase_b == deadline &&
        ready_a == (deadline == 0) && ready_b == (deadline == 0) &&
        done_a == (deadline == 1) && done_b == (deadline == 1)
    );
    assign two_completions = saw_reset && completions == 2;
endmodule
