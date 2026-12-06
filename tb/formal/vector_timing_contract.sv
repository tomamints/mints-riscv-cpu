import eei::*;
import corectrl::*;

// Compare the actual arithmetic scheduler with data left independent. The
// selected mask bit is a shared public input only at the lane-enable cut.
module vector_timing_contract (
    input logic clk, rst, valid, accept, public_mask,
    input Inst bits,
    input UIntX vtype, slide_amount, scalar_a, scalar_b, fp_a, fp_b, alu_a, alu_b,
    input logic [32*VECTOR_VLEN-1:0] source_a, source_b,
    input logic [7:0] vl,
    input logic [6:0] vstart,
    input logic [1:0] vxrm,
    output logic invariant, saw_mul_completion, saw_register_write
);
    wire VecIntOp decoded = decode_vector_int(bits);
    wire eligible = decoded inside {
        VINT_MOV, VINT_EXTRACT, VINT_INSERT,
        VINT_ADD, VINT_SUB, VINT_RSUB, VINT_AND, VINT_OR, VINT_XOR,
        VINT_SLL, VINT_SRL, VINT_SRA, VINT_SLIDEUP, VINT_SLIDEDOWN,
        VINT_ANDN, VINT_BREV, VINT_BREV8, VINT_REV8, VINT_CLZ, VINT_CTZ, VINT_CPOP,
        VINT_ROL, VINT_ROR, VINT_WSLL, VINT_MASK_CMP, VINT_MASK_LOGIC,
        VINT_MUL, VINT_MAC, VINT_WMUL, VINT_WMAC, VINT_GATHER, VINT_GATHER16,
        VINT_NSHIFT, VINT_WADDSUB, VINT_EXTEND, VINT_MERGE, VINT_SLIDE1,
        VINT_CARRY, VINT_WHOLE_COPY, VINT_FP_PERM
    };
    wire VecIntOp op = eligible ? decoded : VINT_NONE;
    wire enabled = valid && eligible;
    wire model_scope = !vector_is_memory(op) && !(op inside {VINT_DIVREM, VINT_COMPRESS, VINT_FP_ITER});
    // Zvkt treats the scalar offset of vslideup/down.vx as control.
    // vslide1up/down.vx instead inserts scalar data, which stays independent.
    wire public_scalar_offset = bits[14:12] == 3'b100 && (op inside {VINT_SLIDEUP, VINT_SLIDEDOWN});

    wire [1:0] done, illegal, schedule_legal, mul_legal, launch, reply;
    wire [1:0][2:0] schedule_state, field;
    wire [1:0][6:0] element, mul_phase;
    wire [1:0][3:0] write_site;
    wire [1:0][4:0] write_reg;
    wire [1:0][6:0] write_bit;
    for (genvar i = 0; i < 2; i++) begin : replica
        vector_intunit dut (
            .clk(clk), .rst(rst), .valid(enabled), .accept(accept), .op(op),
            .bits(bits), .scalar(public_scalar_offset ? slide_amount : (i == 0 ? scalar_a : scalar_b)),
            .vtype(vtype), .vl(vl), .vstart(vstart), .vxrm(vxrm),
            .fp_scalar(i == 0 ? fp_a : fp_b), .fp_result(64'd0),
            .fp_lane_flags(5'd0), .fp_iter_done(1'b0), .stride(64'd0),
            .element_rdata(64'd0), .element_complete(1'b0), .element_trim(1'b0),
            .illegal(illegal[i]), .done(done[i]), .formal_mask_bit(public_mask),
            .formal_vregs(i == 0 ? source_a : source_b),
            .formal_alu_result(i == 0 ? alu_a : alu_b),
            .formal_state(schedule_state[i]), .formal_element(element[i]),
            .formal_schedule_legal(schedule_legal[i]), .formal_mul_legal(mul_legal[i]),
            .formal_write_site(write_site[i]), .formal_write_reg(write_reg[i]),
            .formal_write_bit(write_bit[i]), .formal_field(field[i]),
            .formal_mul_phase(mul_phase[i]), .formal_mul_launch(launch[i]), .formal_mul_reply(reply[i])
        );
    end

    logic saw_reset = 1'b0;
    always_ff @(posedge clk or negedge rst)
        if (!rst) saw_reset <= 1'b1;
    assign invariant = !saw_reset || (
        model_scope && (&schedule_legal) && (&mul_legal) && schedule_state[0] == schedule_state[1] &&
        // Segment fields are zero in the checked, non-memory scheduler paths.
        field[0] == 0 && field[1] == 0 &&
        element[0] == element[1] && mul_phase[0] == mul_phase[1] &&
        done[0] == done[1] && illegal[0] == illegal[1] &&
        write_site[0] == write_site[1] && write_reg[0] == write_reg[1] && write_bit[0] == write_bit[1] &&
        launch[0] == launch[1] && reply[0] == reply[1]
    );
    assign saw_mul_completion = saw_reset && reply[0] && reply[1];
    assign saw_register_write = saw_reset && write_site[0] != 0 && write_site[1] != 0 &&
                                write_reg[0] == 5'd24 && write_reg[1] == 5'd24;
endmodule
