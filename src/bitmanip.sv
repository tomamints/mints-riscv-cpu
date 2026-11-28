`ifdef SVCPU_EXPERIMENTAL_BITMANIP
import eei::*;
import corectrl::*;

module bitmanip (
	input BitOp op,
	input logic word_op,
	input logic [1:0] address_shift,
	input UIntX a, b,
	output UIntX result
);
	logic [63:0] a_uw, count_bits, one_bit, rot_left, rot_right;
	logic [31:0] rot_left_w, rot_right_w;
	logic [5:0] shift, reverse_shift;
	logic [4:0] shift_w, reverse_shift_w;
	logic signed_less, unsigned_less;

	assign a_uw = {32'd0, a[31:0]};
	assign shift = b[5:0];
	assign shift_w = b[4:0];
	// Negation in the shift width gives -shift modulo 64 or 32, including 0.
	assign reverse_shift = -shift;
	assign reverse_shift_w = -shift_w;
	assign one_bit = 64'd1 << shift;
	assign rot_left = (a << shift) | (a >> reverse_shift);
	assign rot_right = (a >> shift) | (a << reverse_shift);
	assign rot_left_w = (a[31:0] << shift_w) | (a[31:0] >> reverse_shift_w);
	assign rot_right_w = (a[31:0] >> shift_w) | (a[31:0] << reverse_shift_w);
	assign count_bits = word_op ? a_uw : a;
	assign signed_less = $signed(a) < $signed(b);
	assign unsigned_less = a < b;

	function automatic logic [6:0] zero_count(
		input logic [63:0] value, input logic word, leading
	);
		logic [63:0] scanned;
		// Padded high bits never win the trailing-zero priority scan.
		for (int i = 0; i < 64; ++i)
			scanned[i] = leading ? value[63-i] : value[i];
		if (word && leading)
			return trailing_zeros(scanned >> 32, 7'd32);
		return trailing_zeros(scanned, word ? 7'd32 : 7'd64);
	endfunction

	function automatic logic [6:0] trailing_zeros(
		input logic [63:0] value, input logic [6:0] width
	);
		logic [6:0] count;
		count = width;
		for (int i = 63; i >= 0; --i)
			if (value[i]) count = 7'(i);
		return count;
	endfunction

	always_comb begin
		result = '0;
		unique case (op)
			BIT_SHADD: result = ((word_op ? a_uw : a) << address_shift) + b;
			BIT_ADD_UW: result = a_uw + b;
			BIT_SLLI_UW: result = a_uw << shift;
			BIT_ANDN: result = a & ~b;
			BIT_ORN: result = a | ~b;
			BIT_XNOR: result = ~(a ^ b);
			BIT_MIN: result = signed_less ? a : b;
			BIT_MINU: result = unsigned_less ? a : b;
			BIT_MAX: result = signed_less ? b : a;
			BIT_MAXU: result = unsigned_less ? b : a;
			BIT_CLZ: result = UIntX'(zero_count(count_bits, word_op, 1'b1));
			BIT_CTZ: result = UIntX'(zero_count(count_bits, word_op, 1'b0));
			BIT_CPOP: result = UIntX'($countones(count_bits));
			BIT_SEXT_B: result = {{56{a[7]}}, a[7:0]};
			BIT_SEXT_H: result = {{48{a[15]}}, a[15:0]};
			BIT_ZEXT_H: result = {48'd0, a[15:0]};
			BIT_ROL: result = word_op ? {{32{rot_left_w[31]}}, rot_left_w} : rot_left;
			BIT_ROR: result = word_op ? {{32{rot_right_w[31]}}, rot_right_w} : rot_right;
			BIT_ORC_B: for (int i = 0; i < 8; ++i)
				result[8*i +: 8] = {8{|a[8*i +: 8]}};
			BIT_REV8: for (int i = 0; i < 8; ++i)
				result[8*i +: 8] = a[8*(7-i) +: 8];
			BIT_BCLR: result = a & ~one_bit;
			BIT_BEXT: result = UIntX'(a[shift]);
			BIT_BINV: result = a ^ one_bit;
			BIT_BSET: result = a | one_bit;
			default: ;
		endcase
	end
endmodule
`endif
