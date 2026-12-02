import eei::*;

package corectrl;
	typedef enum logic [2:0] {CBO_NONE, CBO_ZERO, CBO_CLEAN, CBO_FLUSH, CBO_INVAL} CboOp;
	localparam logic [6:0] FUNCT7_CZERO = 7'b0000111;
	typedef enum logic [5:0]{
		INST_X = 6'b000000,
		INST_R = 6'b000001,
		INST_I = 6'b000010,
		INST_S = 6'b000100,
		INST_B = 6'b001000,
		INST_U = 6'b010000,
		INST_J = 6'b100000
	}InstType;

`ifdef SVCPU_EXPERIMENTAL_BITMANIP
	typedef enum logic [4:0] {
		BIT_NONE,
		BIT_SHADD, BIT_ADD_UW, BIT_SLLI_UW,
		BIT_ANDN, BIT_ORN, BIT_XNOR, BIT_MIN, BIT_MINU, BIT_MAX, BIT_MAXU,
		BIT_CLZ, BIT_CTZ, BIT_CPOP, BIT_SEXT_B, BIT_SEXT_H, BIT_ZEXT_H,
		BIT_ROL, BIT_ROR, BIT_ORC_B, BIT_REV8,
		BIT_BCLR, BIT_BEXT, BIT_BINV, BIT_BSET
	} BitOp;
`endif

`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
	localparam logic [6:0] OP_VECTOR   = 7'h57;

	localparam int VECTOR_VLEN = 128, VECTOR_ELEN = 64;

	function automatic logic [7:0] vector_vlmax(input UIntX vt);
		int lmul, sew, exponent;
		// LMUL is a signed log2. -4 is reserved. SEW=8<<vsew.
		lmul = int'($signed(vt[2:0]));
		sew = int'(vt[5:3]);
		exponent = ($clog2(VECTOR_VLEN)-3) + lmul - sew;
		if (vt[XLEN-1:8] != '0 || lmul == -4 || sew > ($clog2(VECTOR_ELEN)-3) ||
			(lmul < 0 && sew > ($clog2(VECTOR_ELEN)-3)+lmul)) return '0;
		return 8'(1 << exponent);
	endfunction
`endif

`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
	typedef enum logic [6:0] {
		VINT_NONE, VINT_MOV, VINT_EXTRACT, VINT_INSERT, VINT_INDEX,
		VINT_ADD, VINT_SUB, VINT_RSUB, VINT_AND, VINT_OR, VINT_XOR,
		VINT_MIN, VINT_MINU, VINT_MAX, VINT_MAXU,
		VINT_SLL, VINT_SRL, VINT_SRA, VINT_SLIDEDOWN,
		VINT_ANDN, VINT_BREV, VINT_BREV8, VINT_REV8, VINT_CLZ, VINT_CTZ, VINT_CPOP,
		VINT_ROL, VINT_ROR, VINT_WSLL, VINT_SLIDEUP,
		VINT_MASK_CMP, VINT_MASK_LOGIC, VINT_MASK_FIRST, VINT_MASK_COUNT, VINT_DIVREM,
		VINT_MUL, VINT_MAC, VINT_WMUL, VINT_WMAC, VINT_REDUCE, VINT_WREDUCE, VINT_GATHER, VINT_GATHER16,
		VINT_COMPRESS, VINT_IOTA,
		VINT_FX_ADD, VINT_FX_AVG, VINT_FX_MUL, VINT_FX_SHIFT, VINT_FX_CLIP, VINT_NSHIFT,
		VINT_WADDSUB, VINT_EXTEND, VINT_MERGE, VINT_SLIDE1,
		VINT_CARRY, VINT_MASK_PREFIX, VINT_WHOLE_COPY
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		, VINT_FP, VINT_FP_CVT, VINT_FP_ITER, VINT_FP_CMP, VINT_FP_REDUCE, VINT_FP_PERM, VINT_FP_SCALAR, VINT_FP_WIDE, VINT_FP_ESTIMATE
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
		, VINT_LOAD, VINT_STORE
`endif
	} VecIntOp;

	function automatic VecIntOp decode_vector_int(input Inst bits);
		logic vv, vx, vi;
		vv = bits[14:12] == 3'b000;
		vx = bits[14:12] == 3'b100;
		vi = bits[14:12] == 3'b011;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
		// Single-field and segment transfers, whole registers, and packed masks.
		if (!bits[28] &&
			(bits[6:0] == 7'h07 || bits[6:0] == 7'h27) &&
			(bits[14:12] == 3'b000 || (bits[14] && bits[13:12] != 0))) begin
			if (bits[27:26] != 0)
				return bits[6:0] == 7'h07 ? VINT_LOAD : VINT_STORE;
			if (bits[27:26] == 0) case (bits[24:20])
				5'h00:
					return bits[6:0] == 7'h07 ? VINT_LOAD : VINT_STORE;
				5'h10: if (bits[6:0] == 7'h07)
					return VINT_LOAD;
				5'h08: if (bits[25] &&
					(bits[31:29] == 0 || bits[31:29] == 1 ||
					 bits[31:29] == 3 || bits[31:29] == 7) &&
					(bits[6:0] == 7'h07 || bits[14:12] == 0))
					return bits[6:0] == 7'h07 ? VINT_LOAD : VINT_STORE;
				5'h0b: if (bits[25] && bits[31:29] == 0 && bits[14:12] == 0)
					return bits[6:0] == 7'h07 ? VINT_LOAD : VINT_STORE;
				default: ;
			endcase
		end
`endif
		if (bits[6:0] != OP_VECTOR) return VINT_NONE;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		if (bits[14:12] == 3'b001 || bits[14:12] == 3'b101) begin
			case (bits[31:26])
				6'h00, 6'h02, 6'h04, 6'h06, 6'h08, 6'h09, 6'h0a, 6'h24,
				6'h28, 6'h29, 6'h2a, 6'h2b, 6'h2c, 6'h2d, 6'h2e, 6'h2f:
					return VINT_FP;
				6'h0e, 6'h0f: if (bits[14:12] == 3'b101) return VINT_FP_PERM; // vfslide1
				6'h10: if (bits[25] && (bits[14] ? bits[24:20] == 0 : bits[19:15] == 0))
					return VINT_FP_SCALAR; // vfmv.s.f / vfmv.f.s
				6'h17: if (bits[14:12] == 3'b101 && (!bits[25] || bits[24:20] == 0))
					return VINT_FP_PERM; // vfmerge / vfmv.v.f
				6'h27: if (bits[14:12] == 3'b101) return VINT_FP; // vfrsub.vf
				6'h12: if (bits[14:12] == 3'b001) begin
					// VFUNARY0 valid suboperations. SEW is checked in the vector unit.
					case (bits[19:15])
						5'h00, 5'h01, 5'h02, 5'h03, 5'h06, 5'h07,
						5'h08, 5'h09, 5'h0a, 5'h0b, 5'h0c, 5'h0e, 5'h0f,
						5'h10, 5'h11, 5'h12, 5'h13, 5'h14, 5'h15, 5'h16, 5'h17: return VINT_FP_CVT;
						default: ;
					endcase
				end
				6'h18, 6'h19, 6'h1b, 6'h1c: return VINT_FP_CMP;
				6'h1d, 6'h1f: if (bits[14:12] == 3'b101) return VINT_FP_CMP;
				6'h01, 6'h03, 6'h05, 6'h07, 6'h31, 6'h33:
					if (bits[14:12] == 3'b001) return VINT_FP_REDUCE;
				6'h30, 6'h32, 6'h34, 6'h36, 6'h38, 6'h3c, 6'h3d, 6'h3e, 6'h3f:
					return VINT_FP_WIDE;
				6'h20: return VINT_FP_ITER; // vfdiv
				6'h21: if (bits[14:12] == 3'b101) return VINT_FP_ITER; // vfrdiv.vf
				6'h13: if (bits[14:12] == 3'b001) begin
					if (bits[19:15] == 5'd16) return VINT_FP;      // vfclass.v
					if (bits[19:15] == 5'd0) return VINT_FP_ITER;  // vfsqrt.v
					if (bits[19:15] inside {5'd4, 5'd5}) return VINT_FP_ESTIMATE; // vfrsqrt7/vfrec7
				end
				default: ;
			endcase
		end
`endif
		if (bits[14:12] == 3'b010 && bits[31:29] == 3'b000) return VINT_REDUCE;
		if (vv && (bits[31:26] == 6'h30 || bits[31:26] == 6'h31)) return VINT_WREDUCE;
		if (bits[14:12] == 3'b010 || bits[14:12] == 3'b110) begin
			case (bits[31:26])
				6'h08, 6'h09, 6'h0a, 6'h0b: return VINT_FX_AVG;
				6'h24, 6'h25, 6'h26, 6'h27: return VINT_MUL;
				6'h29, 6'h2b, 6'h2d, 6'h2f: return VINT_MAC;
				6'h30, 6'h31, 6'h32, 6'h33, 6'h34, 6'h35, 6'h36, 6'h37: return VINT_WADDSUB;
				6'h38, 6'h3a, 6'h3b: return VINT_WMUL;
				6'h3c, 6'h3d, 6'h3f: return VINT_WMAC;
				6'h3e: if (bits[14:12] == 3'b110) return VINT_WMAC;
				default: ;
			endcase
		end
		// vror.vi uses bit 26 as the high bit of its six-bit immediate.
		if (vi && bits[31:27] == 5'h0a) return VINT_ROR;
		case (bits[31:26])
			6'h00: if (vv || vx || vi) return VINT_ADD;
			6'h01: if (vv || vx) return VINT_ANDN;
			6'h02: if (vv || vx) return VINT_SUB;
			6'h03: if (vx || vi) return VINT_RSUB;
			6'h04: if (vv || vx) return VINT_MINU;
			6'h05: if (vv || vx) return VINT_MIN;
			6'h06: if (vv || vx) return VINT_MAXU;
			6'h07: if (vv || vx) return VINT_MAX;
			6'h09: if (vv || vx || vi) return VINT_AND;
			6'h0a: if (vv || vx || vi) return VINT_OR;
			6'h0b: if (vv || vx || vi) return VINT_XOR;
			6'h0c: if (vv || vx || vi) return VINT_GATHER;
			6'h0e: begin
				if (vx || vi) return VINT_SLIDEUP;
				if (vv) return VINT_GATHER16;
				if (bits[14:12] == 3'b110) return VINT_SLIDE1;
			end
			6'h0f: begin
				if (vx || vi) return VINT_SLIDEDOWN;
				if (bits[14:12] == 3'b110) return VINT_SLIDE1;
			end
			6'h10: begin
				if (!bits[25] && (vv || vx || vi)) return VINT_CARRY; // vadc
				if (bits[14:12] == 3'b010 && bits[19:15] == 5'd16)
					return VINT_MASK_COUNT;
				if (bits[14:12] == 3'b010 && bits[19:15] == 5'd17)
					return VINT_MASK_FIRST;
				if (bits[25] && bits[14:12] == 3'b010 && bits[19:15] == 0)
					return VINT_EXTRACT;
				if (bits[25] && bits[14:12] == 3'b110 && bits[24:20] == 0)
					return VINT_INSERT;
			end
			6'h11: if (vv || vx || vi) return VINT_CARRY; // vmadc
			6'h12: begin
				if (!bits[25] && (vv || vx)) return VINT_CARRY; // vsbc
				if (bits[14:12] == 3'b010) case (bits[19:15])
					5'h02, 5'h03, 5'h04, 5'h05, 5'h06, 5'h07: return VINT_EXTEND;
					5'h08: return VINT_BREV8;
					5'h09: return VINT_REV8;
					5'h0a: return VINT_BREV;
					5'h0c: return VINT_CLZ;
					5'h0d: return VINT_CTZ;
					5'h0e: return VINT_CPOP;
					default: ;
				endcase
			end
			6'h13: if (vv || vx) return VINT_CARRY; // vmsbc
			6'h14: begin
				if (vv || vx) return VINT_ROR;
				if (bits[14:12] == 3'b010 && bits[19:15] inside {5'd1, 5'd2, 5'd3})
					return VINT_MASK_PREFIX;
				if (bits[14:12] == 3'b010 && bits[19:15] == 5'd16)
					return VINT_IOTA;
				if (bits[14:12] == 3'b010 && bits[24:20] == 0 && bits[19:15] == 5'd17)
					return VINT_INDEX;
			end
			6'h15: if (vv || vx) return VINT_ROL;
			6'h17: begin
				if (bits[25]) begin
					if (bits[14:12] == 3'b010) return VINT_COMPRESS;
					if (bits[24:20] == 0 && (vv || vx || vi)) return VINT_MOV;
				end else if (vv || vx || vi) return VINT_MERGE;
			end
			6'h18, 6'h19, 6'h1a, 6'h1b, 6'h1c, 6'h1d, 6'h1e, 6'h1f: begin
				if (bits[14:12] == 3'b010 && bits[25]) return VINT_MASK_LOGIC;
				case (bits[28:26])
					3'd2, 3'd3: if (vv || vx) return VINT_MASK_CMP;
					3'd6, 3'd7: if (vx || vi) return VINT_MASK_CMP;
					default: if (vv || vx || vi) return VINT_MASK_CMP;
				endcase
			end
			6'h20, 6'h21, 6'h22, 6'h23: begin
				if (bits[14:12] == 3'b010 || bits[14:12] == 3'b110) return VINT_DIVREM;
				if (vv || vx || (vi && !bits[27])) return VINT_FX_ADD;
			end
			6'h25: if (vv || vx || vi) return VINT_SLL;
			6'h27: begin
				if (vv || vx) return VINT_FX_MUL;
				if (vi && bits[25] && bits[19:15] inside {5'd0, 5'd1, 5'd3, 5'd7})
					return VINT_WHOLE_COPY;
			end
			6'h28: if (vv || vx || vi) return VINT_SRL;
			6'h29: if (vv || vx || vi) return VINT_SRA;
			6'h2a, 6'h2b: if (vv || vx || vi) return VINT_FX_SHIFT;
			6'h2c, 6'h2d: if (vv || vx || vi) return VINT_NSHIFT;
			6'h2e, 6'h2f: if (vv || vx || vi) return VINT_FX_CLIP;
			6'h35: if (vv || vx || vi) return VINT_WSLL;
			default: ;
		endcase
		return VINT_NONE;
	endfunction

	function automatic logic vector_is_memory(input VecIntOp op);
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
		return op == VINT_LOAD || op == VINT_STORE;
`else
		return 1'b0;
`endif
	endfunction

`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
	function automatic logic vector_is_indexed(input VecIntOp op, input Inst bits);
		return vector_is_memory(op) && bits[26];
	endfunction

	function automatic logic vector_is_fof(input VecIntOp op, input Inst bits);
		return op == VINT_LOAD && bits[27:26] == 0 && bits[24:20] == 5'h10;
	endfunction
`endif

	function automatic logic vector_is_strided(input VecIntOp op, input Inst bits);
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
		return vector_is_memory(op) && bits[27:26] == 2'b10;
`else
		return 1'b0;
`endif
	endfunction

	function automatic logic vector_writes_gpr(input VecIntOp op);
		return op == VINT_EXTRACT || op == VINT_MASK_FIRST || op == VINT_MASK_COUNT;
	endfunction

	function automatic logic vector_reads_gpr(input VecIntOp op, input Inst bits);
		return vector_is_memory(op) || op == VINT_INSERT ||
			((op == VINT_DIVREM || op == VINT_MUL || op == VINT_MAC || op == VINT_WMUL ||
			  op == VINT_WMAC || op == VINT_FX_AVG || op == VINT_WADDSUB ||
			  op == VINT_SLIDE1) && bits[14:12] == 3'b110) ||
			(op != VINT_NONE && bits[14:12] == 3'b100);
	endfunction
`endif

`ifdef SVCPU_EXPERIMENTAL_FP_STATE
	localparam logic [6:0] OP_FP       = 7'h53;
	localparam logic [6:0] OP_LOAD_FP  = 7'h07;
	localparam logic [6:0] OP_STORE_FP = 7'h27;
	typedef enum logic [5:0] {
		FP_NONE, FP_FMV_W_X, FP_FMV_D_X, FP_FMV_X_W, FP_FMV_X_D,
		FP_FLW, FP_FLD, FP_FSW, FP_FSD
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
		, FP_FADD_S, FP_FADD_D, FP_FSUB_S, FP_FSUB_D
		, FP_FMUL_S, FP_FMUL_D
		, FP_FMADD_S, FP_FMADD_D, FP_FMSUB_S, FP_FMSUB_D
		, FP_FNMSUB_S, FP_FNMSUB_D, FP_FNMADD_S, FP_FNMADD_D
		, FP_FSGNJ_S, FP_FSGNJ_D, FP_FMINMAX_S, FP_FMINMAX_D
		, FP_FCMP_S, FP_FCMP_D, FP_FCLASS_S, FP_FCLASS_D
		, FP_FDIV_S, FP_FDIV_D, FP_FSQRT_S, FP_FSQRT_D
		, FP_FCVT_TO_INT_S, FP_FCVT_TO_INT_D, FP_FCVT_FROM_INT_S, FP_FCVT_FROM_INT_D
		, FP_FCVT_S_D, FP_FCVT_D_S
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
		, FP_FLH, FP_FSH, FP_FMV_H_X, FP_FMV_X_H
		, FP_FCVT_S_H, FP_FCVT_D_H, FP_FCVT_H_S, FP_FCVT_H_D
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFA
		, FP_FLI_S, FP_FLI_D, FP_FROUND_S, FP_FROUND_D, FP_FCVTMOD_W_D
`endif
	} FpOp;

`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
	localparam logic [6:0] OP_FMADD = 7'h43;
	localparam logic [6:0] OP_FMSUB = 7'h47;
	localparam logic [6:0] OP_FNMSUB = 7'h4b;
	localparam logic [6:0] OP_FNMADD = 7'h4f;

	function automatic logic fp_is_multiply(input FpOp op);
		return op inside {FP_FMUL_S, FP_FMUL_D};
	endfunction

	function automatic logic fp_is_fused(input FpOp op);
		return op inside {FP_FMADD_S, FP_FMADD_D, FP_FMSUB_S, FP_FMSUB_D,
			FP_FNMSUB_S, FP_FNMSUB_D, FP_FNMADD_S, FP_FNMADD_D};
	endfunction

	function automatic logic fp_is_sqrt(input FpOp op);
		return op inside {FP_FSQRT_S, FP_FSQRT_D};
	endfunction

	function automatic logic fp_is_iterative(input FpOp op);
		return (op inside {FP_FDIV_S, FP_FDIV_D}) || fp_is_sqrt(op);
	endfunction

	function automatic logic fp_is_to_int(input FpOp op);
		return (op inside {FP_FCVT_TO_INT_S, FP_FCVT_TO_INT_D})
`ifdef SVCPU_EXPERIMENTAL_ZFA
			|| op == FP_FCVTMOD_W_D
`endif
			;
	endfunction

	function automatic logic fp_is_from_int(input FpOp op);
		return op inside {FP_FCVT_FROM_INT_S, FP_FCVT_FROM_INT_D};
	endfunction

`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
	function automatic logic fp_cvt_from_half(input FpOp op);
		return op inside {FP_FCVT_S_H, FP_FCVT_D_H};
	endfunction

	function automatic logic fp_cvt_to_half(input FpOp op);
		return op inside {FP_FCVT_H_S, FP_FCVT_H_D};
	endfunction
`endif

	function automatic logic fp_is_convert(input FpOp op);
		return fp_is_to_int(op) || fp_is_from_int(op) || (op inside {FP_FCVT_S_D, FP_FCVT_D_S})
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
			|| fp_cvt_from_half(op) || fp_cvt_to_half(op)
`endif
			;
	endfunction

`ifdef SVCPU_EXPERIMENTAL_ZFA
	function automatic logic fp_is_round(input FpOp op);
		return op inside {FP_FROUND_S, FP_FROUND_D};
	endfunction

	function automatic logic fp_is_imm(input FpOp op);
		return op inside {FP_FLI_S, FP_FLI_D};
	endfunction
`endif

	function automatic logic fp_uses_rm(input FpOp op);
		return (op inside {FP_FADD_S, FP_FADD_D, FP_FSUB_S, FP_FSUB_D}) ||
			fp_is_multiply(op) || fp_is_fused(op) || fp_is_iterative(op) || fp_is_convert(op)
`ifdef SVCPU_EXPERIMENTAL_ZFA
			|| fp_is_round(op)
`endif
			;
	endfunction

	function automatic logic fp_is_single(input FpOp op);
		return op inside {FP_FADD_S, FP_FSUB_S, FP_FMUL_S, FP_FMADD_S,
			FP_FMSUB_S, FP_FNMSUB_S, FP_FNMADD_S, FP_FSGNJ_S,
			FP_FMINMAX_S, FP_FCMP_S, FP_FCLASS_S, FP_FDIV_S, FP_FSQRT_S,
			FP_FCVT_TO_INT_S, FP_FCVT_FROM_INT_S, FP_FCVT_S_D
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
			, FP_FCVT_S_H, FP_FCVT_H_S
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFA
			, FP_FLI_S, FP_FROUND_S
`endif
			};
	endfunction

	function automatic logic fp_is_sign(input FpOp op);
		return op inside {FP_FSGNJ_S, FP_FSGNJ_D};
	endfunction

	function automatic logic fp_is_minmax(input FpOp op);
		return op inside {FP_FMINMAX_S, FP_FMINMAX_D};
	endfunction

	function automatic logic fp_is_cmp(input FpOp op);
		return op inside {FP_FCMP_S, FP_FCMP_D};
	endfunction

	function automatic logic fp_is_class(input FpOp op);
		return op inside {FP_FCLASS_S, FP_FCLASS_D};
	endfunction

	function automatic logic fp_uses_fpu(input FpOp op);
		return fp_uses_rm(op) || fp_is_sign(op) || fp_is_minmax(op) ||
			fp_is_cmp(op) || fp_is_class(op)
`ifdef SVCPU_EXPERIMENTAL_ZFA
			|| fp_is_imm(op)
`endif
			;
	endfunction

	function automatic logic [1:0] fp_fma_signs(input FpOp op);
		// HardFloat op[1] negates the product, op[0] negates the addend.
		return {
			(op inside {FP_FNMSUB_S, FP_FNMSUB_D, FP_FNMADD_S, FP_FNMADD_D}),
			(op inside {FP_FMSUB_S, FP_FMSUB_D, FP_FNMADD_S, FP_FNMADD_D})
		};
	endfunction
`endif

	function automatic logic fp_is_load(input FpOp op);
		return op == FP_FLW || op == FP_FLD
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
			|| op == FP_FLH
`endif
			;
	endfunction

	function automatic logic fp_is_store(input FpOp op);
		return op == FP_FSW || op == FP_FSD
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
			|| op == FP_FSH
`endif
			;
	endfunction

	function automatic logic fp_writes_fpr(input FpOp op);
		return op == FP_FMV_W_X || op == FP_FMV_D_X || fp_is_load(op)
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
			|| op == FP_FMV_H_X
`endif
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
			|| (fp_uses_rm(op) && !fp_is_to_int(op)) || fp_is_sign(op) || fp_is_minmax(op)
`ifdef SVCPU_EXPERIMENTAL_ZFA
			|| fp_is_imm(op)
`endif
`endif
			;
	endfunction

	function automatic logic fp_moves_to_gpr(input FpOp op);
		return op == FP_FMV_X_W || op == FP_FMV_X_D
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
			|| op == FP_FMV_X_H
`endif
			;
	endfunction

	function automatic logic fp_writes_gpr(input FpOp op);
		return fp_moves_to_gpr(op)
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
			|| fp_is_cmp(op) || fp_is_class(op) || fp_is_to_int(op)
`endif
			;
	endfunction
`endif

`ifdef SVCPU_EXPERIMENTAL_H_VMEM
	typedef enum logic [1:0] { HMEM_NONE, HMEM_LOAD, HMEM_EXEC_LOAD, HMEM_STORE } HyperMemOp;

	function automatic HyperMemOp hyper_mem_decode(input Inst bits);
		if (bits[6:0] != OP_SYSTEM || bits[14:12] != 3'b100 || bits[31:28] != 4'b0110)
			return HMEM_NONE;
		if (bits[25])
			return bits[11:7] == 5'd0 ? HMEM_STORE : HMEM_NONE;
		case (bits[24:20])
			5'd0: return HMEM_LOAD;
			5'd1: return bits[27:26] != 2'd3 ? HMEM_LOAD : HMEM_NONE;
			5'd3: return (bits[27:26] == 2'd1 || bits[27:26] == 2'd2) ?
				HMEM_EXEC_LOAD : HMEM_NONE;
			default: return HMEM_NONE;
		endcase
	endfunction
`endif

	typedef struct packed{
		InstType itype; //命令の形式
		logic rwb_en;   //レジスタに書き込むかどうか
		logic is_lui;   //LUI命令である
		logic is_aluop; //ALUを利用するか
		logic is_muldiv;//M拡張命令
		logic is_op32;  //OP-32またはOP-IMM32-
		logic is_jump;  //ジャンプ命令である
		logic is_load;  //ロード命令である
		logic is_csr;   //CSR命令である
		logic is_amo;   //AMO instruction
		logic is_rvc;
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
		HyperMemOp hyper_mem;
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
		logic is_vset;
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
		VecIntOp vector_int_op;
`endif
`ifdef SVCPU_EXPERIMENTAL_BITMANIP
		BitOp bit_op;
`endif
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		FpOp fp_op;
`endif
		logic[2:0] funct3;  //命令のfunct3フィールド
		logic [6:0] funct7; //命令のfunct7フィールド
`ifdef SVCPU_EXPERIMENTAL_CMO
		CboOp cbo_op;
`endif
	}InstCtrl;

	function automatic logic inst_is_vset(input InstCtrl ctrl);
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
		return ctrl.is_vset;
`else
		return 1'b0;
`endif
	endfunction

	function automatic logic inst_is_vint(input InstCtrl ctrl);
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
		return ctrl.vector_int_op != VINT_NONE;
`else
		return 1'b0;
`endif
	endfunction

	function automatic CboOp inst_cbo(input InstCtrl ctrl);
`ifdef SVCPU_EXPERIMENTAL_CMO
		return ctrl.cbo_op;
`else
		return CBO_NONE;
`endif
	endfunction

	function automatic logic inst_is_wrs(input Inst bits);
`ifdef SVCPU_EXPERIMENTAL_ZAWRS
		return bits == 32'h00d00073 || bits == 32'h01d00073;
`else
		return 1'b0;
`endif
	endfunction

	function automatic logic inst_is_sfence_vma(input Inst bits);
		return bits[6:0] == OP_SYSTEM && bits[14:7] == 8'b0 &&
			bits[31:25] == 7'b0001001;
	endfunction

	function automatic logic inst_is_hfence_or_hinval_vvma(input Inst bits);
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
		// HINVAL may use the same conservative ordering and invalidation.
		return bits[6:0] == OP_SYSTEM && bits[14:7] == 8'b0 &&
			(bits[31:25] == 7'b0010001
`ifdef SVCPU_EXPERIMENTAL_SVINVAL
			 || bits[31:25] == 7'b0010011
`endif
			);
`else
		return 1'b0;
`endif
	endfunction

	function automatic logic inst_is_hfence_or_hinval_gvma(input Inst bits);
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
		// HINVAL may use the same conservative ordering and invalidation.
		return bits[6:0] == OP_SYSTEM && bits[14:7] == 8'b0 &&
			(bits[31:25] == 7'b0110001
`ifdef SVCPU_EXPERIMENTAL_SVINVAL
			 || bits[31:25] == 7'b0110011
`endif
			);
`else
		return 1'b0;
`endif
	endfunction

	function automatic logic inst_is_sinval_vma(input Inst bits);
`ifdef SVCPU_EXPERIMENTAL_SVINVAL
		return bits[6:0] == OP_SYSTEM && bits[14:7] == 8'b0 &&
			bits[31:25] == 7'b0001011;
`else
		return 1'b0;
`endif
	endfunction

	function automatic logic inst_is_svinval_order(input Inst bits);
`ifdef SVCPU_EXPERIMENTAL_SVINVAL
		return bits == 32'h18000073 || bits == 32'h18100073;
`else
		return 1'b0;
`endif
	endfunction

	typedef struct packed {
		logic    valid;
		CsrCause cause;
		UIntX    value; //mtvalの固有情報
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
		UIntX    gpa_shift;
		UIntX    fault_inst;
`endif
	} ExceptionInfo;

	function automatic logic inst_is_memop(input InstCtrl ctrl);
		return (ctrl.itype == INST_S) || ctrl.is_load || ctrl.is_amo;
	endfunction

	function automatic logic inst_is_store(input InstCtrl ctrl);
		return inst_is_memop(ctrl) && !ctrl.is_load;
	endfunction

	function automatic logic inst_is_br(input InstCtrl ctrl);
		return ctrl.itype == INST_B;
	endfunction
endpackage:corectrl
