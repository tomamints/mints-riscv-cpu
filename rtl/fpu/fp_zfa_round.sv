// Zfa FLI and round-to-integral operations. The rounded result remains FP.
module fp_zfa_round #(
	parameter int EW = 8,
	parameter int FRAC = 23,
	localparam int W = 1 + EW + FRAC
) (
	input logic [W-1:0] a,
	input logic [2:0] rm,
	input logic [4:0] immediate_index,
	input logic immediate, exact,
	output logic [W-1:0] result,
	output logic [4:0] flags
);
	localparam int BIAS = (1 << (EW-1)) - 1;
	localparam logic [W-2:0] ONE = {EW'(BIAS), {FRAC{1'b0}}};
	localparam logic [W-2:0] HALF = {EW'(BIAS-1), {FRAC{1'b0}}};
	localparam logic [W-1:0] QNAN = {1'b0, {EW{1'b1}}, 1'b1, {(FRAC-1){1'b0}}};
	logic [W-2:0] mag, unit, discarded, midpoint, trunc_mag, round_mag;
	logic sign, nan, snan, increment, inexact, greater_half, tie, odd;
	int exponent, shift_bits;
	logic [EW-1:0] immediate_exp;
	logic [1:0] immediate_frac;
	logic [W-1:0] immediate_value;

	// FLI has a short table for exponents. Constants 8..22 pack the
	// leading fraction bits in index[1:0]; only those bits can be nonzero.
	always_comb begin
		immediate_exp = EW'(BIAS);
		immediate_frac = '0;
		unique case (immediate_index)
			5'd1:  immediate_exp = EW'(1);
			5'd2:  immediate_exp = EW'(BIAS-16);
			5'd3:  immediate_exp = EW'(BIAS-15);
			5'd4:  immediate_exp = EW'(BIAS-8);
			5'd5:  immediate_exp = EW'(BIAS-7);
			5'd6:  immediate_exp = EW'(BIAS-4);
			5'd7:  immediate_exp = EW'(BIAS-3);
			5'd23: immediate_exp = EW'(BIAS+2);
			5'd24: immediate_exp = EW'(BIAS+3);
			5'd25: immediate_exp = EW'(BIAS+4);
			5'd26: immediate_exp = EW'(BIAS+7);
			5'd27: immediate_exp = EW'(BIAS+8);
			5'd28: immediate_exp = EW'(BIAS+15);
			5'd29: immediate_exp = EW'(BIAS+16);
			5'd30: immediate_exp = '1;
			5'd31: begin
				immediate_exp = '1;
				immediate_frac = 2'b10;
			end
			default: if (immediate_index >= 5'd8 && immediate_index <= 5'd22) begin
				immediate_exp = EW'(BIAS-4 + int'(immediate_index[4:2]));
				immediate_frac = immediate_index[1:0];
			end
		endcase
	end
	assign immediate_value = {immediate_index == 5'd0, immediate_exp, immediate_frac, {(FRAC-2){1'b0}}};

	assign sign = a[W-1];
	assign mag = a[W-2:0];
	assign exponent = int'(a[W-2:FRAC]) - BIAS;
	assign nan = (&a[W-2:FRAC]) && (|a[FRAC-1:0]);
	assign snan = nan && !a[FRAC-1];
	always_comb begin
		shift_bits = 0;
		unit = '0;
		discarded = '0;
		midpoint = '0;
		trunc_mag = mag;
		inexact = 1'b0;
		greater_half = 1'b0;
		tie = 1'b0;
		odd = 1'b0;
		if (exponent < 0) begin
			// A magnitude below one rounds to either zero or one.
			unit = ONE;
			trunc_mag = '0;
			inexact = |mag;
			greater_half = mag > HALF;
			tie = mag == HALF;
		end else if (exponent < FRAC) begin
			// Larger exponents (and infinity/NaN) have no finite fractional part.
			shift_bits = FRAC - exponent;
			unit = (W-1)'(1) << shift_bits;
			discarded = mag & (unit - (W-1)'(1));
			midpoint = unit >> 1;
			trunc_mag = mag & ~(unit - (W-1)'(1));
			inexact = |discarded;
			greater_half = discarded > midpoint;
			tie = discarded == midpoint;
			odd = exponent == 0 || (|(trunc_mag & unit)); // implicit one at exponent 0
		end
		unique case (rm)
			3'd0: increment = greater_half || (tie && odd); // nearest, ties to even
			3'd2: increment = sign && inexact;             // toward -infinity
			3'd3: increment = !sign && inexact;            // toward +infinity
			3'd4: increment = greater_half || tie;          // nearest, ties away
			default: increment = 1'b0;                     // toward zero
		endcase
		round_mag = trunc_mag + (increment ? unit : '0);
	end
	assign result = immediate ? immediate_value : nan ? QNAN : {sign, round_mag};
	assign flags = immediate ? '0 : {snan, 3'b0, exact && inexact};
endmodule
