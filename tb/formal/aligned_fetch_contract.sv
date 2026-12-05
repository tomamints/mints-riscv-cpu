// A naturally aligned instruction is selected from one arbitrary fetch
// beat. This contract begins at the FIFO data, not at memory acceptance.
module aligned_fetch_contract (
    input logic [63:0] beat,
    input logic [2:0] offset,
    output logic invariant, saw_last_parcel, saw_high_word
);
    wire [15:0] parcel;
    wire [31:0] word_bits;
    wire is_rvc;
    aligned_fetch_path dut (
        .rdata(beat), .offset(offset), .rvcc_inst16(parcel), .instr_word(word_bits), .is_rvc(is_rvc)
    );

    wire [63:0] shifted = beat >> (8 * offset);
    wire even_offset = !offset[0];
    wire aligned_word = offset == 0 || offset == 4;
    assign invariant =
        (!even_offset || (parcel == shifted[15:0] && is_rvc == (shifted[1:0] != 2'b11))) &&
        (!aligned_word || word_bits == shifted[31:0]);
    assign saw_last_parcel = offset == 6 && is_rvc && parcel != 0;
    assign saw_high_word = offset == 4 && !is_rvc && word_bits != beat[31:0];
endmodule
