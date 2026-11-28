// One in-order FP operation at a time. Capture HardFloat's one-cycle
// response so the result remains valid until the pipeline accepts it.
module fp_divsqrt (
	input  logic clk, rst,
	input  logic req_valid, consume, cancel,
	input  logic single_precision, sqrt_op,
	input  logic [63:0] a, b,
	input  logic [2:0] rm,
	output logic done,
	output logic [63:0] result,
	output logic [4:0] flags
);
	logic pending, launch, s_ready, d_ready, s_valid, d_valid;
	logic [31:0] sa, sb, s_result;
	logic [63:0] d_result;
	logic [4:0] s_flags, d_flags;

	assign sa = (&a[63:32]) ? a[31:0] : 32'h7fc00000;
	assign sb = (&b[63:32]) ? b[31:0] : 32'h7fc00000;
	assign launch = req_valid && !pending && !done;

	fp_divsqrt_lane #(8, 24) single_lane (
		.clk, .rst, .req_valid(launch && single_precision), .req_ready(s_ready),
		.sqrt_op, .a(sa), .b(sb), .rm, .resp_valid(s_valid),
		.result(s_result), .flags(s_flags)
	);
	fp_divsqrt_lane #(11, 53) double_lane (
		.clk, .rst, .req_valid(launch && !single_precision), .req_ready(d_ready),
		.sqrt_op, .a, .b, .rm, .resp_valid(d_valid),
		.result(d_result), .flags(d_flags)
	);

	// Precision and operands come from the same retained MEM entry. A
	// cancelled entry cannot expose a late response because pending is clear.
	always_ff @(posedge clk or negedge rst) begin
		if (!rst) begin
			pending <= 1'b0;
			done <= 1'b0;
			result <= '0;
			flags <= '0;
		end else if (cancel || consume) begin
			pending <= 1'b0;
			done <= 1'b0;
		end else if (pending && (single_precision ? s_valid : d_valid)) begin
			pending <= 1'b0;
			done <= 1'b1;
			result <= single_precision ? {32'hffff_ffff, s_result} : d_result;
			flags <= single_precision ? s_flags : d_flags;
		end else if (launch && (single_precision ? s_ready : d_ready)) begin
			pending <= 1'b1;
		end
	end
endmodule

module fp_divsqrt_lane #(
	parameter int EW = 8,
	parameter int SW = 24
) (
	input  logic clk, rst, req_valid, sqrt_op,
	input  logic [EW+SW-1:0] a, b,
	input  logic [2:0] rm,
	output logic req_ready, resp_valid,
	output logic [EW+SW-1:0] result,
	output logic [4:0] flags
);
	logic [EW+SW:0] ra, rb, rec_result;

	fNToRecFN #(EW, SW) rec_a (.in(a), .out(ra));
	fNToRecFN #(EW, SW) rec_b (.in(b), .out(rb));
	divSqrtRecFN_small #(EW, SW) divsqrt (
		.nReset(rst), .clock(clk), .control(1'b1), .inReady(req_ready),
		.inValid(req_valid), .sqrtOp(sqrt_op), .a(ra), .b(rb), .roundingMode(rm),
		.outValid(resp_valid), .sqrtOpOut(), .out(rec_result), .exceptionFlags(flags)
	);
	recFNToFN #(EW, SW) ieee_result (.in(rec_result), .out(result));
endmodule
