import eei::*;
import corectrl::*;

// One ALU element per cycle, or one outstanding LSU element at a time.
// The in-order MEM stage holds the instruction and configuration stable
// through done/accept, and defers interrupts after launch.
module vector_intunit (
	input logic clk,
	input logic rst,
	input logic valid,
	input logic accept,
	input VecIntOp op,
	input Inst bits,
	input UIntX scalar,
	input UIntX vtype,
	input logic [7:0] vl,
	input logic [6:0] vstart,
	input logic [1:0] vxrm,
	output logic sat_acc,
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
	output logic fp_single, fp_cvt_half,
	output UInt64 fp_lhs, fp_rhs, fp_old_dest, fp_accumulator,
	input UInt64 fp_scalar, fp_result,
	input logic [4:0] fp_lane_flags,
	output logic [4:0] fp_flags_acc,
	output logic fp_iter_req, fp_iter_consume,
	input logic fp_iter_done,
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
	input UIntX stride,
	output logic element_request,
	output logic element_start,
	output logic [6:0] element_index,
	output Addr element_addr,
	output logic [1:0] element_width,
	output UIntX element_wdata,
	input UIntX element_rdata,
	input logic element_complete,
	input logic element_trim,
	output logic trim_pending,
`endif
	output logic illegal,
	output logic done,
	output UIntX scalar_result
);
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
	typedef enum logic [2:0] {Idle, Run, MemSeek, MemIssue, MemWait, DivWait, MulWait, Done} State;
`else
	typedef enum logic [2:0] {Idle, Run, DivWait, MulWait, Done} State;
`endif
	State state;
	logic [VECTOR_VLEN-1:0] vregs [32];
	logic [6:0] element;
	wire [4:0] vd  = bits[11:7];
	wire [4:0] vs1 = bits[19:15];
	wire [4:0] vs2 = bits[24:20];
	wire memory_op = vector_is_memory(op);
	wire divrem = op == VINT_DIVREM;
	wire fx_mul = op == VINT_FX_MUL;
	wire multiply = op == VINT_MUL || op == VINT_MAC || op == VINT_WMUL || op == VINT_WMAC || fx_mul;
	wire fx_add = op == VINT_FX_ADD;
	wire fx_avg = op == VINT_FX_AVG;
	wire fx_clip = op == VINT_FX_CLIP;
	wire fx_shift = op == VINT_FX_SHIFT;
	wire narrow_shift = op == VINT_NSHIFT;
	wire wide_sum = op == VINT_WADDSUB;
	wire extend_int = op == VINT_EXTEND;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
	wire fp_cvt = op == VINT_FP_CVT;
	wire fp_wide_arith = op == VINT_FP_WIDE;
	wire fp_iter = op == VINT_FP_ITER;
	wire fp_cmp = op == VINT_FP_CMP;
	wire fp_reduce = op == VINT_FP_REDUCE;
	wire fp_perm = op == VINT_FP_PERM;
	wire fp_scalar_move = op == VINT_FP_SCALAR;
	wire fp_extract = fp_scalar_move && !bits[14];
	wire fp_insert = fp_scalar_move && bits[14];
	wire fp_red_wide = fp_reduce && bits[31:30] == 2'b11;
	wire vec_fp = op == VINT_FP || fp_cvt || fp_iter || fp_cmp || fp_reduce || fp_perm || fp_scalar_move || fp_wide_arith || op == VINT_FP_ESTIMATE;
	wire fp_vector_rhs = !fp_cvt && !fp_scalar_move && bits[14:12] == 3'b001 && bits[31:26] != 6'h13;
	wire fp_widen = fp_wide_arith || (fp_cvt && vs1[4:3] == 2'b01);
	wire fp_narrow = fp_cvt && vs1[4:3] == 2'b10;
	wire fp_cvt_uses_half = vs1 inside {5'h0c, 5'h14};
	wire fp_cvt_short_int = vs1 inside {5'h0a, 5'h0b, 5'h10, 5'h11, 5'h16, 5'h17};
	wire bad_fp_width = fp_cvt ? (sew == 2'd0 ||
		(sew == 2'd1 && !fp_cvt_uses_half && !fp_cvt_short_int) ||
		(sew == 2'd3 && (fp_widen || fp_narrow))) : vec_fp && sew < 2'd2;
`else
	wire fp_cvt = 1'b0;
	wire fp_wide_arith = 1'b0;
	wire vec_fp = 1'b0;
	wire fp_vector_rhs = 1'b0;
	wire fp_widen = 1'b0;
	wire fp_narrow = 1'b0;
	wire fp_iter = 1'b0;
	wire fp_cmp = 1'b0;
	wire fp_reduce = 1'b0;
	wire fp_perm = 1'b0;
	wire fp_scalar_move = 1'b0;
	wire fp_red_wide = 1'b0;
	wire bad_fp_width = 1'b0;
`endif
	// A .w source already has double-width elements.
	wire wide_vs2 = (wide_sum && bits[28]) ||
		(fp_wide_arith && (bits[31:26] inside {6'h34, 6'h36}));
	wire reduction = op == VINT_REDUCE || op == VINT_WREDUCE || fp_reduce;
	wire red_widen = op == VINT_WREDUCE || fp_red_wide;
	wire opm_rhs = divrem || (multiply && !fx_mul) || fx_avg || wide_sum;
	wire vv = !memory_op && !reduction &&
		(vec_fp ? fp_vector_rhs : opm_rhs ? bits[14:12] == 3'b010 : bits[14:12] == 3'b000);
	wire gather16 = op == VINT_GATHER16;
	wire gather = op == VINT_GATHER || gather16;
	wire vi = !memory_op && bits[14:12] == 3'b011;
	wire scalar_move = op == VINT_EXTRACT || op == VINT_INSERT || fp_scalar_move;
	wire whole_copy = op == VINT_WHOLE_COPY;
	wire [1:0] copy_log_regs = vs1[2] ? 2'd3 : vs1[1] ? 2'd2 : vs1[0] ? 2'd1 : 2'd0;
	wire [4:0] copy_group_mask = vs1; // The decoded immediate is NREG-1.
	wire compress = op == VINT_COMPRESS;
	wire iota = op == VINT_IOTA;
	wire fp_merge_move = fp_perm && bits[31:26] == 6'h17;
	wire merge = op == VINT_MERGE || (fp_merge_move && !bits[25]);
	wire slide_one = op == VINT_SLIDE1 || (fp_perm && !fp_merge_move);
	wire slide_one_up = slide_one && !bits[26];
	logic [6:0] select_count;
	wire mask_cmp = op == VINT_MASK_CMP;
	wire mask_logic = op == VINT_MASK_LOGIC;
	wire mask_scan = op == VINT_MASK_FIRST || op == VINT_MASK_COUNT;
	wire carry_op = op == VINT_CARRY;
	wire carry_mask = carry_op && bits[26];
	wire carry_sub = carry_op && bits[27];
	wire mask_prefix = op == VINT_MASK_PREFIX;
	logic prefix_seen;
	wire mask_write = mask_cmp || mask_logic || fp_cmp || carry_mask || mask_prefix;
	wire use_vs2 = !memory_op && !mask_scan && !mask_logic && !iota && !mask_prefix &&
		op != VINT_MOV && op != VINT_INDEX && op != VINT_INSERT;
	logic [7:0] mask_scan_result; // 128 is both max count and the not-found sentinel.

`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
	wire strided_mem = vector_is_strided(op, bits);
	wire indexed_mem = vector_is_indexed(op, bits);
	wire unit_stride_mem = memory_op && bits[27:26] == 0;
	wire whole_mem = unit_stride_mem && bits[24:20] == 5'h08;
	wire mask_mem = unit_stride_mem && bits[24:20] == 5'h0b;
	wire segment_mem = memory_op && !whole_mem && bits[31:29] != 0;
	wire [3:0] fields = segment_mem ? {1'b0, bits[31:29]} + 4'd1 : 4'd1;
	logic [2:0] field;
	wire last_field = {1'b0, field} + 4'd1 == fields;
	wire linear_mem = strided_mem || (segment_mem && !indexed_mem);
	Addr linear_addr;
	wire Addr linear_step = strided_mem ? Addr'(stride) : (Addr'(fields) << sew);
	wire Addr next_linear_addr = linear_addr + linear_step;
	wire [1:0] whole_log_regs = bits[31] ? 2'd3 : bits[30] ? 2'd2 : bits[29] ? 2'd1 : 2'd0;
	wire [1:0] eew = bits[13:12];
	wire [1:0] sew = memory_op && !indexed_mem ? eew : vtype[4:3];
	// For indexed operations the encoding describes the index group, not
	// the data group. Only the former uses the EEW/SEW EMUL adjustment.
	wire signed [3:0] log_lmul = 4'($signed(vtype[2:0]));
	wire signed [3:0] log_scaled_emul =
		log_lmul + $signed({2'b00, eew}) - $signed({2'b00, vtype[4:3]});
	wire signed [3:0] log_emul =
		whole_mem ? $signed({2'b00, whole_log_regs}) : mask_mem ? 4'sd0 :
		(memory_op && !indexed_mem) ? log_scaled_emul : log_lmul;
	wire bad_emul = memory_op && (log_emul < -3 || log_emul > 3 ||
		(indexed_mem && (log_scaled_emul < -3 || log_scaled_emul > 3)));
	wire [4:0] index_size = log_scaled_emul < 0 ? 5'd1 : 5'd1 << log_scaled_emul[1:0];
	wire [4:0] index_mask = index_size - 5'd1;
	wire [7:0] ldst_vl =
		whole_mem ? ((8'(VECTOR_VLEN/8) << whole_log_regs) >> eew) :
		mask_mem  ? (8'(vl[7:3]) + 8'(|vl[2:0])) : vl;
`else
	wire [1:0] sew = vtype[4:3];
	wire whole_mem = 1'b0;
	wire bad_emul = 1'b0;
	wire [7:0] ldst_vl = vl;
`endif
	// Whole copies use SEW for vstart but ignore LMUL and vl.
	wire [7:0] copy_elements_per_reg = 8'(VECTOR_VLEN/8) >> sew;
	wire [7:0] effective_vl = whole_copy ? (copy_elements_per_reg << copy_log_regs) : ldst_vl;
	wire [7:0] next_copy_element = ({1'b0, element} | (copy_elements_per_reg - 8'd1)) + 8'd1;
	wire widen = op == VINT_WSLL || op == VINT_WMUL || op == VINT_WMAC || fp_widen || wide_sum;
	wire [1:0] dest_sew = sew + 2'(widen);
	// Integer LMUL requires aligned groups. Fractional LMUL names one
	// register and confines active elements to its low fraction.
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
	wire fractional = log_emul < 0;
	wire [4:0] group_size = fractional ? 5'd1 : (5'd1 << log_emul[1:0]);
`else
	wire fractional = vtype[2];
	wire [4:0] group_size = fractional ? 5'd1 : (5'd1 << vtype[1:0]);
`endif
	wire [4:0] group_mask = group_size - 5'd1;
	wire [4:0] dest_size = (widen && !fractional) ? (group_size << 1) : group_size;
	wire [4:0] dest_mask = dest_size - 5'd1;
	wire [4:0] narrow_src_mask = (fractional ? 5'd1 : (group_size << 1)) - 5'd1;
	wire narrow = fp_narrow || fx_clip || narrow_shift;
	wire bad_narrow = narrow && (sew == 2'd3 || group_size == 5'd8 ||
		((vd & ~narrow_src_mask) == vs2 && vd != vs2) || (vv && (vs1 & ~narrow_src_mask) == vs2));

	// For vf2/vf4/vf8 the destination follows vtype, while vs2 has
	// both a smaller element width and a correspondingly smaller EMUL.
	wire [1:0] ext_log_ratio = 2'd0 - vs1[2:1]; // selectors 6/7, 4/5, 2/3
	wire signed [3:0] ext_log_emul = 4'($signed(vtype[2:0])) - $signed({2'b00, ext_log_ratio});
	wire [4:0] ext_src_size = ext_log_emul < 0 ? 5'd1 : (5'd1 << ext_log_emul[1:0]);
	wire [4:0] vs2_group_mask = extend_int ? ext_src_size - 5'd1 :
		(narrow || wide_vs2) ? narrow_src_mask : group_mask;
	wire bad_ext = extend_int && (sew < ext_log_ratio || ext_log_emul < -3 ||
		((vs2 & ~group_mask) == vd &&
			(ext_log_emul < 0 || 6'(vs2) + 6'(ext_src_size) != 6'(vd) + 6'(group_size))));
	// A .w form may alias its wide input as the destination, but its
	// two source operands must not read the same register at different EEWs.
	wire bad_wide_sources = wide_vs2 && vv && (vs1 & ~dest_mask) == vs2;

`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
	wire [1:0] group_shift = fractional ? 2'd0 : log_emul[1:0];
	wire [6:0] data_end = 7'(vd) + (7'(fields) << group_shift);
	wire [5:0] index_end = 6'(vs2) + 6'(index_size);
	wire index_data_overlap = 6'(vd) < index_end && 7'(vs2) < data_end;
	// An indexed segment load must not overwrite any of its offsets.
	// A single-field load may overlap equal EEWs, the low part when
	// narrowing or the high part of a widening group as specified.
	wire bad_index_overlap = index_data_overlap &&
		((segment_mem && op == VINT_LOAD) || (eew != sew &&
			(op == VINT_STORE || (sew < eew ? vd != vs2 :
				(log_scaled_emul < 0 || vs2 != vd + group_size - index_size)))));
	wire bad_index = indexed_mem && (((vs2 & index_mask) != 0) || bad_index_overlap ||
		(!bits[25] && (vs2 == 0 || (op == VINT_STORE && vd == 0))));
	// Fractional EMUL always fits eight fields, but still takes one
	// physical register per field. Also reject past-v31 group ranges.
	wire bad_segment = segment_mem &&
		((log_emul >= 0 && fields > (4'd8 >> group_shift)) || data_end > 7'd32);
	wire [4:0] field_reg = 5'(field) << group_shift;
`else
	wire bad_index = 1'b0;
	wire bad_segment = 1'b0;
	wire [4:0] field_reg = '0;
`endif

	// A narrower, integer-EMUL source may overlap only the high part
	// of a widening destination. Forward iteration consumes that source
	// before overwriting it, including when resumed with nonzero vstart.
	function automatic logic bad_widen_overlap(input logic [4:0] src);
		return ((src & ~dest_mask) == vd) &&
			(fractional || src != vd + group_size);
	endfunction

	function automatic logic overlaps_high_source(input logic [4:0] src);
		return (vd & ~group_mask) == src && vd != src;
	endfunction

	// ei16 indices use a separate EEW/EMUL, including on fractional LMUL.
	wire signed [3:0] gather_index_emul =
		4'($signed(vtype[2:0])) + 4'sd1 - $signed({2'b00, sew});
	wire [4:0] gather_index_regs = !gather16 ? group_size : gather_index_emul < 0 ?
		5'd1 : 5'd1 << gather_index_emul[1:0];
	wire [4:0] gather_index_mask = gather_index_regs - 5'd1;
	wire [5:0] gather_index_end = 6'(vs1) + 6'(gather_index_regs);
	wire gather_hits_index_dest = 6'(vd) < gather_index_end && 6'(vs1) < 6'(vd) + 6'(group_size);
	wire gather_hits_index_data = 6'(vs2) < gather_index_end && 6'(vs1) < 6'(vs2) + 6'(group_size);
	wire bad_gather = gather && (vd == vs2 || (vv && gather_hits_index_dest) ||
		(!bits[25] && (vs2 == 0 || (vv && vs1 == 0))) ||
		(gather16 && (gather_index_emul < -3 || gather_index_emul > 3 ||
			(vs1 & gather_index_mask) != 0 || (sew != 2'd1 && gather_hits_index_data))));

	wire bad_compress = compress && (vd == vs2 ||
		(vs1 & ~group_mask) == vd || (vs1 & ~group_mask) == vs2);
	wire bad_iota = iota && (vs2 & ~group_mask) == vd;

	assign illegal = (vtype[XLEN-1] && !whole_mem) ||
		bad_emul || bad_index || bad_segment || bad_gather ||
		(whole_copy && ((vd | vs2) & copy_group_mask) != 0) ||
		(!scalar_move && !whole_copy && ((!mask_write && !mask_scan && !reduction && (vd & dest_mask) != 0) ||
			(use_vs2 && ((vs2 & vs2_group_mask) != 0)) ||
			(vv && !gather16 && ((vs1 & group_mask) != 0)))) ||
		(widen && (sew == 2'd3 || group_size == 5'd8 || (!wide_vs2 && bad_widen_overlap(vs2)) ||
			(vv && bad_widen_overlap(vs1)))) ||
		bad_ext || bad_wide_sources ||
		((mask_scan || mask_prefix || reduction || compress || iota) && vstart != 0) ||
		(mask_prefix && (vd == vs2 || (!bits[25] && vd == 0))) ||
		bad_compress || bad_iota || (red_widen && sew == 2'd3) ||
		bad_narrow || bad_fp_width ||
		((fp_cvt || fx_add || fx_avg || fx_mul || fx_clip || fx_shift || narrow_shift || wide_sum || extend_int) &&
			!bits[25] && (vs2 == 0 || (vv && vs1 == 0))) ||
		(fp_red_wide && ((vs1 & ~group_mask) == vs2)) ||
		(reduction && !bits[25] && (vs1 == 0 || vs2 == 0)) ||
		((mask_cmp || fp_cmp || carry_mask) && (overlaps_high_source(vs2) || (vv && overlaps_high_source(vs1)) ||
			(!bits[25] && (vs2 == 0 || (vv && vs1 == 0))))) ||
		((op == VINT_SLIDEUP || slide_one_up) && vd == vs2) ||
		((merge || ((slide_one || carry_op) && !bits[25])) && (vs2 == 0 || (vv && vs1 == 0))) ||
		(!bits[25] && vd == 0 && !mask_write && !mask_scan && !reduction
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
			&& op != VINT_STORE // A store can use v0 as both data and mask.
`endif
		);

	function automatic UIntX element_mask(input logic [1:0] width);
		case (width)
			2'd0: return 64'hff;
			2'd1: return 64'hffff;
			2'd2: return 64'hffff_ffff;
			default: return '1;
		endcase
	endfunction

	function automatic UIntX sign_extend_element(input UIntX data, input logic [1:0] width);
		case (width)
			2'd0: return UIntX'($signed(data[7:0]));
			2'd1: return UIntX'($signed(data[15:0]));
			2'd2: return UIntX'($signed(data[31:0]));
			default: return data;
		endcase
	endfunction

	wire [4:0] register_offset = 5'(element >> (3'd4 - {1'b0, sew}));
	wire [3:0] byte_offset = element[3:0] << sew;
	wire [6:0] bit_offset = {byte_offset, 3'b0};
	wire [6:0] dest_element = compress ? select_count : element;
	wire [4:0] dest_register_offset = 5'(dest_element >> (3'd4 - {1'b0, dest_sew}));
	wire [3:0] dest_byte_offset = dest_element[3:0] << dest_sew;
	wire [6:0] dest_bit_offset = {dest_byte_offset, 3'b0};
	wire UIntX mask = element_mask(sew);
	wire UIntX dest_elem_mask = element_mask(dest_sew);
	// Slide-down can read a tail element within VLMAX. Check the full
	// scalar index before truncating or adding it to the element index.
	wire [7:0] vlmax = vector_vlmax(vtype);
	wire UIntX slide_offset = vi ? UIntX'(vs1) : scalar;
	wire [7:0] slide_index = {1'b0, element} + 8'(slide_offset);
	wire slide_in_range = slide_offset < UIntX'(vlmax) && slide_index < vlmax;
	wire UIntX gather_index = vv ? rhs : slide_offset;
	wire [6:0] source_element = gather ? gather_index[6:0] :
		slide_one ? (slide_one_up ? element - 7'd1 : element + 7'd1) :
		op == VINT_SLIDEDOWN ? slide_index[6:0] :
		op == VINT_SLIDEUP ? element - 7'(slide_offset) : element;
	wire [1:0] source_sew = extend_int ? sew - ext_log_ratio : sew + 2'(narrow || wide_vs2);
	wire [4:0] source_register_offset = 5'(source_element >> (3'd4 - {1'b0, source_sew}));
	wire [3:0] source_byte_offset = source_element[3:0] << source_sew;
	wire [VECTOR_VLEN-1:0] source_vector_word = vregs[vs2 + source_register_offset];
	wire UIntX lhs = UIntX'(source_vector_word >> {source_byte_offset, 3'b0}) & element_mask(source_sew);
	// Share the existing second operand port with the EI16 index read.
	wire [4:0] rhs_register_offset = gather16 ? 5'(element[6:3]) : register_offset;
	wire [6:0] rhs_bit_offset = gather16 ? {element[2:0], 4'b0} : bit_offset;
	wire UIntX rhs = (vv ? UIntX'(vregs[vs1 + rhs_register_offset] >> rhs_bit_offset) :
		(vi ? UIntX'($signed(vs1)) : scalar)) & (gather16 ? 64'hffff : mask);
	wire signed [XLEN-1:0] signed_lhs = $signed(sign_extend_element(lhs, source_sew));
	wire signed [XLEN-1:0] signed_rhs = $signed(sign_extend_element(rhs, sew));
	wire [6:0] elem_bits = 7'd8 << sew;
	wire [5:0] shift_mask = (6'd8 << dest_sew) - 6'd1;
	// VI shift counts are zero-extended unlike ordinary signed immediates.
	wire [5:0] shift_amount = (vi ? {(op == VINT_ROR && bits[26]), vs1} : rhs[5:0]) & shift_mask;
	wire [6:0] opposite_shift = elem_bits - {1'b0, shift_amount};

	// Share the adder for plain, widened and carry/borrow arithmetic.
	// In subtraction, a missing carry-out from the XLEN complement
	// addition means a borrow, also when SEW is narrower than XLEN.
	wire add_signed = wide_sum && bits[26];
	wire add_sub = op == VINT_SUB || (wide_sum && bits[27]) || carry_sub;
	wire carry_in = carry_op && !bits[25] && select_mask;
	wire UIntX add_lhs = add_signed ? UIntX'(signed_lhs) : lhs;
	wire UIntX add_rhs = add_signed ? UIntX'(signed_rhs) : rhs;
	wire [XLEN:0] add_full = {1'b0, add_lhs} + {1'b0, (add_sub ? ~add_rhs : add_rhs)} +
		{ {XLEN{1'b0}}, (add_sub ^ carry_in) };
	wire UIntX add_result = UIntX'(add_full);
	wire carry_out = carry_sub ? !add_full[XLEN] : add_full[elem_bits];

	// Put the discarded bits at the top so the guard and sticky tests use
	// a single window, including when some of the discarded bits are zero.
	function automatic logic round_increment(input UIntX value, input logic [5:0] drop,
			input logic kept_lsb, input logic [1:0] rounding);
		UIntX window;
		window = value << (6'd0 - drop);
		if (drop == 0) return 1'b0;
		case (rounding)
			2'd0: return window[63];                                 // rnu
			2'd1: return window[63] && (kept_lsb || (|window[62:0])); // rne
			2'd2: return 1'b0;                                       // rdn
			2'd3: return !kept_lsb && (|window);                      // rod
		endcase
	endfunction

	wire fx_signed = bits[26];
	wire signed [64:0] fx_lhs = fx_signed ? 65'(signed_lhs) : $signed({1'b0, lhs});
	wire signed [64:0] fx_rhs = fx_signed ? 65'(signed_rhs) : $signed({1'b0, rhs});
	// Keep the extra bit for unsigned carry/borrow and signed extended sums.
	wire signed [64:0] fx_sum = bits[27] ? fx_lhs - fx_rhs : fx_lhs + fx_rhs;
	wire signed [64:0] avg_down = fx_signed ? (fx_sum >>> 1) : $signed({1'b0, fx_sum[64:1]});
	wire UIntX avg_result = UIntX'(avg_down) + UIntX'(round_increment(UIntX'(fx_sum), 6'd1, avg_down[0], vxrm));
	wire UIntX fx_min_bits = mask ^ (mask >> 1);
	wire UIntX fx_max_bits = fx_signed ? (mask >> 1) : mask;
	wire signed [64:0] fx_min = fx_signed ? 65'($signed(sign_extend_element(fx_min_bits, sew))) : 65'sd0;
	wire signed [64:0] fx_max = $signed({1'b0, fx_max_bits});
	wire sum_too_low = fx_signed ? fx_sum < fx_min : bits[27] && fx_sum[64];
	wire sum_too_high = fx_signed ? fx_sum > fx_max : !bits[27] && $unsigned(fx_sum) > {1'b0, mask};
	wire UIntX sat_sum = sum_too_low ? (fx_signed ? fx_min_bits : '0) :
		sum_too_high ? fx_max_bits : UIntX'(fx_sum);

	wire [5:0] fx_shift_mask = (6'd8 << source_sew) - 6'd1;
	wire [5:0] fx_shift_amount = (vi ? {1'b0, vs1} : rhs[5:0]) & fx_shift_mask;
	wire signed [64:0] shift_down = fx_signed ?
		(65'($signed(sign_extend_element(lhs, source_sew))) >>> fx_shift_amount) :
		$signed({1'b0, lhs >> fx_shift_amount});
	wire signed [64:0] rounded_shift = shift_down +
		$signed({64'b0, round_increment(lhs, fx_shift_amount, shift_down[0], vxrm)});
	wire clip_too_low = rounded_shift < fx_min;
	wire clip_too_high = rounded_shift > fx_max;
	wire UIntX clip_result = clip_too_low ? (fx_signed ? fx_min_bits : '0) :
		clip_too_high ? fx_max_bits : UIntX'(rounded_shift);
	wire sat_lane = (fx_add && (sum_too_low || sum_too_high)) ||
		(fx_clip && (clip_too_low || clip_too_high));

	function automatic UIntX bit_manip(input VecIntOp operation, input UIntX value, input logic [1:0] width);
		UIntX result;
		int num_bits, count;
		logic leading, trailing;
		num_bits = 8 << width;
		result = '0;
		count = 0;
		leading = 1'b1;
		trailing = 1'b1;
		for (int i = 0; i < 64; i++) begin
			if (i < num_bits) begin
				case (operation)
					VINT_BREV: result[i] = value[num_bits-1-i];
					VINT_BREV8: result[i] = value[i ^ 7];
					VINT_REV8: result[i] = value[num_bits-8-(i & ~7)+(i & 7)];
					VINT_CLZ: begin
						leading &= !value[num_bits-1-i];
						count += int'(leading);
					end
					VINT_CTZ: begin
						trailing &= !value[i];
						count += int'(trailing);
					end
					VINT_CPOP: count += int'(value[i]);
					default: ;
				endcase
			end
		end
		if (operation == VINT_CLZ || operation == VINT_CTZ || operation == VINT_CPOP)
			return UIntX'(count);
		return result;
	endfunction
	wire select_mask = vregs[0][element];
	wire inject_slide_scalar = slide_one_up ? element == 0 : last_element;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
	// Copy binary32 payloads without arithmetic; an invalid scalar NaN
	// box supplies the canonical NaN. No lane changes FP exception flags.
	wire UIntX fp_scalar_bits = (sew == 2'd2 && !(&fp_scalar[63:32])) ?
		UIntX'(32'h7fc0_0000) : fp_scalar;
`endif
	logic [XLEN-1:0] elem_result;
	always_comb begin
		case (op)
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
			VINT_FP, VINT_FP_CVT, VINT_FP_WIDE, VINT_FP_ESTIMATE: elem_result = fp_result;
			VINT_FP_PERM: elem_result = fp_merge_move ?
				((bits[25] || select_mask) ? fp_scalar_bits : lhs) :
				(inject_slide_scalar ? fp_scalar_bits : lhs);
`endif
			VINT_MOV: elem_result = rhs;
			VINT_MERGE: elem_result = select_mask ? rhs : lhs;
			VINT_SLIDE1: elem_result = inject_slide_scalar ? rhs : lhs;
			VINT_SLIDEUP, VINT_COMPRESS: elem_result = lhs;
			VINT_IOTA: elem_result = UIntX'(select_count);
			VINT_INDEX: elem_result = UIntX'(element);
			VINT_SLIDEDOWN: elem_result = slide_in_range ? lhs : '0;
			VINT_GATHER, VINT_GATHER16: elem_result = gather_index < UIntX'(vlmax) ? lhs : '0;
			VINT_ADD, VINT_SUB, VINT_WADDSUB, VINT_CARRY: elem_result = add_result;
			VINT_EXTEND: elem_result = vs1[0] ? UIntX'(signed_lhs) : lhs;
			VINT_FX_ADD: elem_result = sat_sum;
			VINT_FX_AVG: elem_result = avg_result;
			VINT_FX_SHIFT: elem_result = UIntX'(rounded_shift);
			VINT_NSHIFT: elem_result = UIntX'(shift_down);
			VINT_FX_CLIP: elem_result = clip_result;
			VINT_RSUB: elem_result = rhs - lhs;
			VINT_AND: elem_result = lhs & rhs;
			VINT_ANDN: elem_result = lhs & ~rhs;
			VINT_OR: elem_result = lhs | rhs;
			VINT_XOR: elem_result = lhs ^ rhs;
			VINT_MIN: elem_result = (signed_lhs < signed_rhs) ? lhs : rhs;
			VINT_MINU: elem_result = (lhs < rhs) ? lhs : rhs;
			VINT_MAX: elem_result = (signed_lhs > signed_rhs) ? lhs : rhs;
			VINT_MAXU: elem_result = (lhs > rhs) ? lhs : rhs;
			VINT_SLL, VINT_WSLL: elem_result = lhs << shift_amount;
			VINT_SRL: elem_result = lhs >> shift_amount;
			VINT_SRA: elem_result = UIntX'(signed_lhs >>> shift_amount);
			VINT_ROL: elem_result = (lhs << shift_amount) | (lhs >> opposite_shift);
			VINT_ROR: elem_result = (lhs >> shift_amount) | (lhs << opposite_shift);
			VINT_BREV, VINT_BREV8, VINT_REV8, VINT_CLZ, VINT_CTZ, VINT_CPOP:
				elem_result = bit_manip(op, lhs, sew);
			default: elem_result = '0;
		endcase
	end

	wire src_mask_left = vregs[vs2][element];
	wire src_mask_right = vregs[vs1][element];
	logic mask_result;
	always_comb begin
		// Packed masks may come from a comparison, an arithmetic carry,
		// a predicate operation, or a scan to the first true bit.
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		if (fp_cmp) mask_result = fp_result[0];
		else
`endif
		if (carry_mask) mask_result = carry_out;
		else if (mask_prefix) begin
			case (vs1[1:0])
				2'd1: mask_result = !prefix_seen && !src_mask_left; // vmsbf
				2'd2: mask_result = !prefix_seen && src_mask_left;  // vmsof
				default: mask_result = !prefix_seen;              // vmsif
			endcase
		end else if (mask_cmp) begin
			case (bits[28:26])
				3'd0: mask_result = lhs == rhs;
				3'd1: mask_result = lhs != rhs;
				3'd2: mask_result = lhs < rhs;
				3'd3: mask_result = signed_lhs < signed_rhs;
				3'd4: mask_result = lhs <= rhs;
				3'd5: mask_result = signed_lhs <= signed_rhs;
				3'd6: mask_result = lhs > rhs;
				3'd7: mask_result = signed_lhs > signed_rhs;
			endcase
		end else begin
			case (bits[28:26])
				3'd0: mask_result = src_mask_left & ~src_mask_right;
				3'd1: mask_result = src_mask_left & src_mask_right;
				3'd2: mask_result = src_mask_left | src_mask_right;
				3'd3: mask_result = src_mask_left ^ src_mask_right;
				3'd4: mask_result = src_mask_left | ~src_mask_right;
				3'd5: mask_result = ~(src_mask_left & src_mask_right);
				3'd6: mask_result = ~(src_mask_left | src_mask_right);
				3'd7: mask_result = ~(src_mask_left ^ src_mask_right);
			endcase
		end
	end

	wire [4:0] write_reg = vd + field_reg + dest_register_offset;
	wire [127:0] write_mask = 128'(dest_elem_mask) << dest_bit_offset;
	wire [127:0] write_bits = 128'(elem_result & dest_elem_mask) << dest_bit_offset;
	// Merge and carry/borrow use v0 as data, not as a lane enable.
	wire lane_enabled = compress ? src_mask_right : (merge || carry_op || bits[25] || select_mask);
	wire last_element = ({1'b0, element} + 8'd1) == effective_vl;
	// Use the existing iterative restoring divider once per active lane.
	// Signed magnitudes are formed after masking each operand to its SEW.
	wire div_signed = bits[26];
	wire div_remainder = bits[27];
	wire lhs_negative = div_signed && signed_lhs[XLEN-1];
	wire rhs_negative = div_signed && signed_rhs[XLEN-1];
	wire UIntX dividend = lhs_negative ? -UIntX'(signed_lhs) : lhs;
	wire UIntX divisor = rhs_negative ? -UIntX'(signed_rhs) : rhs;
	logic div_reply;
	UIntX div_quotient_bits, div_remainder_bits;
	divunit #(.WIDTH(XLEN)) lane_divider (
		.clk(clk), .rst(rst),
		.valid(valid && state == Run && divrem && lane_enabled),
		.dividend(dividend), .divisor(divisor), .rvalid(div_reply),
		.quotient(div_quotient_bits), .remainder(div_remainder_bits)
	);
	wire div_negate = div_remainder ? lhs_negative : (rhs != '0 && (lhs_negative != rhs_negative));
	wire UIntX div_magnitude = div_remainder ? div_remainder_bits : div_quotient_bits;
	wire UIntX div_result = div_negate ? -div_magnitude : div_magnitude;
	wire [127:0] div_bits = 128'(div_result & dest_elem_mask) << dest_bit_offset;

	// Retain the full product until selecting its low/high half or adding
	// the destination accumulator. This reuses the scalar iterative primitive.
	wire [5:0] funct6 = bits[31:26];
	wire mac_uses_dest_as_factor = op == VINT_MAC && (funct6 == 6'h29 || funct6 == 6'h2b);
	wire mac_neg_product = op == VINT_MAC && (funct6 == 6'h2b || funct6 == 6'h2f);
	wire mul_signed_lhs = fx_mul || (op == VINT_MUL && (funct6 == 6'h26 || funct6 == 6'h27)) ||
		(op == VINT_WMUL && (funct6 == 6'h3a || funct6 == 6'h3b)) ||
		(op == VINT_WMAC && (funct6 == 6'h3d || funct6 == 6'h3e));
	wire mul_signed_rhs = fx_mul || (op == VINT_MUL && funct6 == 6'h27) ||
		(op == VINT_WMUL && funct6 == 6'h3b) ||
		(op == VINT_WMAC && (funct6 == 6'h3d || funct6 == 6'h3f));
	wire mul_lhs_negative = mul_signed_lhs && signed_lhs[XLEN-1];
	wire mul_rhs_negative = mul_signed_rhs && signed_rhs[XLEN-1];
	wire [VECTOR_VLEN-1:0] dest_vector_word = vregs[write_reg];
	wire [VECTOR_VLEN-1:0] copy_mask = {VECTOR_VLEN{1'b1}} << dest_bit_offset;
	wire UIntX lane_old_dest = UIntX'(dest_vector_word >> dest_bit_offset) & dest_elem_mask;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
	assign fp_single = sew == 2'd2;
	assign fp_accumulator = fp_single && !fp_red_wide ? {32'hffff_ffff, red_acc[31:0]} : red_acc;
	assign fp_cvt_half = sew == 2'd1;
	assign fp_lhs = source_sew == 2'd1 ? {48'hffff_ffff_ffff, lhs[15:0]} :
		source_sew == 2'd2 ? {32'hffff_ffff, lhs[31:0]} : lhs;
	assign fp_rhs = fp_single ? {32'hffff_ffff, rhs[31:0]} : rhs;
	assign fp_old_dest = dest_sew == 2'd2 ? {32'hffff_ffff, lane_old_dest[31:0]} : lane_old_dest;
	// Retry if the shared iterative unit is still draining an older
	// canceled operation. It accepts only one outstanding request.
	assign fp_iter_req = valid && fp_iter && ((state == Run && lane_enabled) || state == DivWait);
	assign fp_iter_consume = valid && fp_iter && state == DivWait && fp_iter_done;

`endif

	wire UIntX mul_op1 = mac_uses_dest_as_factor ? lane_old_dest :
		(mul_lhs_negative ? -UIntX'(signed_lhs) : lhs);
	wire UIntX mul_op2 = mul_rhs_negative ? -UIntX'(signed_rhs) : rhs;
	logic mul_reply;
	logic [127:0] mul_magnitude;
	mulunit #(.WIDTH(XLEN)) lane_multiplier (
		.clk(clk), .rst(rst), .valid(valid && state == Run && multiply && lane_enabled),
		.op1(mul_op1), .op2(mul_op2), .rvalid(mul_reply), .result(mul_magnitude)
	);
	wire [127:0] mul_product = (mul_lhs_negative != mul_rhs_negative || mac_neg_product) ?
		-mul_magnitude : mul_magnitude;
	wire UIntX mul_addend = mac_uses_dest_as_factor ? lhs : lane_old_dest;
	// The only positive overflow is min * min. Preserve the full signed
	// product while extracting the integer part and deciding how to round.
	wire [5:0] frac_drop = 6'(elem_bits - 7'd1);
	wire UIntX frac_down = UIntX'($signed(mul_product) >>> frac_drop);
	wire frac_sat = lhs == fx_min_bits && rhs == fx_min_bits;
	wire UIntX frac_result = frac_sat ? (mask >> 1) :
		frac_down + UIntX'(round_increment(UIntX'(mul_product), frac_drop, frac_down[0], vxrm));
	wire UIntX mul_result = fx_mul ? frac_result :
		(op == VINT_MAC || op == VINT_WMAC) ? UIntX'(mul_product) + mul_addend :
		(op == VINT_MUL && funct6 != 6'h25 ? UIntX'(mul_product >> elem_bits) : UIntX'(mul_product));
	wire [127:0] mul_bits = 128'(mul_result & dest_elem_mask) << dest_bit_offset;

	// Keep reduction state private until retirement of the last lane:
	// vd and vs1 are scalar elements regardless of the source group's LMUL.
	wire [1:0] red_width = sew + 2'(red_widen);
	wire UIntX red_mask = element_mask(red_width);
	UIntX red_acc, red_next;
	wire signed [XLEN-1:0] red_signed_acc = $signed(sign_extend_element(red_acc, sew));
	always_comb begin
		red_next = red_acc;
		if (lane_enabled) begin
			// An ordered fold is also legal for the unordered FP sums.
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
			if (fp_reduce) red_next = fp_result;
			else
`endif
			if (red_widen)
				red_next = red_acc + (bits[26] ? UIntX'(signed_lhs) : lhs);
			else case (bits[28:26])
				3'd0: red_next = red_acc + lhs;
				3'd1: red_next = red_acc & lhs;
				3'd2: red_next = red_acc | lhs;
				3'd3: red_next = red_acc ^ lhs;
				3'd4: red_next = lhs < red_acc ? lhs : red_acc;
				3'd5: red_next = signed_lhs < red_signed_acc ? lhs : red_acc;
				3'd6: red_next = lhs > red_acc ? lhs : red_acc;
				3'd7: red_next = signed_lhs > red_signed_acc ? lhs : red_acc;
			endcase
		end
	end


`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
	assign element_request = state == MemIssue || state == MemWait;
	assign element_start = state == MemIssue;
	assign element_index = element;
	wire [4:0] index_reg = vs2 + 5'(element >> (3'd4 - {1'b0, eew}));
	wire [3:0] index_byte_offset = element[3:0] << eew;
	wire UIntX index_offset = UIntX'(vregs[index_reg] >> {index_byte_offset, 3'b0}) & element_mask(eew);
	assign element_width = sew;
	wire Addr segment_addr = linear_mem ? linear_addr :
		Addr'(scalar) + (indexed_mem ? Addr'(index_offset) : (Addr'(element) << eew));
	assign element_addr = segment_addr + (Addr'(field) << sew);
	assign element_wdata = UIntX'(vregs[vd + field_reg + register_offset] >> bit_offset) & mask;
	wire [127:0] load_bits = 128'(element_rdata & dest_elem_mask) << dest_bit_offset;
`endif
	assign done = state == Done;
	assign scalar_result =
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		fp_extract ? (fp_single ? {32'hffff_ffff, vregs[vs2][31:0]} : vregs[vs2][63:0]) :
`endif
		op == VINT_EXTRACT ? sign_extend_element(vregs[vs2][63:0], sew) :
		(mask_scan ? ((op == VINT_MASK_FIRST && mask_scan_result[7]) ? '1 : UIntX'(mask_scan_result)) : '0);

	always_ff @(posedge clk or negedge rst) begin
		if (!rst) begin
			state <= Idle;
			element <= '0;
			mask_scan_result <= '0;
			prefix_seen <= 1'b0;
			select_count <= '0;
			sat_acc <= 1'b0;
			red_acc <= '0;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
			fp_flags_acc <= '0;
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
			linear_addr <= '0;
			field <= '0;
			trim_pending <= 1'b0;
`endif
			for (int r = 0; r < 32; r++) vregs[r] <= '0;
		end else if (!valid) begin
			state <= Idle;
		end else begin
			case (state)
				Idle: begin
					element <= vstart;
					prefix_seen <= 1'b0;
					select_count <= '0;
					sat_acc <= 1'b0;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
					fp_flags_acc <= '0;
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
					trim_pending <= 1'b0;
					field <= '0;
`endif
					mask_scan_result <= op == VINT_MASK_FIRST ? 8'd128 : 8'd0;
					if (reduction) red_acc <= UIntX'(vregs[vs1][63:0]) & red_mask;
					if (op == VINT_INSERT && {1'b0, vstart} < vl)
						vregs[vd][63:0] <= (vregs[vd][63:0] & ~mask) | (scalar & mask);
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
					if (fp_insert && {1'b0, vstart} < vl)
						vregs[vd][63:0] <= (vregs[vd][63:0] & ~mask) | (fp_scalar_bits & mask);
`endif
					if (scalar_move || {1'b0, vstart} >= effective_vl) state <= Done;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
					else if (linear_mem) begin
						linear_addr <= Addr'(scalar);
						element <= '0;
						// Walk prestart addresses without issuing requests. The
						// same adder then serves the transfer, with no multiplier.
						state <= vstart == 0 ? Run : MemSeek;
					end
`endif
					else state <= Run;
				end
				Run: begin
					if (whole_copy) begin
						// Copy an entire physical register per cycle. In the
						// first register, preserve any elements before vstart.
						vregs[write_reg] <= (dest_vector_word & ~copy_mask) | (source_vector_word & copy_mask);
						if (next_copy_element >= effective_vl) state <= Done;
						else element <= next_copy_element[6:0];
					end else if ((divrem || fp_iter) && lane_enabled) state <= DivWait;
					else if (multiply && lane_enabled) state <= MulWait;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
					else if (memory_op && lane_enabled) state <= MemIssue;
`endif
					else if (reduction) begin
						red_acc <= red_next & red_mask;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
						if (fp_reduce && lane_enabled) fp_flags_acc <= fp_flags_acc | fp_lane_flags;
`endif
						if (last_element) begin
							vregs[vd][63:0] <= (vregs[vd][63:0] & ~red_mask) | (red_next & red_mask);
							state <= Done;
						end else element <= element + 7'd1;
					end else begin
						// Keeping old values is legal even under an agnostic policy.
						if (lane_enabled) begin
							if (sat_lane) sat_acc <= 1'b1;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
							if (vec_fp && !fp_perm) fp_flags_acc <= fp_flags_acc | fp_lane_flags;
`endif
							// Compress advances on each selected lane. Iota reports
							// the count before including the current active bit.
							if (compress || (iota && src_mask_left)) select_count <= select_count + 7'd1;
							if (mask_prefix && src_mask_left) prefix_seen <= 1'b1;
							if (mask_scan) begin
								if (src_mask_left) begin
									if (op == VINT_MASK_COUNT) mask_scan_result <= mask_scan_result + 8'd1;
									else if (mask_scan_result[7]) mask_scan_result <= {1'b0, element};
								end
							end else if (mask_write) vregs[vd][element] <= mask_result;
							else if (op != VINT_SLIDEUP || UIntX'(element) >= slide_offset)
								vregs[write_reg] <= (vregs[write_reg] & ~write_mask) | write_bits;
						end
						if (last_element) state <= Done;
						else element <= element + 7'd1;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
						if (linear_mem) linear_addr <= next_linear_addr;
`endif
					end
				end
				DivWait, MulWait: if ((state == DivWait && !fp_iter && div_reply) ||
						(state == MulWait && mul_reply)
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
						|| fp_iter_consume
`endif
					) begin
					if (state == MulWait && fx_mul && frac_sat) sat_acc <= 1'b1;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
					if (fp_iter) begin
						fp_flags_acc <= fp_flags_acc | fp_lane_flags;
						vregs[write_reg] <= (vregs[write_reg] & ~write_mask) |
							(128'(fp_result & dest_elem_mask) << dest_bit_offset);
					end else
`endif
						vregs[write_reg] <= (vregs[write_reg] & ~write_mask) | (state == MulWait ? mul_bits : div_bits);
					if (last_element) state <= Done;
					else begin
						element <= element + 7'd1;
						state <= Run;
					end
				end
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
				MemSeek: begin
					element <= element + 7'd1;
					linear_addr <= next_linear_addr;
					if (element + 7'd1 == vstart) state <= Run;
				end
				MemIssue: state <= MemWait;
				MemWait: if (element_complete) begin
					if (element_trim) begin
						// Keep the faulting index for the CSR update at retire.
						trim_pending <= 1'b1;
						state <= Done;
					end else begin
						if (op == VINT_LOAD)
							vregs[write_reg] <= (vregs[write_reg] & ~write_mask) | load_bits;
						if (!last_field) begin
							field <= field + 3'd1;
							state <= MemIssue;
						end else if (last_element) state <= Done;
						else begin
							field <= '0;
							element <= element + 7'd1;
							if (linear_mem) linear_addr <= next_linear_addr;
							state <= Run;
						end
					end
				end
`endif
				Done: if (accept) state <= Idle;
				default: state <= Idle;
			endcase
		end
	end
endmodule
