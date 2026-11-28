// HardFloat's internal recoding never leaves this wrapper.
module fp_arith (
	input  logic [63:0] a, b, c,
	input  logic single_precision, subtract, multiply, fused,
	input  logic [1:0] fma_signs,
	input  logic sign_inject, minmax, compare, classify,
	input  logic [2:0] rm, subop,
	output logic [63:0] result,
	output logic [9:0] int_result,
	output logic [4:0] flags
);
	logic [31:0] sr;
	logic [63:0] dr;
	logic [9:0] sint, dint;
	logic [4:0] sflags, dflags;

	function automatic logic [31:0] unbox(input logic [63:0] bits);
		// A bad box is a quiet NaN even if its payload alone looks signaling.
		return (&bits[63:32]) ? bits[31:0] : 32'h7fc0_0000;
	endfunction

	fp_arith_lane #(8, 24) single_lane (
		.a(unbox(a)), .b(unbox(b)), .c(unbox(c)), .subtract, .multiply,
		.fused, .fma_signs, .sign_inject, .minmax, .compare, .classify,
		.rm, .subop, .result(sr), .int_result(sint), .flags(sflags)
	);
	fp_arith_lane #(11, 53) double_lane (
		.a, .b, .c, .subtract, .multiply, .fused, .fma_signs,
		.sign_inject, .minmax, .compare, .classify, .rm, .subop,
		.result(dr), .int_result(dint), .flags(dflags)
	);

	assign result = single_precision ? {32'hffff_ffff, sr} : dr;
	assign int_result = single_precision ? sint : dint;
	assign flags = single_precision ? sflags : dflags;
endmodule

module fp_arith_lane #(
	parameter int EW = 8,
	parameter int SW = 24
) (
	input  logic [EW+SW-1:0] a, b, c,
	input  logic subtract, multiply, fused,
	input  logic [1:0] fma_signs,
	input  logic sign_inject, minmax, compare, classify,
	input  logic [2:0] rm, subop,
	output logic [EW+SW-1:0] result,
	output logic [9:0] int_result,
	output logic [4:0] flags
);
	logic [EW+SW:0] ra, rb, rc, add_out, mul_out, fma_out, selected;
	logic [4:0] add_flags, mul_flags, fma_flags, cmp_flags;
	logic [EW+SW-1:0] rounded, signed_bits, extreme;
	logic less, equal, greater;

	fNToRecFN #(EW, SW) rec_a (.in(a), .out(ra));
	fNToRecFN #(EW, SW) rec_b (.in(b), .out(rb));
	fNToRecFN #(EW, SW) rec_c (.in(c), .out(rc));

	// RISC-V specialization supplies canonical NaNs. Control 1 selects
	// tininess after rounding. Both flag layouts are NV/DZ/OF/UF/NX.
	addRecFN #(EW, SW) add_sub (
		.control(1'b1), .subOp(subtract), .a(ra), .b(rb),
		.roundingMode(rm), .out(add_out), .exceptionFlags(add_flags)
	);
	mulRecFN #(EW, SW) mul (
		.control(1'b1), .a(ra), .b(rb),
		.roundingMode(rm), .out(mul_out), .exceptionFlags(mul_flags)
	);
	mulAddRecFN #(EW, SW) fma (
		.control(1'b1), .op(fma_signs), .a(ra), .b(rb), .c(rc),
		.roundingMode(rm), .out(fma_out), .exceptionFlags(fma_flags)
	);

	assign selected = fused ? fma_out : multiply ? mul_out : add_out;
	recFNToFN #(EW, SW) ieee_result (.in(selected), .out(rounded));

	compareRecFN #(EW, SW) cmp (
		.a(ra), .b(rb), .signaling(compare && subop != 3'd2
`ifdef SVCPU_EXPERIMENTAL_ZFA
			&& !subop[2]
`endif
		),
		.lt(less), .eq(equal), .gt(greater), .unordered(), .exceptionFlags(cmp_flags)
	);
	fp_bit_ops #(EW, SW) bit_ops (
		.a, .b, .subop, .less, .equal, .greater, .classify,
		.signed_bits, .extreme, .int_result
	);

	assign result = sign_inject ? signed_bits : minmax ? extreme : rounded;
	assign flags = (compare || minmax) ? cmp_flags :
		(sign_inject || classify) ? '0 :
		fused ? fma_flags : multiply ? mul_flags : add_flags;
endmodule

// These operations inspect or reuse the architectural bits without rounding.
module fp_bit_ops #(
	parameter int EW = 8,
	parameter int SW = 24,
	localparam int W = EW + SW
) (
	input  logic [W-1:0] a, b,
	input  logic [2:0] subop,
	input  logic less, equal, greater, classify,
	output logic [W-1:0] signed_bits, extreme,
	output logic [9:0] int_result
);
	localparam logic [W-1:0] QNAN = {1'b0, {EW{1'b1}}, 1'b1, {(SW-2){1'b0}}};
	logic sign_a, sign_b, zero_a, zero_b, nan_a, nan_b;
	logic max_exp_a, min_exp_a, zero_frac_a;
	logic out_sign;
	logic [9:0] class_mask;
	logic cmp_result;

	assign sign_a = a[W-1];
	assign sign_b = b[W-1];
	assign zero_a = (a[W-2:0] == '0);
	assign zero_b = (b[W-2:0] == '0);
	assign max_exp_a = &a[W-2:SW-1];
	assign min_exp_a = !(|a[W-2:SW-1]);
	assign zero_frac_a = !(|a[SW-2:0]);
	assign nan_a = max_exp_a && !zero_frac_a;
	assign nan_b = (&b[W-2:SW-1]) && (|b[SW-2:0]);

	// The sign operations preserve the fraction, including a NaN's payload.
	assign out_sign = (subop == 3'd2) ? (sign_a ^ sign_b) :
		(subop == 3'd1) ? ~sign_b : sign_b;
	assign signed_bits = {out_sign, a[W-2:0]};

	always_comb begin
		if ((nan_a && nan_b)
`ifdef SVCPU_EXPERIMENTAL_ZFA
			|| (subop[1] && (nan_a || nan_b))
`endif
		)
			extreme = QNAN;
		else if (nan_a)
			extreme = b;
		else if (nan_b)
			extreme = a;
		else if (zero_a && zero_b)
			// Minimum prefers -0, maximum prefers +0.
			extreme = {subop[0] ? (sign_a & sign_b) : (sign_a | sign_b), {(W-1){1'b0}}};
		else
			extreme = (subop[0] ? greater : less) ? a : b;
	end

	always_comb begin
		class_mask = '0;
		if (nan_a)
			class_mask[a[SW-2] ? 9 : 8] = 1'b1;
		else if (max_exp_a)
			class_mask[sign_a ? 0 : 7] = 1'b1;
		else if (min_exp_a)
			class_mask[zero_frac_a ? (sign_a ? 3 : 4) : (sign_a ? 2 : 5)] = 1'b1;
		else
			class_mask[sign_a ? 1 : 6] = 1'b1;
	end

	assign cmp_result = (subop[1:0] == 2'd2) ? equal : subop[0] ? less : less || equal;
	assign int_result = classify ? class_mask : {9'd0, cmp_result};
endmodule
