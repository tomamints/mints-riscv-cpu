// HardFloat's internal recoding never leaves this wrapper.
module fp_arith (
	input  logic [63:0] a, b, c,
	input  logic single_precision, subtract, multiply, fused,
	input  logic [1:0] fma_signs,
	input  logic [2:0] rm,
	output logic [63:0] result,
	output logic [4:0] flags
);
	logic [31:0] sr;
	logic [63:0] dr;
	logic [4:0] sflags, dflags;

	function automatic logic [31:0] unbox(input logic [63:0] bits);
		// A bad box is a quiet NaN even if its payload alone looks signaling.
		return (&bits[63:32]) ? bits[31:0] : 32'h7fc0_0000;
	endfunction

	fp_arith_lane #(8, 24) single_lane (
		.a(unbox(a)), .b(unbox(b)), .c(unbox(c)), .subtract, .multiply,
		.fused, .fma_signs, .rm, .result(sr), .flags(sflags)
	);
	fp_arith_lane #(11, 53) double_lane (
		.a, .b, .c, .subtract, .multiply, .fused, .fma_signs, .rm,
		.result(dr), .flags(dflags)
	);

	assign result = single_precision ? {32'hffff_ffff, sr} : dr;
	assign flags = single_precision ? sflags : dflags;
endmodule

module fp_arith_lane #(
	parameter int EW = 8,
	parameter int SW = 24
) (
	input  logic [EW+SW-1:0] a, b, c,
	input  logic subtract, multiply, fused,
	input  logic [1:0] fma_signs,
	input  logic [2:0] rm,
	output logic [EW+SW-1:0] result,
	output logic [4:0] flags
);
	logic [EW+SW:0] ra, rb, rc, add_out, mul_out, fma_out, selected;
	logic [4:0] add_flags, mul_flags, fma_flags;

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
	assign flags = fused ? fma_flags : multiply ? mul_flags : add_flags;
	recFNToFN #(EW, SW) ieee_result (.in(selected), .out(result));
endmodule
