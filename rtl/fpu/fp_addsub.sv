// Scalar F/D add/sub datapath. HardFloat's recoding is private to this
// wrapper. The architectural registers always hold IEEE/RISC-V bit patterns.
module fp_addsub (
	input  logic [63:0] a, b,
	input  logic single_precision, subtract,
	input  logic [2:0] rm,
	output logic [63:0] result,
	output logic [4:0] flags
);
	localparam logic [31:0] S_QNAN = 32'h7fc0_0000;
	logic [31:0] sa, sb, sr;
	logic [63:0] dr;
	logic [32:0] sa_rec, sb_rec, sr_rec;
	logic [64:0] da_rec, db_rec, dr_rec;
	logic [4:0] sflags, dflags;

	// A malformed narrow operand acts as a quiet NaN, even if the low
	// bits alone would encode a signaling NaN.
	assign sa = (&a[63:32]) ? a[31:0] : S_QNAN;
	assign sb = (&b[63:32]) ? b[31:0] : S_QNAN;

	fNToRecFN #(8, 24) rec_sa (.in(sa), .out(sa_rec));
	fNToRecFN #(8, 24) rec_sb (.in(sb), .out(sb_rec));
	fNToRecFN #(11, 53) rec_da (.in(a), .out(da_rec));
	fNToRecFN #(11, 53) rec_db (.in(b), .out(db_rec));

	// HardFloat's RISC-V specialization supplies canonical NaNs. Control
	// 1 selects tininess after rounding. Both flag layouts are NV/DZ/OF/UF/NX.
	addRecFN #(8, 24) s_addsub (
		.control(1'b1), .subOp(subtract), .a(sa_rec), .b(sb_rec),
		.roundingMode(rm), .out(sr_rec), .exceptionFlags(sflags)
	);
	addRecFN #(11, 53) d_addsub (
		.control(1'b1), .subOp(subtract), .a(da_rec), .b(db_rec),
		.roundingMode(rm), .out(dr_rec), .exceptionFlags(dflags)
	);
	recFNToFN #(8, 24) ieee_sr (.in(sr_rec), .out(sr));
	recFNToFN #(11, 53) ieee_dr (.in(dr_rec), .out(dr));

	assign result = single_precision ? {32'hffff_ffff, sr} : dr;
	assign flags = single_precision ? sflags : dflags;
endmodule
