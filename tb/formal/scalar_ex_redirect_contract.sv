import eei::*;
import corectrl::*;

// Decoder receives a canonical instruction (compressed inputs are expanded in
// fetch). Arithmetic opcode families are a superset of the applicable Zkt
// forms. Their result data must not create an EX redirect in this slice.
module scalar_ex_redirect_contract (
    input Inst bits,
    input logic is_rvc, offer, ready, exception_pending, older_redirect,
    input logic guessed_taken, condition_a, condition_b,
    input Addr pc, guessed_pc, alu_a, alu_b,
    output logic invariant, saw_ordinary, saw_older, saw_control
);
    wire decoded;
    InstCtrl ctrl;
    UIntX imm;
    inst_decoder decode (.bits(bits), .is_rvc(is_rvc), .valid(decoded), .ctrl(ctrl), .imm(imm));
    wire arithmetic = bits[6:0] inside {OP_LUI, OP_AUIPC, OP_OP_IMM, OP_OP,
                                        OP_OP_IMM_32, OP_OP_32};
    wire [1:0] redirect;
    for (genvar i = 0; i < 2; i++) begin : copy
        scalar_ex_redirect_path live (
            .exs_inst_bits(bits), .exs_ctrl(ctrl), .exs_inst_expt(exception_pending),
            .exs_valid(offer && decoded), .exq_rready(ready), .mem_control_hazard(older_redirect),
            .exs_pc(pc), .exs_imm(imm), .exs_predicted_taken(guessed_taken),
            .exs_predicted_next_pc(guessed_pc), .exs_brunit_take(i == 0 ? condition_a : condition_b),
            .exs_alu_result(i == 0 ? alu_a : alu_b), .control_hazard(redirect[i])
        );
    end

    assign invariant = !arithmetic || !decoded ||
        (!ctrl.is_jump && !inst_is_br(ctrl) && redirect == {2{older_redirect}});
    wire eligible = arithmetic && decoded && offer && ready && !exception_pending && alu_a != alu_b;
    assign saw_ordinary = eligible && guessed_taken && !older_redirect && !redirect[0];
    assign saw_older = eligible && older_redirect && (&redirect);
    assign saw_control = !arithmetic && decoded && offer && ready && !exception_pending &&
                         !older_redirect && redirect[0];
endmodule
