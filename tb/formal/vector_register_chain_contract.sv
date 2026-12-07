import eei::*;
import corectrl::*;

// The two instances keep their live vector register files. A public mask
// controls vadd, then a data-dependent compare overwrites v0 and vmerge
// consumes it as data. Only the original integer register operands differ.
module vector_register_chain_contract (
    input logic clk, allow_accept,
    input logic [1:0][31:0] left, right,
    output logic bad, saw_distinct_held_completion
);
    logic rst = 0;
    always_ff @(posedge clk) rst <= 1;
    typedef enum logic [3:0] {Start, LoadMask, LoadLeft, LoadRight, LoadDest, Add, Compare, Merge, Extract, End} Phase;
    Phase phase;
    logic [1:0][31:0] saved_left, saved_right;
    wire [1:0] done, illegal, registers_in_scope;
    wire [1:0][2:0] state;
    wire [1:0][6:0] element;
    wire [1:0][63:0] result;
    wire accept = (&done) && allow_accept;
    logic spent_hold;
    logic [3:0] run_clock;
    logic [31:0] bits;

    function automatic logic [31:0] inst(input logic [5:0] f6, input logic vm,
                                         input logic [4:0] vs2, vs1, input logic [2:0] f3,
                                         input logic [4:0] vd);
        return {f6, vm, vs2, vs1, f3, vd, 7'h57};
    endfunction

    always_comb begin
        unique case (phase)
            LoadMask:  bits = inst(6'h17, 1, 0, 5, 4, 0);  // vmv.v.x
            LoadLeft:  bits = inst(6'h17, 1, 0, 5, 4, 8);
            LoadRight: bits = inst(6'h17, 1, 0, 5, 4, 16);
            LoadDest:  bits = inst(6'h17, 1, 0, 5, 4, 24);
            Add:       bits = inst(6'h00, 0, 8, 16, 0, 24); // vadd.vv v24,v8,v16,v0.t
            Compare:   bits = inst(6'h18, 1, 24, 0, 3, 0); // vmseq.vi v0,v24,0
            Merge:     bits = inst(6'h17, 0, 24, 7, 3, 28);// vmerge.vim v28,v24,7,v0
            Extract:   bits = inst(6'h10, 1, 28, 0, 2, 6);// vmv.x.s x6,v28
            default:   bits = 0;
        endcase
    end

    wire VecIntOp decoded = decode_vector_int(bits);
    wire eligible = decoded inside {VINT_MOV, VINT_ADD, VINT_MASK_CMP, VINT_MERGE, VINT_EXTRACT};

    for (genvar i = 0; i < 2; i++) begin : replica
        wire [31:0] scalar = phase == LoadLeft ? saved_left[i] :
                             phase == LoadRight ? saved_right[i] :
                             phase == LoadDest ? 32'd9 : 32'd5;
        vector_intunit dut (
            .clk(clk), .rst(rst), .valid(phase != Start && phase != End), .accept(accept),
            .op(decoded), .bits(bits), .scalar({32'b0, scalar}), .vtype(64'd16),
            .vl(8'd3), .vstart(7'd0), .vxrm(2'b0), .fp_scalar(64'd0), .fp_result(64'd0),
            .fp_lane_flags(5'd0), .fp_iter_done(1'b0), .stride(64'd0), .element_rdata(64'd0),
            .element_complete(1'b0), .element_trim(1'b0), .illegal(illegal[i]), .done(done[i]),
            .scalar_result(result[i]), .observed_state(state[i]), .observed_element(element[i]),
            .observed_register_route(registers_in_scope[i])
        );
    end

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            phase <= Start;
            saved_left <= 0;
            saved_right <= 0;
            spent_hold <= 0;
            run_clock <= 0;
        end else if (phase == Start) begin
            saved_left <= left;
            saved_right <= right;
            phase <= LoadMask;
        end else if (phase != End) begin
            if (&done) begin
                run_clock <= 0;
                if (!allow_accept) spent_hold <= 1;
                unique case (phase)
                    LoadMask:  if (accept) phase <= LoadLeft;
                    LoadLeft:  if (accept) phase <= LoadRight;
                    LoadRight: if (accept) phase <= LoadDest;
                    LoadDest:  if (accept) phase <= Add;
                    Add:       if (accept) phase <= Compare;
                    Compare:   if (accept) phase <= Merge;
                    Merge:     if (accept) phase <= Extract;
                    Extract:   if (accept) phase <= End;
                    default: ;
                endcase
            end else if (!(&run_clock)) run_clock <= run_clock + 1'b1;
        end
    end

    // Architectural values are compared independently in the simulator
    // and Sail replays. This miter checks only the live control schedule.
    assign bad = rst && phase != Start && phase != End &&
                 (!eligible || !(&registers_in_scope) || (|illegal) || done[0] != done[1] ||
                  state[0] != state[1] || element[0] != element[1] || run_clock >= 8);
    assign saw_distinct_held_completion =
        rst && phase == Extract && (&done) && result[0] != result[1] && spent_hold;
endmodule
