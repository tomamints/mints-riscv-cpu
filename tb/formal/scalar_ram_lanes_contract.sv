// Independently describe a scalar access as a sequence of bytes spanning
// one or two 64-bit RAM beats. Arbitrary load and store data are symbolic.
module scalar_ram_lanes_contract (
    input logic [2:0] offset, funct3,
    input logic [63:0] store_data,
    input logic [127:0] ram_data,
    output logic invariant, saw_split, saw_signed, saw_single
);
    wire [63:0] load_data, store_first, store_second;
    wire [15:0] mask;
    wire crosses;
    scalar_ram_lanes_path live (offset, funct3, store_data, ram_data, load_data,
                                store_first, store_second, mask, crosses);

    wire [3:0] count = 4'd1 << funct3[1:0];
    wire [4:0] first = {2'b0, offset};
    wire [4:0] end_byte = first + {1'b0, count};
    // Use per-byte selection rather than the implementation's shifts.
    wire [7:0] load_byte [0:7];
    wire sign_byte = !funct3[2] && load_byte[count - 1'b1][7];
    wire [63:0] expected_load;
    wire [127:0] store_beats = {store_second, store_first};
    wire [15:0] lane_ok;
    for (genvar i = 0; i < 8; i++) begin : read_byte
        assign load_byte[i] = ram_data[({1'b0, offset} + 4'(i))*8 +: 8];
        assign expected_load[i*8 +: 8] = (i < count) ? load_byte[i] : {8{sign_byte}};
    end
    for (genvar i = 0; i < 16; i++) begin : write_byte
        wire selected = 5'(i) >= first && 5'(i) < end_byte;
        wire [2:0] src_byte = 3'(i) - offset;
        assign lane_ok[i] = mask[i] == selected &&
                            (!selected || store_beats[i*8 +: 8] == store_data[src_byte*8 +: 8]);
    end
    assign invariant = (&lane_ok) && crosses == (end_byte > 5'd8) && load_data == expected_load;
    assign saw_split  = crosses && offset == 3'd7 && count == 4'd8 && mask == 16'h7f80;
    assign saw_signed = !funct3[2] && count == 4'd4 && sign_byte && load_data[63];
    assign saw_single = !crosses && offset == 3'd7 && count == 4'd1 && mask == 16'h0080;
endmodule
