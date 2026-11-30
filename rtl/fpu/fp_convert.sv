// RV64 F/D conversions. Results use the same commit path as other FP ops.
module fp_convert (
	input  logic [63:0] fp_src, int_src,
	input  logic to_int, from_int, single_precision, int_unsigned, int_long,
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
	input  logic int_short,
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
	input  logic from_half, to_half,
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFA
	input logic modular_word,
`endif
	input  logic [2:0] rm,
	output logic [63:0] result,
	output logic [4:0] flags
);
	logic [31:0] s_input, s_result, int_word;
	logic [63:0] int_input, int_result, int_dword, d_result;
	logic [32:0] s_rec, s_from_int, narrowed;
	logic [64:0] d_rec, d_from_int, widened, int_from_rec;
	logic [2:0] int_word_flags, int_dword_flags, int_flags;
	logic [4:0] s_from_flags, d_from_flags, narrow_flags, widen_flags;
	logic int_invalid;

	assign s_input = (&fp_src[63:32]) ? fp_src[31:0] : 32'h7fc0_0000;
	assign int_input =
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		int_short ? {{48{!int_unsigned && int_src[15]}}, int_src[15:0]} :
`endif
		int_long ? int_src :
		{{32{!int_unsigned && int_src[31]}}, int_src[31:0]};

	fNToRecFN #(8, 24) rec_s (.in(s_input), .out(s_rec));
	fNToRecFN #(11, 53) rec_d (.in(fp_src), .out(d_rec));
	recFNToRecFN #(8, 24, 11, 53) widen (
		.control(1'b1), .in(s_rec), .roundingMode(rm),
		.out(widened), .exceptionFlags(widen_flags)
	);
	recFNToRecFN #(11, 53, 8, 24) narrow (
		.control(1'b1), .in(d_rec), .roundingMode(rm),
		.out(narrowed), .exceptionFlags(narrow_flags)
	);

	iNToRecFN #(64, 8, 24) int_to_s (
		.control(1'b1), .signedIn(!int_unsigned), .in(int_input),
		.roundingMode(rm), .out(s_from_int), .exceptionFlags(s_from_flags)
	);
	iNToRecFN #(64, 11, 53) int_to_d (
		.control(1'b1), .signedIn(!int_unsigned), .in(int_input),
		.roundingMode(rm), .out(d_from_int), .exceptionFlags(d_from_flags)
	);

	// Widening a finite S input is exact. A NaN still results in NV on
	// integer conversion, whether or not the widening quieted it.
	assign int_from_rec = single_precision ? widened : d_rec;
	recFNToIN #(11, 53, 32) fp_to_word (
		.control(1'b1), .in(int_from_rec), .roundingMode(rm),
		.signedOut(!int_unsigned), .out(int_word), .intExceptionFlags(int_word_flags)
	);
	recFNToIN #(11, 53, 64) fp_to_dword (
		.control(1'b1), .in(int_from_rec), .roundingMode(rm),
		.signedOut(!int_unsigned), .out(int_dword), .intExceptionFlags(int_dword_flags)
	);
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
	// Short results saturate at the actual destination width, not at 32 bits.
	logic [15:0] int_halfword;
	logic [2:0] int_halfword_flags;
	recFNToIN #(11, 53, 16) fp_to_halfword (
		.control(1'b1), .in(int_from_rec), .roundingMode(rm),
		.signedOut(!int_unsigned), .out(int_halfword), .intExceptionFlags(int_halfword_flags)
	);
`endif
	// RV64 sign-extends the W result even after an unsigned conversion.
	assign int_result =
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		int_short ? {{48{int_halfword[15]}}, int_halfword} :
`endif
		int_long ? int_dword : {{32{int_word[31]}}, int_word};
	assign int_flags =
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		int_short ? int_halfword_flags :
`endif
		int_long ? int_dword_flags : int_word_flags;
	assign int_invalid = |int_flags[2:1];

	recFNToFN #(8, 24) ieee_s (.in(from_int ? s_from_int : narrowed), .out(s_result));
	recFNToFN #(11, 53) ieee_d (.in(from_int ? d_from_int : widened), .out(d_result));
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
	logic [15:0] h_input, h_result;
	logic [31:0] s_from_h;
	logic [63:0] d_from_h;
	logic [16:0] h_rec, h_from_s, h_from_d;
	logic [32:0] s_from_h_rec;
	logic [64:0] d_from_h_rec;
	logic [4:0] h_from_s_flags, h_from_d_flags, s_from_h_flags, d_from_h_flags;

	// Invalid boxing is treated as a canonical quiet NaN for arithmetic
	// conversions, not for raw loads, stores, and moves.
	assign h_input = (&fp_src[63:16]) ? fp_src[15:0] : 16'h7e00;
	fNToRecFN #(5, 11) rec_h (.in(h_input), .out(h_rec));
	recFNToRecFN #(5, 11, 8, 24) h_to_s (
		.control(1'b1), .in(h_rec), .roundingMode(rm),
		.out(s_from_h_rec), .exceptionFlags(s_from_h_flags)
	);
	recFNToRecFN #(5, 11, 11, 53) h_to_d (
		.control(1'b1), .in(h_rec), .roundingMode(rm),
		.out(d_from_h_rec), .exceptionFlags(d_from_h_flags)
	);
	recFNToRecFN #(8, 24, 5, 11) s_to_h (
		.control(1'b1), .in(s_rec), .roundingMode(rm),
		.out(h_from_s), .exceptionFlags(h_from_s_flags)
	);
	// Converting D to H through S would round twice.
	recFNToRecFN #(11, 53, 5, 11) d_to_h (
		.control(1'b1), .in(d_rec), .roundingMode(rm),
		.out(h_from_d), .exceptionFlags(h_from_d_flags)
	);
	recFNToFN #(5, 11) ieee_h (.in(single_precision ? h_from_s : h_from_d), .out(h_result));
	recFNToFN #(8, 24) ieee_s_from_h (.in(s_from_h_rec), .out(s_from_h));
	recFNToFN #(11, 53) ieee_d_from_h (.in(d_from_h_rec), .out(d_from_h));
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFA
	logic [31:0] mod_magnitude, mod_result;
	int d_exponent;

	// Return the low word of the unbounded RTZ integer. Exponents below
	// zero truncate to zero; at 84 and above all occupied bits are above bit 31.
	assign d_exponent = int'(fp_src[62:52]) - 1023;
	always_comb begin
		mod_magnitude = '0;
		if (d_exponent >= 0 && d_exponent < 52)
			mod_magnitude = 32'({1'b1, fp_src[51:0]} >> 6'(52 - d_exponent));
		else if (d_exponent >= 52 && d_exponent < 84)
			mod_magnitude = fp_src[31:0] << 5'(d_exponent - 52);
	end
	assign mod_result = fp_src[63] ? -mod_magnitude : mod_magnitude;
`endif
	assign result =
`ifdef SVCPU_EXPERIMENTAL_ZFA
		modular_word ? {{32{mod_result[31]}}, mod_result} :
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
		to_half ? {48'hffff_ffff_ffff, h_result} :
		from_half ? (single_precision ? {32'hffff_ffff, s_from_h} : d_from_h) :
`endif
		to_int ? int_result : single_precision ? {32'hffff_ffff, s_result} : d_result;
	assign flags =
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
		to_half ? (single_precision ? h_from_s_flags : h_from_d_flags) :
		from_half ? (single_precision ? s_from_h_flags : d_from_h_flags) :
`endif
		to_int ? {int_invalid, 3'b000, !int_invalid && int_flags[0]} :
		from_int ? (single_precision ? s_from_flags : d_from_flags) :
		(single_precision ? narrow_flags : widen_flags);
endmodule
