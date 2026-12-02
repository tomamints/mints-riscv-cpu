import eei::*;
import corectrl::*;

module inst_decoder(
	input  Inst     bits,
	input  logic    is_rvc,
	output logic    valid,
	output InstCtrl ctrl,
	output UIntX    imm
	);
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
	wire HyperMemOp hyper_mem = hyper_mem_decode(bits);
`endif
	logic [11:0] imm_i_g;
	assign imm_i_g = bits[31:20];
	logic [11:0] imm_s_g;
	assign imm_s_g = {bits[31:25],bits[11:7]};
	logic [11:0] imm_b_g;
	assign imm_b_g = {bits[31],bits[7],bits[30:25],bits[11:8]};
	logic [19:0] imm_u_g;
	assign imm_u_g = bits[31:12];
	logic [19:0] imm_j_g;
	assign imm_j_g = {bits[31],bits[19:12],bits[20],bits[30:21]};

	UIntX imm_i;

	assign imm_i = {{(XLEN - $bits(imm_i_g)){bits[31]}}, imm_i_g};
	UIntX imm_s;
	assign imm_s = {{(XLEN - $bits(imm_s_g)){bits[31]}}, imm_s_g};
	UIntX imm_b;
	assign imm_b = {{(XLEN - $bits(imm_b_g) - 1){bits[31]}},  imm_b_g,1'b0};
	UIntX imm_u;
	assign imm_u = {{(XLEN - $bits(imm_u_g) - 12){bits[31]}} , imm_u_g, 12'b0};
	UIntX imm_j;
	assign imm_j = {{(XLEN - $bits(imm_j_g) - 1){bits[31]}} , imm_j_g, 1'b0};

	logic[6:0] op;

	assign op = bits[6:0]; // assign op = bits[6:0]と同じ理解
	logic[6:0] f7;
	assign f7 = bits[31:25];
	logic[2:0] f3;
	assign f3 = bits[14:12];
	//bitsで送られてきた内容をそれぞれ判定用の変数に割り当てる

`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
	// Only configuration instructions are implemented in this experiment.
	wire vset = op == OP_VECTOR && f3 == 3'b111 &&
		(!bits[31] || bits[30] || f7 == 7'b1000000);
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
	VecIntOp vector_int_op;
	assign vector_int_op = decode_vector_int(bits);
`endif
	localparam T = 1'b1;
	localparam F = 1'b0;

    logic valid_pre;
`ifdef SVCPU_EXPERIMENTAL_CMO
	CboOp cbo_op;
	always_comb begin
		cbo_op = CBO_NONE;
		if (op == OP_MISC_MEM && f3 == 3'b010 && bits[11:7] == 5'd0) begin
			unique case (imm_i_g)
`ifdef SVCPU_EXPERIMENTAL_ZICBOZ
				12'd4: cbo_op = CBO_ZERO;
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
				12'd0: cbo_op = CBO_INVAL;
				12'd1: cbo_op = CBO_CLEAN;
				12'd2: cbo_op = CBO_FLUSH;
`endif
				default:;
			endcase
		end
	end
`endif
`ifdef SVCPU_EXPERIMENTAL_MOP
	logic mop;
	// MOP.R uses 25:22=0111. MOP.RR uses bit 25=1 and arbitrary rs2.
	assign mop = op == OP_SYSTEM && f3 == 3'd4 && bits[31] &&
		bits[29:28] == 2'd0 && (bits[25] || bits[25:22] == 4'b0111);
`endif

`ifdef SVCPU_EXPERIMENTAL_BITMANIP
	BitOp bit_op;
	always_comb begin
		bit_op = BIT_NONE;
		unique case (op)
			OP_OP: unique case ({f7, f3})
				{7'h10, 3'd2}, {7'h10, 3'd4}, {7'h10, 3'd6}: bit_op = BIT_SHADD;
				{7'h20, 3'd7}: bit_op = BIT_ANDN;
				{7'h20, 3'd6}: bit_op = BIT_ORN;
				{7'h20, 3'd4}: bit_op = BIT_XNOR;
				{7'h05, 3'd4}: bit_op = BIT_MIN;
				{7'h05, 3'd5}: bit_op = BIT_MINU;
				{7'h05, 3'd6}: bit_op = BIT_MAX;
				{7'h05, 3'd7}: bit_op = BIT_MAXU;
				{7'h30, 3'd1}: bit_op = BIT_ROL;
				{7'h30, 3'd5}: bit_op = BIT_ROR;
				{7'h24, 3'd1}: bit_op = BIT_BCLR;
				{7'h24, 3'd5}: bit_op = BIT_BEXT;
				{7'h34, 3'd1}: bit_op = BIT_BINV;
				{7'h14, 3'd1}: bit_op = BIT_BSET;
				default: ;
			endcase
			OP_OP_32: unique case ({f7, f3})
				{7'h04, 3'd0}: bit_op = BIT_ADD_UW;
				{7'h04, 3'd4}: if (bits[24:20] == 5'd0) bit_op = BIT_ZEXT_H;
				{7'h10, 3'd2}, {7'h10, 3'd4}, {7'h10, 3'd6}: bit_op = BIT_SHADD;
				{7'h30, 3'd1}: bit_op = BIT_ROL;
				{7'h30, 3'd5}: bit_op = BIT_ROR;
				default: ;
			endcase
			OP_OP_IMM: begin
				unique case ({f7[6:1], f3})
					{6'h18, 3'd5}: bit_op = BIT_ROR;
					{6'h12, 3'd1}: bit_op = BIT_BCLR;
					{6'h12, 3'd5}: bit_op = BIT_BEXT;
					{6'h1a, 3'd1}: bit_op = BIT_BINV;
					{6'h0a, 3'd1}: bit_op = BIT_BSET;
					default: ;
				endcase
				unique case ({imm_i_g, f3})
					{12'h600, 3'd1}: bit_op = BIT_CLZ;
					{12'h601, 3'd1}: bit_op = BIT_CTZ;
					{12'h602, 3'd1}: bit_op = BIT_CPOP;
					{12'h604, 3'd1}: bit_op = BIT_SEXT_B;
					{12'h605, 3'd1}: bit_op = BIT_SEXT_H;
					{12'h287, 3'd5}: bit_op = BIT_ORC_B;
					{12'h6b8, 3'd5}: bit_op = BIT_REV8;
					default: ;
				endcase
			end
			OP_OP_IMM_32: begin
				if (f7[6:1] == 6'h02 && f3 == 3'd1) bit_op = BIT_SLLI_UW;
				if (f7 == 7'h30 && f3 == 3'd5) bit_op = BIT_ROR;
				unique case ({imm_i_g, f3})
					{12'h600, 3'd1}: bit_op = BIT_CLZ;
					{12'h601, 3'd1}: bit_op = BIT_CTZ;
					{12'h602, 3'd1}: bit_op = BIT_CPOP;
					default: ;
				endcase
			end
			default: ;
		endcase
	end
`endif

`ifdef SVCPU_EXPERIMENTAL_FP_STATE
	FpOp fp_op;
	always_comb begin
		fp_op = FP_NONE;
		if (op == OP_FP) begin
			unique case (f7)
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
				7'h00: fp_op = FP_FADD_S;
				7'h01: fp_op = FP_FADD_D;
				7'h04: fp_op = FP_FSUB_S;
				7'h05: fp_op = FP_FSUB_D;
				7'h08: fp_op = FP_FMUL_S;
				7'h09: fp_op = FP_FMUL_D;
				7'h0c: fp_op = FP_FDIV_S;
				7'h0d: fp_op = FP_FDIV_D;
				7'h10, 7'h11: if (f3 <= 3'd2) fp_op = f7[0] ? FP_FSGNJ_D : FP_FSGNJ_S;
				7'h14, 7'h15: if (f3 <= 3'd1
`ifdef SVCPU_EXPERIMENTAL_ZFA
					|| f3 inside {3'd2, 3'd3}
`endif
				) fp_op = f7[0] ? FP_FMINMAX_D : FP_FMINMAX_S;
				7'h20: begin
					if (bits[24:20] == 5'd1) fp_op = FP_FCVT_S_D;
`ifdef SVCPU_EXPERIMENTAL_ZFA
					if (bits[24:20] inside {5'd4, 5'd5}) fp_op = FP_FROUND_S;
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
					if (bits[24:20] == 5'd2) fp_op = FP_FCVT_S_H;
`endif
				end
				7'h21: begin
					if (bits[24:20] == 5'd0) fp_op = FP_FCVT_D_S;
`ifdef SVCPU_EXPERIMENTAL_ZFA
					if (bits[24:20] inside {5'd4, 5'd5}) fp_op = FP_FROUND_D;
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
					if (bits[24:20] == 5'd2) fp_op = FP_FCVT_D_H;
`endif
				end
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
				7'h22: begin
					if (bits[24:20] == 5'd0) fp_op = FP_FCVT_H_S;
					if (bits[24:20] == 5'd1) fp_op = FP_FCVT_H_D;
				end
`endif
				7'h2c, 7'h2d: if (bits[24:20] == 5'd0) fp_op = f7[0] ? FP_FSQRT_D : FP_FSQRT_S;
				7'h50, 7'h51: if (f3 <= 3'd2
`ifdef SVCPU_EXPERIMENTAL_ZFA
					|| f3 inside {3'd4, 3'd5}
`endif
				) fp_op = f7[0] ? FP_FCMP_D : FP_FCMP_S;
				// rs2 holds a type selector (W, WU, L, or LU), not a register number.
				7'h60, 7'h61: begin
					if (bits[24:22] == 3'd0) fp_op = f7[0] ? FP_FCVT_TO_INT_D : FP_FCVT_TO_INT_S;
`ifdef SVCPU_EXPERIMENTAL_ZFA
					if (f7[0] && bits[24:20] == 5'd8 && f3 == 3'd1) fp_op = FP_FCVTMOD_W_D;
`endif
				end
				7'h68, 7'h69: if (bits[24:22] == 3'd0) fp_op = f7[0] ? FP_FCVT_FROM_INT_D : FP_FCVT_FROM_INT_S;
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
				7'h7a: if (bits[24:20] == 5'd0 && f3 == 3'd0) fp_op = FP_FMV_H_X;
				7'h72: if (bits[24:20] == 5'd0 && f3 == 3'd0) fp_op = FP_FMV_X_H;
`endif
				7'h78, 7'h79, 7'h70, 7'h71: begin
`ifdef SVCPU_EXPERIMENTAL_ZFA
					if (f7[3] && bits[24:20] == 5'd1 && f3 == 3'd0)
						fp_op = f7[0] ? FP_FLI_D : FP_FLI_S;
`endif
					if (bits[24:20] == 5'd0 && f3 == 3'b000) begin
						unique case (f7)
							7'h78: fp_op = FP_FMV_W_X;
							7'h79: fp_op = FP_FMV_D_X;
							7'h70: fp_op = FP_FMV_X_W;
							default: fp_op = FP_FMV_X_D;
						endcase
					end
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
					else if (f7[6:1] == 6'h38 && bits[24:20] == 5'd0 && f3 == 3'b001)
						fp_op = f7[0] ? FP_FCLASS_D : FP_FCLASS_S;
`endif
				end
				default: ;
			endcase
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
		end else if (bits[26:25] inside {2'b00, 2'b01} &&
				op inside {OP_FMADD, OP_FMSUB, OP_FNMSUB, OP_FNMADD}) begin
			// R4 format uses bits 31:27 for rs3, not funct7.
			unique case (op)
				OP_FMADD:  fp_op = bits[25] ? FP_FMADD_D : FP_FMADD_S;
				OP_FMSUB:  fp_op = bits[25] ? FP_FMSUB_D : FP_FMSUB_S;
				OP_FNMSUB: fp_op = bits[25] ? FP_FNMSUB_D : FP_FNMSUB_S;
				OP_FNMADD: fp_op = bits[25] ? FP_FNMADD_D : FP_FNMADD_S;
				default: ;
			endcase
`endif
		end else if (op == OP_LOAD_FP) begin
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
			if (f3 == 3'b001) fp_op = FP_FLH;
`endif
			if (f3 == 3'b010) fp_op = FP_FLW;
			if (f3 == 3'b011) fp_op = FP_FLD;
		end else if (op == OP_STORE_FP) begin
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
			if (f3 == 3'b001) fp_op = FP_FSH;
`endif
			if (f3 == 3'b010) fp_op = FP_FSW;
			if (f3 == 3'b011) fp_op = FP_FSD;
		end
	end
`endif

	always_comb begin
		unique case (op)
			OP_LUI,
			OP_AUIPC,
			OP_JAL,
			OP_JALR: begin
				valid_pre = T;
			end

			OP_BRANCH: begin
				valid_pre = (f3 != 3'b010) && (f3 != 3'b011);
			end

			OP_LOAD: begin
				valid_pre = (f3 != 3'b111);
			end

			OP_STORE: begin
				valid_pre = (f3[2] == 1'b0);
			end

			OP_OP: begin
				unique case (f7)
					7'b0000000: valid_pre = T; // RV64I
					7'b0100000: valid_pre = (f3 == 3'b000) || (f3 == 3'b101); // SUB, SRA
					7'b0000001: valid_pre = T; // RV64M (MUL/DIV/REM)
					FUNCT7_CZERO: valid_pre = (f3 == 3'b101) || (f3 == 3'b111); // Zicond
					default   : valid_pre = F;
				endcase
			end

			OP_OP_IMM: begin
				unique case (f3)
					3'b001: valid_pre = (f7[6:1] == 6'b000000); // SLLI
					3'b101: valid_pre = (f7[6:1] == 6'b000000) || (f7[6:1] == 6'b010000); // SRLI,SRAI
					default: valid_pre = T;
				endcase
			end

			OP_OP_32: begin
				unique case (f7)
					7'b0000001: valid_pre = (f3 == 3'b000) || (f3[2] == 1'b1); // MULW,DIVW,REMW
					7'b0000000: valid_pre = (f3 == 3'b000) || (f3 == 3'b001) || (f3 == 3'b101); // ADDW,SLLW,SRLW
					7'b0100000: valid_pre = (f3 == 3'b000) || (f3 == 3'b101); // SUBW,SRAW
					default   : valid_pre = F;
				endcase
			end

			OP_OP_IMM_32: begin
				unique case (f3)
					3'b000: valid_pre = T; // ADDIW
					3'b001: valid_pre = (f7 == 7'b0000000); // SLLIW
					3'b101: valid_pre = (f7 == 7'b0000000) || (f7 == 7'b0100000); // SRLIW,SRAIW
					default: valid_pre = F;
				endcase
			end

`ifdef SVCPU_EXPERIMENTAL_FP_STATE
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
			OP_FMADD, OP_FMSUB, OP_FNMSUB, OP_FNMADD,
`endif
			OP_FP, OP_LOAD_FP, OP_STORE_FP: valid_pre = fp_op != FP_NONE;
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
			OP_VECTOR: valid_pre = vset
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
				|| vector_int_op != VINT_NONE
`endif
				;
`endif
			OP_SYSTEM: begin
				valid_pre =
`ifdef SVCPU_EXPERIMENTAL_MOP
						mop ||
`endif
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
						(hyper_mem != HMEM_NONE) ||
`endif
						(f3 != 3'b000 && f3 != 3'b100) || // CSR系
						(bits == 32'h00000073)        || // ECALL
						(bits == 32'h00100073)        || // EBREAK
						(bits == 32'h30200073)        || // MRET
						(bits == 32'h10200073)        || // SRET
						(bits == 32'h10500073)        || //WFI
						inst_is_wrs(bits) ||
						inst_is_sfence_vma(bits) ||
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
						inst_is_hfence_or_hinval_vvma(bits) ||
						inst_is_hfence_or_hinval_gvma(bits) ||
`endif
						inst_is_sinval_vma(bits) ||
						inst_is_svinval_order(bits);
			end

			OP_MISC_MEM: begin
				// Keep the legacy FENCE/hint decode, but never silently
				// accept an unsupported cache-management encoding.
				if (f3 == 3'b010) begin
`ifdef SVCPU_EXPERIMENTAL_CMO
					valid_pre = cbo_op != CBO_NONE;
`else
					valid_pre = F;
`endif
				end else valid_pre = T;
			end

			OP_AMO: begin
				valid_pre = (f3 == 3'b010) || (f3 == 3'b011); //AMO
			end

			default: begin
				valid_pre = F;
			end
		endcase

		valid = (valid_pre
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
			|| vector_is_memory(vector_int_op)
`endif
`ifdef SVCPU_EXPERIMENTAL_BITMANIP
			|| bit_op != BIT_NONE
`endif
			) && ((IALIGN == 16) || (!is_rvc));

		case (op)
			OP_LUI,OP_AUIPC        : imm = imm_u;
			OP_JAL                 : imm = imm_j;
			OP_JALR, OP_LOAD       : imm = imm_i;
			OP_OP_IMM,OP_OP_IMM_32 : imm = imm_i;
			OP_BRANCH              : imm = imm_b;
			OP_STORE               : imm = imm_s;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
			OP_LOAD_FP             : imm = imm_i;
			OP_STORE_FP            : imm = imm_s;
`endif
			default                : imm = 'x;
		endcase
		ctrl.itype    = INST_X;
		ctrl.rwb_en   = F;
		ctrl.is_lui   = F;
		ctrl.is_aluop = F;
		ctrl.is_muldiv = F;
		ctrl.is_op32  = F;
		ctrl.is_jump  = F;
		ctrl.is_load  = F;

		ctrl.funct3 = f3;
		ctrl.funct7 = f7;
		ctrl.is_rvc = is_rvc;
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
		ctrl.hyper_mem = hyper_mem;
`endif
`ifdef SVCPU_EXPERIMENTAL_BITMANIP
		ctrl.bit_op = bit_op;
`endif

		ctrl.is_csr = F;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
		ctrl.is_vset = vset;
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
		ctrl.vector_int_op = vector_int_op;
`endif

		ctrl.is_amo = F;
`ifdef SVCPU_EXPERIMENTAL_CMO
		ctrl.cbo_op = cbo_op;
`endif
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		ctrl.fp_op = fp_op;
`endif

		unique case (op)
		OP_LUI: begin
			ctrl.itype = INST_U;
			ctrl.rwb_en = T;
			ctrl.is_lui = T;
		end
		OP_AUIPC: begin
			ctrl.itype = INST_U;
			ctrl.rwb_en = T;
		end
		OP_JAL:begin
			ctrl.itype = INST_J;
			ctrl.rwb_en = T;
			ctrl.is_jump = T;
		end
		OP_JALR:begin
			ctrl.itype = INST_I;
			ctrl.rwb_en = T;
			ctrl.is_jump = T;
		end
		OP_BRANCH:begin
			ctrl.itype = INST_B;
		end
		OP_LOAD:begin
			ctrl.itype = INST_I;
			ctrl.rwb_en = T;
			ctrl.is_load = T;
		end
		OP_STORE:begin
			ctrl.itype = INST_S;
		end
		OP_OP:begin
			ctrl.itype = INST_R;
			ctrl.rwb_en = T;
			ctrl.is_aluop = T;
		    ctrl.is_muldiv = f7 == 7'b0000001;
		end
		OP_OP_IMM:begin
			ctrl.itype = INST_I;
			ctrl.rwb_en = T;
			ctrl.is_aluop = T;
		end
		OP_OP_32:begin
			ctrl.itype    = INST_R;
			ctrl.rwb_en   = T;
			ctrl.is_aluop = T;
		    ctrl.is_muldiv = f7 == 7'b0000001;
			ctrl.is_op32  = T;
		end
		OP_OP_IMM_32:begin
			ctrl.itype    = INST_I;
			ctrl.rwb_en   = T;
			ctrl.is_aluop = T;
			ctrl.is_op32  = T;
		end
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		OP_FP:begin
			ctrl.rwb_en = fp_writes_gpr(fp_op);
		end
		OP_LOAD_FP: begin
			ctrl.itype = INST_I;
			ctrl.is_load = T;
		end
		OP_STORE_FP: begin
			ctrl.itype = INST_S;
		end
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
		OP_VECTOR: begin
			ctrl.itype = INST_R;
			ctrl.rwb_en = vset
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
				|| vector_writes_gpr(vector_int_op)
`endif
				;
		end
`endif
		OP_SYSTEM:begin
			ctrl.itype = INST_I;
			ctrl.rwb_en = (f3 != 3'b000);
			ctrl.is_csr = (f3 != 3'b000);
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
			if (hyper_mem != HMEM_NONE) begin
				ctrl.itype = hyper_mem == HMEM_STORE ? INST_S : INST_I;
				ctrl.is_load = hyper_mem != HMEM_STORE;
				ctrl.rwb_en = hyper_mem != HMEM_STORE;
				ctrl.is_csr = F;
				ctrl.funct3 = {hyper_mem != HMEM_STORE && bits[20], bits[27:26]};
				imm = '0;
			end
`endif
`ifdef SVCPU_EXPERIMENTAL_MOP
			if (mop) begin
				// MOP writes zero through the existing immediate bypass, not CSR.
				ctrl.itype = INST_U;
				ctrl.is_lui = T;
				ctrl.is_csr = F;
				imm = '0;
			end
`endif
		end
`ifdef SVCPU_EXPERIMENTAL_CMO
		OP_MISC_MEM:
			ctrl.itype = (cbo_op == CBO_NONE) ? INST_X : INST_I;
`endif
		OP_AMO:begin
			ctrl.itype = INST_R;
			ctrl.rwb_en = T;
			ctrl.is_amo = T;
		end
		default: begin
			ctrl.itype = INST_X;
		end
	endcase
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
		if (vector_is_memory(vector_int_op)) begin
			// The vector sequencer supplies its own per-element LSU control.
			ctrl.itype = INST_R;
			ctrl.is_load = F;
			ctrl.rwb_en = F;
		end
`endif
end
endmodule :inst_decoder
