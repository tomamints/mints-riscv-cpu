`default_nettype none
module fp_estimate (
	input  logic [63:0] operand,
	input  logic single_precision, rsqrt,
	input  logic [2:0] rm,
	output logic [63:0] result,
	output logic [4:0] flags
);
	// RVV v1.0 tables 16 and 17. Entry 0 is the leftmost packed word.
	localparam logic [127:0][6:0] RSQRT_SIG = {
		7'd52, 7'd51, 7'd50, 7'd48, 7'd47, 7'd46, 7'd44, 7'd43, 7'd42, 7'd41, 7'd40, 7'd39,
		7'd38, 7'd36, 7'd35, 7'd34, 7'd33, 7'd32, 7'd31, 7'd30, 7'd30, 7'd29, 7'd28, 7'd27,
		7'd26, 7'd25, 7'd24, 7'd23, 7'd23, 7'd22, 7'd21, 7'd20, 7'd19, 7'd19, 7'd18, 7'd17,
		7'd16, 7'd16, 7'd15, 7'd14, 7'd14, 7'd13, 7'd12, 7'd12, 7'd11, 7'd10, 7'd10, 7'd9,
		7'd9, 7'd8, 7'd7, 7'd7, 7'd6, 7'd6, 7'd5, 7'd4, 7'd4, 7'd3, 7'd3, 7'd2,
		7'd2, 7'd1, 7'd1, 7'd0, 7'd127, 7'd125, 7'd123, 7'd121, 7'd119, 7'd118, 7'd116, 7'd114,
		7'd113, 7'd111, 7'd109, 7'd108, 7'd106, 7'd105, 7'd103, 7'd102, 7'd100, 7'd99, 7'd97, 7'd96,
		7'd95, 7'd93, 7'd92, 7'd91, 7'd90, 7'd88, 7'd87, 7'd86, 7'd85, 7'd84, 7'd83, 7'd82,
		7'd80, 7'd79, 7'd78, 7'd77, 7'd76, 7'd75, 7'd74, 7'd73, 7'd72, 7'd71, 7'd70, 7'd70,
		7'd69, 7'd68, 7'd67, 7'd66, 7'd65, 7'd64, 7'd63, 7'd63, 7'd62, 7'd61, 7'd60, 7'd59,
		7'd59, 7'd58, 7'd57, 7'd56, 7'd56, 7'd55, 7'd54, 7'd53
	};
	localparam logic [127:0][6:0] RECIP_SIG = {
		7'd127, 7'd125, 7'd123, 7'd121, 7'd119, 7'd117, 7'd116, 7'd114, 7'd112, 7'd110, 7'd109, 7'd107,
		7'd105, 7'd104, 7'd102, 7'd100, 7'd99, 7'd97, 7'd96, 7'd94, 7'd93, 7'd91, 7'd90, 7'd88,
		7'd87, 7'd85, 7'd84, 7'd83, 7'd81, 7'd80, 7'd79, 7'd77, 7'd76, 7'd75, 7'd74, 7'd72,
		7'd71, 7'd70, 7'd69, 7'd68, 7'd66, 7'd65, 7'd64, 7'd63, 7'd62, 7'd61, 7'd60, 7'd59,
		7'd58, 7'd57, 7'd56, 7'd55, 7'd54, 7'd53, 7'd52, 7'd51, 7'd50, 7'd49, 7'd48, 7'd47,
		7'd46, 7'd45, 7'd44, 7'd43, 7'd42, 7'd41, 7'd40, 7'd40, 7'd39, 7'd38, 7'd37, 7'd36,
		7'd35, 7'd35, 7'd34, 7'd33, 7'd32, 7'd31, 7'd31, 7'd30, 7'd29, 7'd28, 7'd28, 7'd27,
		7'd26, 7'd25, 7'd25, 7'd24, 7'd23, 7'd23, 7'd22, 7'd21, 7'd21, 7'd20, 7'd19, 7'd19,
		7'd18, 7'd17, 7'd17, 7'd16, 7'd15, 7'd15, 7'd14, 7'd14, 7'd13, 7'd12, 7'd12, 7'd11,
		7'd11, 7'd10, 7'd9, 7'd9, 7'd8, 7'd8, 7'd7, 7'd7, 7'd6, 7'd5, 7'd5, 7'd4,
		7'd4, 7'd3, 7'd3, 7'd2, 7'd2, 7'd1, 7'd1, 7'd0
	};

	// Align S and D to the same fraction bus before normalizing subnormals.
	wire sign_bit = single_precision ? operand[31] : operand[63];
	wire [10:0] exp_in = single_precision ? {3'b0, operand[30:23]} : operand[62:52];
	wire [51:0] frac_in = single_precision ? {operand[22:0], 29'b0} : operand[51:0];
	wire [10:0] exp_max = single_precision ? 11'd255 : 11'd2047;
	wire signed [12:0] bias = single_precision ? 13'sd127 : 13'sd1023;
	wire is_nan = exp_in == exp_max && frac_in != 0;
	wire is_zero = exp_in == 0 && frac_in == 0;
	wire subnormal = exp_in == 0 && !is_zero;
	logic [5:0] leading_zeros;
	countLeadingZeros #(52, 6) lzc (.in(frac_in), .count(leading_zeros));
	wire [51:0] normalized_frac = subnormal ? frac_in << (leading_zeros + 6'd1) : frac_in;
	wire signed [12:0] normalized_exp = subnormal ?
		-$signed({7'b0, leading_zeros}) : $signed({2'b0, exp_in});
	wire signed [12:0] recip_exp = (bias <<< 1) - 13'sd1 - normalized_exp;
	wire signed [12:0] rsqrt_exp = (bias + (bias <<< 1) - 13'sd1 - normalized_exp) >>> 1;
	wire [6:0] estimate = rsqrt ?
		RSQRT_SIG[~{normalized_exp[0], normalized_frac[51:46]}] : RECIP_SIG[~normalized_frac[51:45]];
	wire [52:0] normalized_result = {1'b1, estimate, 45'b0};
	wire finite_overflow = rm == 3'd1 || (sign_bit ? rm == 3'd3 : rm == 3'd2);
	logic sign_out;
	logic [10:0] exp_out;
	logic [51:0] frac_out;
	always_comb begin
		sign_out = sign_bit;
		exp_out = '0;
		frac_out = '0;
		flags = '0;
		if (is_nan || (rsqrt && sign_bit && !is_zero)) begin
			sign_out = 1'b0;
			exp_out = exp_max;
			frac_out[51] = 1'b1;
			flags[4] = !is_nan || !frac_in[51];
		end else if (is_zero) begin
			exp_out = exp_max;
			flags[3] = 1'b1;
		end else if (exp_in != exp_max) begin
			if (rsqrt) begin
				exp_out = 11'(rsqrt_exp);
				frac_out = normalized_result[51:0];
			end else if (recip_exp > $signed({2'b0, (exp_max - 11'd1)})) begin
				exp_out = finite_overflow ? exp_max - 11'd1 : exp_max;
				frac_out = finite_overflow ? '1 : '0;
				flags = 5'b00101; // OF | NX
			end else if (recip_exp <= 13'sd0) begin
				frac_out = 52'(normalized_result >> (recip_exp == 0 ? 1 : 2));
			end else begin
				exp_out = 11'(recip_exp);
				frac_out = normalized_result[51:0];
			end
		end
	end
	assign result = single_precision ? {32'hffff_ffff, sign_out, exp_out[7:0], frac_out[51:29]} :
		{sign_out, exp_out, frac_out};
endmodule
`default_nettype wire
