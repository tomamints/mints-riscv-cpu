import eei::*;
import corectrl::*;

module core (
	input logic clk,
	input logic rst,
	input Addr mmap_dbg_addr,
	core_inst_if.master i_membus,
	core_data_if.master d_membus,
	input logic amo_commit_valid,
	input UIntX amo_commit_wdata,
	output UIntX led,
	output logic amo_reservation_clear_o,
`ifdef SVCPU_EXPERIMENTAL_ZAWRS
	input logic amo_reservation_valid,
`endif

`ifdef SVCPU_WHISPER_LOCKSTEP
	output logic        retire_valid_o,
	output Addr         retire_pc_o,
	output Inst         retire_inst_o,
	output PrivMode     retire_priv_o,

	output logic        retire_rd_we_o,
	output logic [4:0]  retire_rd_addr_o,
	output UIntX        retire_rd_data_o,

	output logic        retire_mem_valid_o,
	output logic        retire_mem_write_o,
	output Addr         retire_mem_addr_o,
	output Addr         retire_mem_pa_o,
	output logic [7:0]  retire_mem_mask_o,
	output UIntX        retire_mem_data_o,

	// Pulses when RTL actually takes any interrupt. The cause is exported
	// separately so the lockstep harness can observe which asynchronous event
	// won the architectural boundary.
	output logic        lockstep_interrupt_trap_taken_o,
	output CsrCause     lockstep_interrupt_cause_o,
	output Addr         lockstep_interrupt_pc_o,
	output Inst         lockstep_interrupt_inst_o,

	// Pulses when RTL actually takes a synchronous exception. Export the
	// architectural cause and the value that csrunit writes to MTVAL/STVAL.
	// This is observation-only and does not alter trap behavior.
	output logic        lockstep_exception_trap_taken_o,
	output CsrCause     lockstep_exception_cause_o,
	output UIntX        lockstep_exception_value_o,
	output Addr         lockstep_exception_pc_o,
	output Inst         lockstep_exception_inst_o,

	// Existing MACHINE_TIMER_INTERRUPT pulse used by the proven MTIMER
	// one-shot synchronization path. Keep this unchanged.
	output logic        lockstep_mtip_trap_taken_o,

	output logic        lockstep_debug_id_valid_o,
	output Addr         lockstep_debug_id_pc_o,
	output logic        lockstep_debug_ex_valid_o,
	output Addr         lockstep_debug_ex_pc_o,
	output logic        lockstep_debug_ex_stall_o,
	output logic        lockstep_debug_mem_valid_o,
	output Addr         lockstep_debug_mem_pc_o,
	output logic        lockstep_debug_mem_stall_o,
	output logic        lockstep_debug_wb_valid_o,
	output Addr         lockstep_debug_wb_pc_o,
	output logic [2:0]  lockstep_debug_memu_state_o,
	output logic        lockstep_debug_memu_is_new_o,
	output logic        lockstep_debug_memu_req_wen_o,
	output logic        lockstep_debug_memu_need_translate_o,
	output logic        lockstep_debug_memu_translation_req_valid_o,
	output logic        lockstep_debug_memu_translation_req_ready_o,
	output logic        lockstep_debug_memu_translation_rsp_valid_o,
	output logic        lockstep_debug_memu_translation_mem_valid_o,
	output logic        lockstep_debug_memu_data_mem_rvalid_o,
	output logic        lockstep_debug_memu_bus_valid_o,
	output logic        lockstep_debug_memu_bus_ready_o,
	output logic        lockstep_debug_memu_bus_rvalid_o,
	output logic        lockstep_debug_memu_fast_load_req_o,
	output logic        lockstep_debug_memu_fast_load_valid_o,
	output logic        lockstep_debug_memu_fast_store_req_o,
	output logic        lockstep_debug_memu_fast_store_valid_o,
`endif

	output PrivMode pmp_priv_mode,
	output UIntX pmpcfg0_fetch_value,
	output PmpRegion [7:0] pmp_regions_fetch_value,
	output UIntX satp_fetch_value,
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	output UIntX hgatp_fetch_value,
	output logic gstage_mxr,
`endif
	output logic translation_flush_fetch_value,
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
	output logic guest_fetch_translation_flush,
`endif
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	output logic pbmte,
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	output logic gstage_pbmte,
`endif
	output logic pbmt_fetch_ordered,
	output logic pbmt_data_uncached,
`endif
	output logic sstatus_sum_fetch_value,
	output logic sstatus_mxr_fetch_value,
	input  logic dcache_flush_busy,
	input  logic dmem_quiescent,
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
	output logic dcache_cbo_invalidate,
`endif
	output logic fence_drain,
	input  logic external_meip,
	input  logic external_seip,
	aclint_if.slave aclint
);
	InstCtrl exs_ctrl;
	InstCtrl mems_ctrl;
	ExceptionInfo mems_expt;
	InstCtrl wbs_ctrl;



	typedef struct packed {
		Addr addr;
		Inst bits;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		logic [15:0] rvc_bits;
`endif
		InstCtrl ctrl;
		UIntX imm;
		ExceptionInfo expt;
		logic predicted_taken;
		Addr predicted_next_pc;
		logic predicted_from_btb;
		logic predicted_from_ras;
	}exq_type;


	typedef struct packed {
		Addr addr;
		Inst bits;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		logic [15:0] rvc_bits;
`endif
		InstCtrl ctrl;
		UIntX imm;
		ExceptionInfo expt;
		logic predicted_taken;
		Addr predicted_next_pc;
		logic predicted_from_btb;
		logic predicted_from_ras;
		UIntX alu_result;
		logic[4:0] rs1_addr;
		UIntX rs1_data;
		UIntX rs2_data;
		logic br_taken;
		Addr jump_addr;
	}memq_type;

	typedef struct packed {
		Addr addr;
		Inst bits;
		InstCtrl ctrl;
		UIntX imm;
		UIntX alu_result;
		UIntX mem_rdata;
		UIntX csr_rdata;
		logic raise_trap;
		logic writes_minstret;
`ifdef SVCPU_EXPERIMENTAL_SSCOFPMF
		PrivMode retire_mode;
		logic retire_guest;
		logic is_fence;
`endif

		// Architectural memory access information.
		logic        mem_valid;
		logic        mem_write;
		Addr         mem_addr;
		Addr         mem_pa;
		logic [7:0]  mem_mask;
		UIntX        mem_data;
	}wbq_type;



	//ID -> EX FIFO
	logic exq_wready;
	logic exq_wvalid;
	exq_type exq_wdata;
	logic exq_rready;
	logic exq_rvalid;
	exq_type exq_rdata;

	//EX -> MEM FIFO
	logic memq_wready;
	logic memq_wvalid;
	memq_type memq_wdata;
	logic memq_rready;
	logic memq_rvalid;
	memq_type memq_rdata;

	//MEM -> WB FIFO
	logic wbq_wready;
	logic wbq_wvalid;
	wbq_type wbq_wdata;
	logic wbq_rready;
	logic wbq_rvalid;
	wbq_type wbq_rdata;


//////////////////////// IF Stage /////////////////////

	logic control_hazard;
	logic mem_control_hazard;
	logic mems_branch_taken;
	logic ex_early_jal_redirect;
	logic ex_early_jalr_redirect;
	logic ex_early_jalr_misaligned;
	logic ex_early_jalr_prediction_correct;
	logic ex_early_is_call;
	logic ex_early_is_return;
	logic ex_early_is_jalr;
	logic ex_early_branch_redirect;
	logic ex_early_branch_taken;
	logic ex_early_branch_misaligned;
	logic ex_early_branch_prediction_correct;
	Addr control_hazard_pc_next;
	Addr ex_early_jal_pc_next;
	Addr ex_early_jalr_pc_next;
	Addr ex_early_branch_pc_next;
	Addr ex_early_branch_actual_next_pc;


	always_comb begin
		i_membus.is_hazard = control_hazard;
		i_membus.next_pc   = control_hazard_pc_next;
		i_membus.bp_update_valid =
			exs_valid &&
			exq_rready &&
			!exq_rdata.expt.valid &&
			((inst_is_br(exs_ctrl) && !ex_early_branch_misaligned) ||
			 (ex_early_is_jalr && !ex_early_jalr_misaligned) ||
			 (ex_early_is_call && (!ex_early_is_jalr || !ex_early_jalr_misaligned))) &&
			!mem_control_hazard;
		i_membus.bp_update_is_branch = inst_is_br(exs_ctrl);
		i_membus.bp_update_is_jalr = ex_early_is_jalr;
		i_membus.bp_update_is_call = ex_early_is_call;
		i_membus.bp_update_is_return = ex_early_is_return;
		i_membus.bp_update_pc = exs_pc;
		i_membus.bp_update_taken = inst_is_br(exs_ctrl) ? ex_early_branch_taken : 1'b1;
		i_membus.bp_update_target = ex_early_is_jalr
			? ex_early_jalr_pc_next
			: ex_early_branch_pc_next;
		i_membus.bp_update_return_addr = exs_pc + (exs_ctrl.is_rvc ? Addr'(2) : Addr'(4));
	end

////////////////// ID Stage /////////////////////
	logic ids_valid;
	assign ids_valid = i_membus.rvalid;
	Addr ids_pc;
	assign ids_pc = i_membus.raddr;
	Inst ids_inst_bits;
	assign ids_inst_bits = i_membus.rdata;
	logic ids_inst_valid;
	InstCtrl ids_ctrl;
	UIntX ids_imm;

	inst_decoder decoder (
		.bits (ids_inst_bits),
		.is_rvc (i_membus.is_rvc),
		.valid (ids_inst_valid),
		.ctrl (ids_ctrl),
		.imm  (ids_imm)
	);

	always_comb begin
		//ID -> EX
		i_membus.rready = exq_wready;
		exq_wvalid     = i_membus.rvalid;
		exq_wdata.addr = i_membus.raddr;
		exq_wdata.bits = i_membus.rdata;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		exq_wdata.rvc_bits = i_membus.rvc_bits;
`endif
		exq_wdata.ctrl = ids_ctrl;
		exq_wdata.imm  = ids_imm;
		exq_wdata.predicted_taken = i_membus.predicted_taken;
		exq_wdata.predicted_next_pc = i_membus.predicted_next_pc;
		exq_wdata.predicted_from_btb = i_membus.predicted_from_btb;
		exq_wdata.predicted_from_ras = i_membus.predicted_from_ras;
		// exception
		exq_wdata.expt = i_membus.expt;
		if (!exq_wdata.expt.valid && !ids_inst_valid) begin
			//illegal instruction
			exq_wdata.expt.valid = 1;
			exq_wdata.expt.cause = ILLEGAL_INSTRUCTION;
			exq_wdata.expt.value =
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
				i_membus.is_rvc ? UIntX'(i_membus.rvc_bits) :
`endif
				UIntX'(ids_inst_bits);
		end else if (!exq_wdata.expt.valid && ids_inst_bits == 32'h00000073) begin
			//ECALL
			exq_wdata.expt.valid = 1;
			exq_wdata.expt.cause = ENVIRONMENT_CALL_FROM_U_MODE;
			exq_wdata.expt.cause[1:0] = csru_priv_mode; //adjust mode
			exq_wdata.expt.value = 0;
		end else if (!exq_wdata.expt.valid && ids_inst_bits == 32'h00100073) begin
			//EBREAK
			exq_wdata.expt.valid = 1;
			exq_wdata.expt.cause = BREAKPOINT;
			exq_wdata.expt.value = ids_pc;
		end
	end

	////////////////EX Stage /////////////////

	logic exs_valid;

	assign exs_valid = exq_rvalid;
	Addr exs_pc;
	assign exs_pc = exq_rdata.addr;
	Inst exs_inst_bits;
	assign exs_inst_bits = exq_rdata.bits;
	assign exs_ctrl = exq_rdata.ctrl;
	UIntX exs_imm;
	assign exs_imm = exq_rdata.imm;
	logic exs_predicted_taken;
	assign exs_predicted_taken = exq_rdata.predicted_taken;
	Addr exs_predicted_next_pc;
	assign exs_predicted_next_pc = exq_rdata.predicted_next_pc;
	logic exs_predicted_from_btb;
	assign exs_predicted_from_btb = exq_rdata.predicted_from_btb;
	logic exs_predicted_from_ras;
	assign exs_predicted_from_ras = exq_rdata.predicted_from_ras;


	//レジスタ
	UIntX regfile [31:0]; //regfileを32個作った

	//レジスタ番号
	logic [4:0] exs_rs1_addr;
	assign exs_rs1_addr =
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
		(inst_is_vint(exs_ctrl) && !vector_reads_gpr(exs_ctrl.vector_int_op, exs_inst_bits)) ? 5'd0 :
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
		(exs_ctrl.is_vset && (&exs_inst_bits[31:30])) ? 5'd0 :
`endif
`ifdef SVCPU_EXPERIMENTAL_MOP
		exs_ctrl.is_lui ? 5'd0 :
`endif
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		(fp_moves_to_gpr(exs_ctrl.fp_op)
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
		|| (fp_uses_fpu(exs_ctrl.fp_op) && !fp_is_from_int(exs_ctrl.fp_op))
`endif
		) ? 5'd0 :
`endif
		exs_inst_bits[19:15];
	logic [4:0] exs_rs2_addr;
	assign exs_rs2_addr =
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
		(exs_ctrl.hyper_mem == HMEM_LOAD || exs_ctrl.hyper_mem == HMEM_EXEC_LOAD) ? 5'd0 :
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
		(inst_is_vint(exs_ctrl) && !vector_is_strided(exs_ctrl.vector_int_op, exs_inst_bits)) ? 5'd0 :
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
		(exs_ctrl.is_vset && exs_inst_bits[31:30] != 2'b10) ? 5'd0 :
`endif
`ifdef SVCPU_EXPERIMENTAL_MOP
		exs_ctrl.is_lui ? 5'd0 :
`endif
`ifdef SVCPU_EXPERIMENTAL_BITMANIP
		(exs_ctrl.bit_op != BIT_NONE && exs_ctrl.itype == INST_I) ? 5'd0 :
`endif
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		(fp_is_load(exs_ctrl.fp_op) || fp_is_store(exs_ctrl.fp_op)
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
		|| fp_uses_fpu(exs_ctrl.fp_op)
`endif
		)
		? 5'd0 :
`endif
		exs_inst_bits[24:20];
	logic [4:0] exs_rd_addr;
	assign exs_rd_addr = exs_inst_bits[11:7];

	UIntX exs_rs1_data,exs_rs2_data;
	UIntX exs_rs1_forwarded_data, exs_rs2_forwarded_data;
	UIntX mems_forward_data;
	logic mems_forward_valid;
	logic wbs_forward_valid;
	logic exs_rs1_mem_match, exs_rs2_mem_match;
	logic exs_rs1_wb_match, exs_rs2_wb_match;
	logic exs_rs1_mem_forward, exs_rs2_mem_forward;
	logic exs_rs1_wb_forward, exs_rs2_wb_forward;

	//ソースレジスタのデータ
	always_comb begin
		exs_rs1_data = (exs_rs1_addr == 0) ? '0 : regfile[exs_rs1_addr];
		exs_rs2_data = (exs_rs2_addr == 0) ? '0 : regfile[exs_rs2_addr];
	end

	// Data Hazard

	logic exs_mem_data_hazard, exs_wb_data_hazard, exs_data_hazard;


	assign mems_forward_valid =
		mems_valid &&
		mems_ctrl.rwb_en &&
		!mems_expt.valid &&
		!csru_raise_trap &&
		!mems_ctrl.is_load &&
		!mems_ctrl.is_amo &&
		!mems_ctrl.is_csr && !inst_is_vset(mems_ctrl) && !inst_is_vint(mems_ctrl);
	assign wbs_forward_valid =
		wbs_valid &&
		wbs_ctrl.rwb_en &&
		!wbq_rdata.raise_trap;
	assign exs_rs1_mem_match = mems_valid && mems_ctrl.rwb_en && (mems_rd_addr != 5'd0) && (mems_rd_addr == exs_rs1_addr);
	assign exs_rs2_mem_match = mems_valid && mems_ctrl.rwb_en && (mems_rd_addr != 5'd0) && (mems_rd_addr == exs_rs2_addr);
	assign exs_rs1_wb_match = wbs_valid && wbs_ctrl.rwb_en && (wbs_rd_addr != 5'd0) && (wbs_rd_addr == exs_rs1_addr);
	assign exs_rs2_wb_match = wbs_valid && wbs_ctrl.rwb_en && (wbs_rd_addr != 5'd0) && (wbs_rd_addr == exs_rs2_addr);
	assign exs_rs1_mem_forward = exs_rs1_mem_match && mems_forward_valid;
	assign exs_rs2_mem_forward = exs_rs2_mem_match && mems_forward_valid;
	assign exs_rs1_wb_forward = exs_rs1_wb_match && wbs_forward_valid;
	assign exs_rs2_wb_forward = exs_rs2_wb_match && wbs_forward_valid;
	assign exs_mem_data_hazard =
		(exs_rs1_mem_match && !exs_rs1_mem_forward) ||
		(exs_rs2_mem_match && !exs_rs2_mem_forward);
	assign exs_wb_data_hazard =
		(exs_rs1_wb_match && !exs_rs1_wb_forward) ||
		(exs_rs2_wb_match && !exs_rs2_wb_forward);
	assign exs_data_hazard = exs_mem_data_hazard || exs_wb_data_hazard;

	always_comb begin
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		if (fp_writes_gpr(mems_ctrl.fp_op)) begin
			mems_forward_data = mems_fp_xdata;
		end else
`endif
		if (mems_ctrl.is_lui) begin
			mems_forward_data = memq_rdata.imm;
		end else if (mems_ctrl.is_jump) begin
			mems_forward_data = mems_pc + (mems_ctrl.is_rvc ? Addr'(2) : Addr'(4));
		end else begin
			mems_forward_data = memq_rdata.alu_result;
		end
	end

	always_comb begin
		exs_rs1_forwarded_data = exs_rs1_data;
		exs_rs2_forwarded_data = exs_rs2_data;

		if (exs_rs1_mem_forward) begin
			exs_rs1_forwarded_data = mems_forward_data;
		end else if (exs_rs1_wb_forward) begin
			exs_rs1_forwarded_data = wbs_wb_data;
		end

		if (exs_rs2_mem_forward) begin
			exs_rs2_forwarded_data = mems_forward_data;
		end else if (exs_rs2_wb_forward) begin
			exs_rs2_forwarded_data = wbs_wb_data;
		end
	end
	//ALU

	UIntX exs_op1,exs_op2,exs_alu_result;

	always_comb begin
		case (exs_ctrl.itype)
			INST_R, INST_B: begin
				exs_op1 = exs_rs1_forwarded_data;
				exs_op2 = exs_rs2_forwarded_data;
			end
			INST_I, INST_S: begin
				exs_op1 = exs_rs1_forwarded_data;
				exs_op2 = exs_imm;
			end
			INST_U, INST_J: begin
				exs_op1 = exs_pc;
				exs_op2 = exs_imm;
			end
			default: begin
				exs_op1 = 'x;
				exs_op2 = 'x;
			end
		endcase
	end

	alu alum (
		.ctrl (exs_ctrl),
		.op1  (exs_op1),
		.op2  (exs_op2),
		.result(exs_alu_result)
	);


	logic exs_muldiv_valid;
	assign exs_muldiv_valid = exs_valid && exs_ctrl.is_muldiv && !exs_data_hazard && !exs_muldiv_is_requested;
	logic exs_muldiv_ready;
	logic exs_muldiv_rvalid;
	UIntX exs_muldiv_result;
	logic exs_muldiv_accept;


	muldivunit mdu (
		.clk    (clk),
		.rst    (rst),
		.valid  (exs_muldiv_valid),
		.ready  (exs_muldiv_ready),
		.funct3 (exs_ctrl.funct3),
		.is_op32(exs_ctrl.is_op32),
		.op1    (exs_op1),
		.op2    (exs_op2),
		.rvalid (exs_muldiv_rvalid),
		.result (exs_muldiv_result)
	);


	logic exs_muldiv_is_requested;
	assign exs_muldiv_accept = exs_muldiv_valid && exs_muldiv_ready;

	always_ff @(posedge clk or negedge rst) begin
		if (!rst) begin
			exs_muldiv_is_requested <= 1'b0;
		end else begin
			// 次のステージに遷移
			if (exq_rvalid && exq_rready) begin
				exs_muldiv_is_requested <= 1'b0;
			end else begin
				// muldivunit にリクエストしたか判定
				if (exs_muldiv_accept) begin
					exs_muldiv_is_requested <= 1'b1;
				end
			end
		end
	end

	logic exs_muldiv_rvalided;
	logic exs_muldiv_stall;

	assign exs_muldiv_stall =
		exs_valid &&
		exs_ctrl.is_muldiv &&
		(!exs_muldiv_is_requested || (!exs_muldiv_rvalid && !exs_muldiv_rvalided));

	always_ff @(posedge clk or negedge rst) begin
		if (!rst) begin
			exs_muldiv_rvalided <= 1'b0;
		end else begin
			// 次のステージに遷移
			if (exq_rvalid && exq_rready) begin
				exs_muldiv_rvalided <= 1'b0;
			end else if (exs_muldiv_is_requested) begin
				// muldivunitの処理が完了していたら1にする
				exs_muldiv_rvalided <= exs_muldiv_rvalided | exs_muldiv_rvalid;
			end
		end
	end


	logic exs_brunit_take;
	brunit bru(
		.funct3(exs_ctrl.funct3),
		.op1(exs_op1),
		.op2(exs_op2),
		.take(exs_brunit_take)
	);

	logic exs_stall;
	assign exs_stall = exs_data_hazard || exs_muldiv_stall;

		logic instruction_address_misaligned;
		Addr memaddr;

		UIntX pmpcfg0_value;
		UIntX pmpaddr0_value;
		UIntX pmpaddr1_value;
		UIntX pmpaddr2_value;
		UIntX pmpaddr3_value;
		UIntX pmpaddr4_value;
		UIntX pmpaddr5_value;
		UIntX pmpaddr6_value;
		UIntX pmpaddr7_value;
		// PMP entries decoded once and shared by every pmp_checker
		PmpRegion [7:0] pmp_regions;
		UIntX satp_value;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
		UIntX hgatp_data_value;
`endif
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
		logic guest_data_translation_flush;
`endif
`ifdef SVCPU_EXPERIMENTAL_SSCOFPMF
		logic hpm_current_guest;
`endif
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		logic data_pbmte;
`endif
		logic sstatus_sum;
		logic sstatus_mxr;
			PrivMode csru_priv_mode;
			PrivMode csru_mem_priv_mode;
			UIntX csru_rdata;
			logic csru_raise_trap;
			Addr csru_trap_vector;
			logic csru_trap_return;
			logic csru_trap_interrupt;
			CsrCause csru_trap_cause;
			UInt64 minstret, minstret_plus_one, minstret_at_mem;
			logic minstret_wen;
			UInt64 minstret_wdata;
			UInt64 debug_cycle;
			UInt64 strsize_trace_count;
			UInt64 strsize_muldiv_trace_count;
			UInt64 perf_retired;
			UInt64 perf_commit_cycle;
			UInt64 perf_no_commit_cycle;
			UInt64 perf_ifetch_stall_cycle;
			UInt64 perf_data_hazard_cycle;
			UInt64 perf_muldiv_stall_cycle;
			UInt64 perf_mem_stall_cycle;
			UInt64 perf_other_stall_cycle;
			UInt64 perf_ifetch_active_cycle;
			UInt64 perf_data_hazard_active_cycle;
			UInt64 perf_muldiv_active_cycle;
			UInt64 perf_mem_active_cycle;
			UInt64 perf_branch_count;
			UInt64 perf_branch_taken_count;
			UInt64 perf_control_flush_count;
			UInt64 perf_control_branch_count;
			UInt64 perf_control_jal_count;
			UInt64 perf_control_jalr_count;
			UInt64 perf_control_trap_count;
			UInt64 perf_control_return_count;
			UInt64 perf_control_satp_count;
			UInt64 perf_control_sfence_count;
			UInt64 perf_control_other_count;
			UInt64 perf_bpred_pred_count;
			UInt64 perf_bpred_hit_count;
			UInt64 perf_bpred_miss_count;
			UInt64 perf_btb_jalr_count;
			UInt64 perf_btb_jalr_hit_count;
			UInt64 perf_btb_jalr_miss_count;
			UInt64 perf_jalr_call_count;
			UInt64 perf_jalr_return_count;
			UInt64 perf_jalr_other_count;
			UInt64 perf_ras_return_count;
			UInt64 perf_ras_hit_count;
			UInt64 perf_ras_miss_count;
			UInt64 perf_ras_fallback_btb_count;
			UInt64 perf_trap_flush_count;
			UInt64 perf_load_count;
			UInt64 perf_store_count;
			UInt64 perf_ibus_req_count;
			UInt64 perf_dbus_req_count;

		assign memaddr = exs_ctrl.is_amo ? exs_rs1_forwarded_data : exs_alu_result;
		assign pmp_priv_mode = csru_priv_mode;
		assign pmpcfg0_fetch_value = pmpcfg0_value;
		assign pmp_regions_fetch_value = pmp_regions;
		pmp_region_decode pmp_decode (
			.pmpcfg0(pmpcfg0_value),
			.pmpaddr0(pmpaddr0_value),
			.pmpaddr1(pmpaddr1_value),
			.pmpaddr2(pmpaddr2_value),
			.pmpaddr3(pmpaddr3_value),
			.pmpaddr4(pmpaddr4_value),
			.pmpaddr5(pmpaddr5_value),
			.pmpaddr6(pmpaddr6_value),
			.pmpaddr7(pmpaddr7_value),
			.regions(pmp_regions)
		);
`ifndef SVCPU_EXPERIMENTAL_H_VS_SV39
		assign satp_fetch_value = satp_value;
`endif
		assign sstatus_sum_fetch_value = sstatus_sum;
		assign sstatus_mxr_fetch_value = sstatus_mxr;

		always_comb begin
		//EX-> MEM
		exq_rready  = memq_wready && !exs_stall;
		memq_wvalid = exq_rvalid && !exs_stall;
		memq_wdata.addr = exq_rdata.addr;
		memq_wdata.bits = exq_rdata.bits;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		memq_wdata.rvc_bits = exq_rdata.rvc_bits;
`endif
		memq_wdata.ctrl = exq_rdata.ctrl;
		memq_wdata.imm = exq_rdata.imm;
		memq_wdata.predicted_taken = exq_rdata.predicted_taken;
		memq_wdata.predicted_next_pc = exq_rdata.predicted_next_pc;
		memq_wdata.predicted_from_btb = exq_rdata.predicted_from_btb;
		memq_wdata.predicted_from_ras = exq_rdata.predicted_from_ras;
		memq_wdata.rs1_addr = exs_rs1_addr;
		memq_wdata.rs1_data = exs_rs1_forwarded_data;
		memq_wdata.rs2_data = exs_rs2_forwarded_data;
		memq_wdata.alu_result = (exs_ctrl.is_muldiv) ? exs_muldiv_result : exs_alu_result;
		memq_wdata.br_taken = exs_ctrl.is_jump || inst_is_br(exs_ctrl) && exs_brunit_take;
		memq_wdata.jump_addr = (inst_is_br(exs_ctrl)) ? exs_pc + exs_imm : exs_alu_result & ~1;
			// exception
			instruction_address_misaligned = (IALIGN == 32 && memq_wdata.br_taken && memq_wdata.jump_addr[1:0] != 2'b00);
			memq_wdata.expt = exq_rdata.expt;
			if (!memq_wdata.expt.valid)begin
				if ( instruction_address_misaligned)begin
					memq_wdata.expt.valid = 1;
					memq_wdata.expt.cause = INSTRUCTION_ADDRESS_MISALIGNED;
					memq_wdata.expt.value = memq_wdata.jump_addr;
				end
			end
		end


	// Bus-lane mask used by AMO retire tracing.  AMOs are naturally aligned, so
	// representing their write value in bus lanes remains unambiguous.
	function automatic logic [7:0] retire_store_mask(
		input logic [2:0] funct3,
		input Addr addr
	);
		logic [7:0] base_mask;
		begin
			case (funct3)
				3'b000: base_mask = 8'h01; // SB
				3'b001: base_mask = 8'h03; // SH
				3'b010: base_mask = 8'h0f; // SW / AMO.W
				3'b011: base_mask = 8'hff; // SD / AMO.D
				default: base_mask = 8'h00;
			endcase
			retire_store_mask = base_mask << addr[2:0];
		end
	endfunction

	// Bus-lane-aligned data used by existing AMO tracing.
	function automatic UIntX retire_store_data(
		input logic [2:0] funct3,
		input Addr addr,
		input UIntX rs2_data
	);
		UIntX narrowed_data;
		begin
			case (funct3)
				3'b000: narrowed_data = UIntX'(rs2_data[7:0]);
				3'b001: narrowed_data = UIntX'(rs2_data[15:0]);
				3'b010: narrowed_data = UIntX'(rs2_data[31:0]);
				3'b011: narrowed_data = rs2_data;
				default: narrowed_data = UIntX'(0);
			endcase
			retire_store_data = narrowed_data << (addr[2:0] * 8);
		end
	endfunction

	// Architectural store-size mask for lockstep retirement.
	//
	// Unlike a bus byte-enable mask, this mask is intentionally NOT shifted by
	// addr[2:0].  A misaligned store may cross an 8-byte bus boundary (for
	// example SD at address ...001).  Encoding that access as an 8-bit
	// lane-aligned mask would truncate one or more bytes.  Lockstep needs the
	// instruction's architectural access size, not the first physical bus beat.
	function automatic logic [7:0] retire_arch_store_mask(
		input logic [2:0] funct3
	);
		begin
			case (funct3)
				3'b000: retire_arch_store_mask = 8'h01; // SB
				3'b001: retire_arch_store_mask = 8'h03; // SH
				3'b010: retire_arch_store_mask = 8'h0f; // SW
				3'b011: retire_arch_store_mask = 8'hff; // SD
				default: retire_arch_store_mask = 8'h00;
			endcase
		end
	endfunction

	// Architectural store value for lockstep retirement.
	//
	// This is the unshifted rs2 value narrowed to the instruction width.  The
	// exact virtual address is already carried separately in mem_addr.
	function automatic UIntX retire_arch_store_data(
		input logic [2:0] funct3,
		input UIntX rs2_data
	);
		begin
			case (funct3)
				3'b000: retire_arch_store_data = UIntX'(rs2_data[7:0]);
				3'b001: retire_arch_store_data = UIntX'(rs2_data[15:0]);
				3'b010: retire_arch_store_data = UIntX'(rs2_data[31:0]);
				3'b011: retire_arch_store_data = rs2_data;
				default: retire_arch_store_data = UIntX'(0);
			endcase
		end
	endfunction

	////////////MEM Stage ////////////////

	logic mems_is_new;
	logic mems_valid;
	assign mems_valid = memq_rvalid;
	logic mems_fp_iter_wait;
`ifndef SVCPU_EXPERIMENTAL_FP_ARITH
	assign mems_fp_iter_wait = 1'b0;
`endif
	Addr mems_pc;
	assign mems_pc = memq_rdata.addr;
	Inst mems_inst_bits;
	assign mems_inst_bits = memq_rdata.bits;
	assign mems_ctrl = memq_rdata.ctrl;
	assign mems_expt = memq_rdata.expt;
	logic[4:0] mems_rd_addr;
	assign mems_rd_addr = mems_inst_bits[11:7];

`ifdef SVCPU_EXPERIMENTAL_FP_STATE
	// Access FP state at the in-order MEM acceptance boundary, shared with
	// CSR effects. A trapped or flushed instruction must not update this bank.
	// FP register contents are unspecified at reset and f0 is writable.
	UInt64 fp_regfile [0:31];
	UInt64 mems_fp_raw, mems_fp_write_src, mems_fp_fdata;
	UIntX mems_fp_xdata;
	logic mems_fp_accept, mems_fp_write_commit;
	assign mems_fp_raw = fp_regfile[fp_is_store(mems_ctrl.fp_op)
		? mems_inst_bits[24:20] : mems_inst_bits[19:15]];
	assign mems_fp_xdata =
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
		fp_is_to_int(mems_ctrl.fp_op) ? mems_fp_cvt_result :
		(fp_is_cmp(mems_ctrl.fp_op) || fp_is_class(mems_ctrl.fp_op)) ? UIntX'(mems_fp_int_result) :
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
		(mems_ctrl.fp_op == FP_FMV_X_H) ? {{48{mems_fp_raw[15]}}, mems_fp_raw[15:0]} :
`endif
		(mems_ctrl.fp_op == FP_FMV_X_W)
		? {{32{mems_fp_raw[31]}}, mems_fp_raw[31:0]} : mems_fp_raw;
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
	// Read operands at the same in-order boundary that writes them. Older FP
	// results are already visible here even for back-to-back dependent ops.
	UInt64 mems_fp_arith;
	logic [9:0] mems_fp_int_result;
	logic [2:0] mems_fp_rm;
	logic [4:0] mems_fp_flags, mems_fp_fflags_set, mems_fp_iter_flags, mems_fp_cvt_flags;
	logic mems_fp_iter_selected, mems_fp_iter_done;
	UInt64 mems_fp_iter_result;
	UInt64 mems_fp_cvt_result;
`ifdef SVCPU_EXPERIMENTAL_ZFA
	logic mems_zfa_immediate, mems_zfa_selected, mems_fp_single;
	logic [31:0] mems_zfa_single_src, mems_zfa_single_result;
	logic [63:0] mems_zfa_double_result, mems_zfa_result;
	logic [4:0] mems_zfa_single_flags, mems_zfa_double_flags;
	assign mems_fp_single = fp_is_single(mems_ctrl.fp_op);
	assign mems_zfa_immediate = fp_is_imm(mems_ctrl.fp_op);
	assign mems_zfa_selected = mems_zfa_immediate || fp_is_round(mems_ctrl.fp_op);
	assign mems_zfa_single_src = (&mems_fp_raw[63:32]) ? mems_fp_raw[31:0] : 32'h7fc0_0000;
	fp_zfa_round #(.EW(8), .FRAC(23)) zfa_single (
		.a(mems_zfa_single_src), .rm(mems_fp_rm), .immediate_index(mems_inst_bits[19:15]),
		.immediate(mems_zfa_immediate), .exact(mems_inst_bits[20]),
		.result(mems_zfa_single_result), .flags(mems_zfa_single_flags)
	);
	fp_zfa_round #(.EW(11), .FRAC(52)) zfa_double (
		.a(mems_fp_raw), .rm(mems_fp_rm), .immediate_index(mems_inst_bits[19:15]),
		.immediate(mems_zfa_immediate), .exact(mems_inst_bits[20]),
		.result(mems_zfa_double_result), .flags(mems_zfa_double_flags)
	);
	assign mems_zfa_result = mems_fp_single ?
		{32'hffff_ffff, mems_zfa_single_result} : mems_zfa_double_result;
`endif

	// An interrupt can win before launch (mems_is_new). A started operation
	// stays at the head of MEM until done. Exception/trap takes priority over
	// the wait so a non-executing instruction never blocks the pipeline.
	assign mems_fp_iter_selected = mems_valid && fp_is_iterative(mems_ctrl.fp_op);
	assign mems_fp_iter_wait = mems_fp_iter_selected && !csru_raise_trap && !mems_fp_iter_done;
	fp_divsqrt fpu_iterative (
		.clk, .rst,
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		.req_valid((mems_fp_iter_selected && !csru_raise_trap) || vector_fp_iter_req),
		.consume((mems_fp_accept && mems_fp_iter_selected) || vector_fp_iter_consume),
		.single_precision(vector_fp_iter ? vector_fp_single : fp_is_single(mems_ctrl.fp_op)),
		.sqrt_op(vector_fp_iter ? vector_fp_funct == 6'h13 : fp_is_sqrt(mems_ctrl.fp_op)),
		.a(vector_fp_iter ? (vector_fp_funct == 6'h21 ? vector_fp_second : vector_fp_lhs) : mems_fp_raw),
		.b(vector_fp_iter ? (vector_fp_funct == 6'h21 ? vector_fp_lhs : vector_fp_second) :
			fp_regfile[mems_inst_bits[24:20]]),
`else
		.req_valid(mems_fp_iter_selected && !csru_raise_trap),
		.consume(mems_fp_accept && mems_fp_iter_selected),
		.single_precision(fp_is_single(mems_ctrl.fp_op)),
		.sqrt_op(fp_is_sqrt(mems_ctrl.fp_op)),
		.a(mems_fp_raw), .b(fp_regfile[mems_inst_bits[24:20]]),
`endif
		.cancel(csru_raise_trap), .rm(mems_fp_rm),
		.done(mems_fp_iter_done), .result(mems_fp_iter_result), .flags(mems_fp_iter_flags)
	);

	assign mems_fp_fflags_set =
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		mems_vector_commit && mems_vector_fp ? vector_fp_flags :
`endif
		(mems_fp_accept && fp_uses_fpu(mems_ctrl.fp_op))
		? (
`ifdef SVCPU_EXPERIMENTAL_ZFA
		   mems_zfa_selected ? (mems_fp_single ? mems_zfa_single_flags : mems_zfa_double_flags) :
`endif
		   mems_fp_iter_selected ? mems_fp_iter_flags :
		   fp_is_convert(mems_ctrl.fp_op) ? mems_fp_cvt_flags : mems_fp_flags)
		: '0;
	fp_convert fpu_convert (
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		.fp_src(vector_fp_cvt || vector_fp_widen_lhs ? vector_fp_lhs : mems_fp_raw),
		.single_precision(vector_fp_cvt ? vector_fp_cvt_single : !vector_fp_widen_lhs && fp_is_single(mems_ctrl.fp_op)),
		.int_src(vector_fp_cvt ? vector_fp_lhs : memq_rdata.rs1_data),
		.to_int(vector_fp_cvt ? vector_fp_to_int : fp_is_to_int(mems_ctrl.fp_op)),
		.from_int(vector_fp_cvt ? vector_fp_from_int : fp_is_from_int(mems_ctrl.fp_op)),
		.int_unsigned(vector_fp_cvt ? !vector_fp_cvt_subop[0] : mems_inst_bits[20]),
		.int_long(vector_fp_cvt ? vector_fp_int_long : mems_inst_bits[21]),
		.int_short(vector_fp_cvt && vector_fp_int_short),
`else
		.fp_src(mems_fp_raw),
		.single_precision(fp_is_single(mems_ctrl.fp_op)),
		.int_src(memq_rdata.rs1_data),
		.to_int(fp_is_to_int(mems_ctrl.fp_op)), .from_int(fp_is_from_int(mems_ctrl.fp_op)),
		.int_unsigned(mems_inst_bits[20]), .int_long(mems_inst_bits[21]),
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		.from_half(vector_fp_cvt ? (vector_fp_cvt_sew16 && vector_fp_cvt_subop == 5'h0c) :
			fp_cvt_from_half(mems_ctrl.fp_op)),
		.to_half(vector_fp_cvt ? (vector_fp_cvt_sew16 && vector_fp_cvt_subop == 5'h14) :
			fp_cvt_to_half(mems_ctrl.fp_op)),
`else
		.from_half(fp_cvt_from_half(mems_ctrl.fp_op)), .to_half(fp_cvt_to_half(mems_ctrl.fp_op)),
`endif
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFA
		.modular_word(mems_ctrl.fp_op == FP_FCVTMOD_W_D),
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		.rm(vector_fp_cvt ? vector_fp_cvt_rm : mems_fp_rm),
`else
		.rm(mems_fp_rm),
`endif
		.result(mems_fp_cvt_result), .flags(mems_fp_cvt_flags)
	);
	// Vector and scalar execution serialize at MEM, so both can use this
	// instance. The vector sequencer presents exactly one lane per cycle.
	UInt64 fpu_a, fpu_b, fpu_c;
	logic fpu_single, fpu_subtract, fpu_multiply, fpu_fused;
	logic fpu_sign, fpu_minmax, fpu_compare, fpu_class;
	logic [1:0] fpu_fma_signs;
	logic [2:0] fpu_subop;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
	wire vector_fp_cvt = mems_ctrl.vector_int_op == VINT_FP_CVT;
	wire [4:0] vector_fp_cvt_subop = mems_inst_bits[19:15];
	wire vector_fp_cvt_wide = vector_fp_cvt_subop[4:3] == 2'b01;
	wire vector_fp_cvt_narrow = vector_fp_cvt_subop[4:3] == 2'b10;
	logic vector_fp_cvt_sew16;
	wire vector_fp_to_int = vector_fp_cvt_subop[2] == vector_fp_cvt_subop[1];
	wire vector_fp_from_int = vector_fp_cvt_subop[2:1] == 2'b01;
	// 'single' selects the FP input for to_int and the FP output for from_int.
	wire vector_fp_cvt_single = vector_fp_to_int ?
		(vector_fp_cvt_narrow ? vector_fp_cvt_sew16 : vector_fp_single) :
		vector_fp_from_int ? (vector_fp_cvt_wide ? vector_fp_cvt_sew16 : vector_fp_cvt_narrow || vector_fp_single) :
		(vector_fp_cvt_sew16 || vector_fp_cvt_narrow);
	wire vector_fp_int_short = vector_fp_cvt_sew16 &&
		((vector_fp_to_int && vector_fp_cvt_narrow) || (vector_fp_from_int && vector_fp_cvt_wide));
	wire vector_fp_int_long = (vector_fp_cvt_wide || vector_fp_cvt_narrow) ?
		vector_fp_single && ((vector_fp_to_int && vector_fp_cvt_wide) || (vector_fp_from_int && vector_fp_cvt_narrow)) :
		!vector_fp_single && !vector_fp_cvt_sew16;
	wire [2:0] vector_fp_cvt_rm =
		vector_fp_cvt_subop == 5'h15 ? 3'd6 : // HardFloat round-to-odd
		vector_fp_cvt_subop[2:1] == 2'b11 ? 3'd1 : mems_fp_rm;

	wire vector_fp_iter = mems_ctrl.vector_int_op == VINT_FP_ITER;
	logic vector_fp_iter_req, vector_fp_iter_consume;
	wire vector_fp_cmp = mems_ctrl.vector_int_op == VINT_FP_CMP;
	wire vector_fp_reduce = mems_ctrl.vector_int_op == VINT_FP_REDUCE;
	wire vector_fp_estimate = mems_ctrl.vector_int_op == VINT_FP_ESTIMATE;
	wire vector_fp_wide = mems_ctrl.vector_int_op == VINT_FP_WIDE;
	wire mems_vector_fp = mems_ctrl.vector_int_op == VINT_FP || vector_fp_cvt || vector_fp_iter ||
		vector_fp_cmp || vector_fp_reduce || vector_fp_wide || vector_fp_estimate;
	wire [5:0] vector_fp_funct = mems_inst_bits[31:26];
	wire vector_fp_red_wide = vector_fp_reduce && vector_fp_funct[5:4] == 2'b11;
	wire vector_fp_wide_vs2 = vector_fp_funct inside {6'h34, 6'h36};
	wire vector_fp_widen_lhs = vector_fp_red_wide || (vector_fp_wide && !vector_fp_wide_vs2);
	wire vector_fp_reverse_sub = vector_fp_funct == 6'h27;
	wire vector_fp_reverse = vector_fp_reverse_sub || (vector_fp_cmp && vector_fp_funct inside {6'h1d, 6'h1f});
	wire vector_fp_fused = vector_fp_funct[5:3] == 3'b101 ||
		(vector_fp_wide && vector_fp_funct[5:2] == 4'b1111);
	wire vector_fp_dest_factor = vector_fp_fused && !vector_fp_funct[2];
	wire vector_fp_class = mems_ctrl.vector_int_op == VINT_FP && vector_fp_funct == 6'h13;
	wire vector_fp_equal = vector_fp_funct inside {6'h18, 6'h1c};
	logic vector_fp_single;
	UInt64 vector_fp_lhs, vector_fp_rhs, vector_fp_old_dest, vector_fp_accumulator;
	logic [4:0] vector_fp_flags, vector_fp_estimate_flags;
	UInt64 vector_fp_estimate_result;
	fp_estimate estimate (
		.operand(vector_fp_lhs), .single_precision(vector_fp_single),
		.rsqrt(!mems_inst_bits[15]), .rm(mems_fp_rm),
		.result(vector_fp_estimate_result), .flags(vector_fp_estimate_flags)
	);
	wire UInt64 vector_fp_second = mems_inst_bits[14] ?
		fp_regfile[mems_inst_bits[19:15]] : vector_fp_rhs;
	// Reuse the scalar converter for the first narrow source. The second
	// source needs only the exact S-to-D conversion, not a second full FPU.
	UInt64 vector_fp_second_wide;
	logic [4:0] vector_fp_second_flags;
	logic [32:0] vector_fp_second_rec_s;
	logic [64:0] vector_fp_second_rec_d;
	wire [31:0] vector_fp_second_s = (&vector_fp_second[63:32]) ?
		vector_fp_second[31:0] : 32'h7fc0_0000;
	fNToRecFN #(8, 24) vector_fp_second_decode (.in(vector_fp_second_s), .out(vector_fp_second_rec_s));
	recFNToRecFN #(8, 24, 11, 53) vector_fp_second_widen (
		.control(1'b1), .in(vector_fp_second_rec_s), .roundingMode(3'b000),
		.out(vector_fp_second_rec_d), .exceptionFlags(vector_fp_second_flags)
	);
	recFNToFN #(11, 53) vector_fp_second_encode (.in(vector_fp_second_rec_d), .out(vector_fp_second_wide));
`endif
	always_comb begin
		fpu_a = mems_fp_raw;
		fpu_b = fp_regfile[mems_inst_bits[24:20]];
		fpu_c = fp_regfile[mems_inst_bits[31:27]];
		fpu_single = fp_is_single(mems_ctrl.fp_op);
		fpu_subtract = mems_ctrl.fp_op inside {FP_FSUB_S, FP_FSUB_D};
		fpu_multiply = fp_is_multiply(mems_ctrl.fp_op);
		fpu_fused = fp_is_fused(mems_ctrl.fp_op);
		fpu_fma_signs = fp_fma_signs(mems_ctrl.fp_op);
		fpu_sign = fp_is_sign(mems_ctrl.fp_op);
		fpu_minmax = fp_is_minmax(mems_ctrl.fp_op);
		fpu_compare = fp_is_cmp(mems_ctrl.fp_op);
		fpu_class = fp_is_class(mems_ctrl.fp_op);
		fpu_subop = mems_ctrl.funct3;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		if (mems_vector_fp) begin
			fpu_a = vector_fp_reverse ? vector_fp_second :
				(vector_fp_dest_factor ? vector_fp_old_dest : vector_fp_lhs);
			fpu_b = vector_fp_reverse ? vector_fp_lhs : vector_fp_second;
			fpu_c = vector_fp_dest_factor ? vector_fp_lhs : vector_fp_old_dest;
			fpu_single = vector_fp_single;
			fpu_subtract = vector_fp_funct == 6'h02 || vector_fp_reverse_sub;
			fpu_multiply = vector_fp_funct == 6'h24;
			fpu_fused = vector_fp_fused;
			fpu_fma_signs = {vector_fp_funct[0], vector_fp_funct[1] ^ vector_fp_funct[0]};
			fpu_sign = vector_fp_funct inside {6'h08, 6'h09, 6'h0a};
			fpu_minmax = vector_fp_funct inside {6'h04, 6'h06};
			fpu_compare = vector_fp_cmp;
			fpu_class = vector_fp_class;
			fpu_subop = fpu_minmax ? {2'b0, vector_fp_funct[1]} : {1'b0, vector_fp_funct[1:0]};
			if (vector_fp_wide) begin
				fpu_a = vector_fp_wide_vs2 ? vector_fp_lhs : mems_fp_cvt_result;
				fpu_b = vector_fp_second_wide;
				fpu_single = 1'b0;
				fpu_subtract = vector_fp_funct inside {6'h32, 6'h36};
				fpu_multiply = vector_fp_funct == 6'h38;
			end else if (vector_fp_cmp) begin
				// EQ/NE use the quiet scalar equality compare. GT/GE swap inputs.
				fpu_subop = vector_fp_equal ? 3'd2 : 3'(vector_fp_funct inside {6'h1b, 6'h1d});
			end else if (vector_fp_reduce) begin
				fpu_a = vector_fp_accumulator;
				fpu_b = vector_fp_red_wide ? mems_fp_cvt_result : vector_fp_lhs;
				fpu_single = vector_fp_single && !vector_fp_red_wide;
				fpu_minmax = vector_fp_funct inside {6'h05, 6'h07};
				fpu_subop = {2'b0, vector_fp_funct[1]};
			end
		end
`endif
	end
	fp_arith fpu (
		.a(fpu_a), .b(fpu_b), .c(fpu_c), .single_precision(fpu_single),
		.subtract(fpu_subtract), .multiply(fpu_multiply), .fused(fpu_fused),
		.fma_signs(fpu_fma_signs), .sign_inject(fpu_sign), .minmax(fpu_minmax),
		.compare(fpu_compare), .classify(fpu_class), .subop(fpu_subop),
		.rm(mems_fp_rm), .result(mems_fp_arith), .int_result(mems_fp_int_result),
		.flags(mems_fp_flags)
	);
`endif
	assign mems_fp_write_src =
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
`ifdef SVCPU_EXPERIMENTAL_ZFA
		mems_zfa_selected ? mems_zfa_result :
`endif
		mems_fp_iter_selected ? mems_fp_iter_result :
		fp_is_convert(mems_ctrl.fp_op) ? mems_fp_cvt_result :
		fp_uses_fpu(mems_ctrl.fp_op) ? mems_fp_arith :
`endif
		fp_is_load(mems_ctrl.fp_op) ? memu_rdata : memq_rdata.rs1_data;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
	wire mems_vector_fp_extract = mems_ctrl.vector_int_op == VINT_FP_SCALAR && !mems_inst_bits[14];
`endif
	assign mems_fp_fdata =
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		mems_vector_fp_extract ? UInt64'(vector_scalar_result) :
`endif
`ifdef SVCPU_EXPERIMENTAL_ZFHMIN
		(mems_ctrl.fp_op == FP_FMV_H_X || mems_ctrl.fp_op == FP_FLH)
		? {48'hffff_ffff_ffff, mems_fp_write_src[15:0]} :
`endif
		(mems_ctrl.fp_op == FP_FMV_W_X || mems_ctrl.fp_op == FP_FLW)
		? {32'hffff_ffff, mems_fp_write_src[31:0]} : mems_fp_write_src;
	assign mems_fp_accept = wbq_wvalid && wbq_wready && !csru_raise_trap;
	assign mems_fp_write_commit =
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		(mems_vector_commit && mems_vector_fp_extract) ||
`endif
		(mems_fp_accept && fp_writes_fpr(mems_ctrl.fp_op));
	always_ff @(posedge clk) begin
		if (rst && mems_fp_write_commit)
			fp_regfile[mems_rd_addr] <= mems_fp_fdata;
	end
`endif

	logic mems_satp_access;
	logic mems_sfence_vma;
	logic mems_fence_i;
	logic mems_fence;
	logic mems_fence_wait;
	logic mems_fence_i_fire;   // fence.i completes this cycle (exactly once)
`ifdef SVCPU_FPGA_DEBUG
	logic [2:0] csru_debug_irq_flags;
`endif
`ifdef SVCPU_EXPERIMENTAL_ZAWRS
	// WRS.STO resumes after 16 MEM wait cycles. WRS.NTO has no short
	// timeout, but TW may force a trap after 128 cycles out of M-mode.
	localparam logic [7:0] WRS_SHORT = 8'd16, WRS_TW_BOUND = 8'd128;
	logic [7:0] wrs_age;
	logic csru_wrs_pending;
	wire mems_wrs = inst_is_wrs(mems_inst_bits);
	wire wrs_nto = mems_wrs && !mems_inst_bits[24];
	wire wrs_can_resume = !amo_reservation_valid || csru_wrs_pending;
	wire wrs_tw_timeout = wrs_nto && !wrs_can_resume && wrs_age == WRS_TW_BOUND;
	wire mems_wrs_wait = mems_valid && mems_wrs && !wrs_can_resume &&
		(wrs_nto || wrs_age < WRS_SHORT) && !csru_raise_trap && !mems_expt.valid;
	always_ff @(posedge clk or negedge rst) begin
		if (!rst) wrs_age <= '0;
		else if (!mems_valid || !mems_wrs || memq_rready) wrs_age <= '0;
		else if (mems_wrs_wait && wrs_age < WRS_TW_BOUND) wrs_age <= wrs_age + 1'b1;
	end
`else
	wire mems_wrs = 1'b0;
	wire mems_wrs_wait = 1'b0;
`endif

`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
	UIntX vector_vtype, vector_scalar_result;
	logic [7:0] vector_vl;
	logic [6:0] vector_vstart;
	logic [1:0] vector_vxrm;
	logic vector_sat_acc;
	logic vector_illegal, vector_done;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
	wire mems_vector_mem = vector_is_memory(mems_ctrl.vector_int_op);
	logic vector_element_request, vector_element_start;
	logic [6:0] vector_element_index;
	logic [1:0] vector_element_width;
	logic vector_trim_pending, vector_element_trim;
	Addr vector_element_addr;
	UIntX vector_store_data;
	InstCtrl vector_element_ctrl;
	always_comb begin
		vector_element_ctrl = '0;
		vector_element_ctrl.funct3 = {1'b0, vector_element_width};
		vector_element_ctrl.is_load = mems_ctrl.vector_int_op == VINT_LOAD;
		vector_element_ctrl.itype = vector_element_ctrl.is_load ? INST_I : INST_S;
	end
`endif
	wire mems_vector_valid = mems_valid && inst_is_vint(mems_ctrl) && !csru_raise_trap;
	wire mems_vector_commit = mems_vector_valid && vector_done && memq_rready;
	wire mems_vector_wait = mems_vector_valid && !vector_done;

	vector_intunit vint(
		.clk(clk),
		.rst(rst),
		.valid(mems_vector_valid),
		.accept(mems_vector_commit),
		.op(mems_ctrl.vector_int_op),
		.bits(mems_inst_bits),
		.scalar(memq_rdata.rs1_data),
		.vtype(vector_vtype),
		.vl(vector_vl),
		.vstart(vector_vstart),
		.vxrm(vector_vxrm),
		.sat_acc(vector_sat_acc),
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		.fp_single(vector_fp_single), .fp_cvt_half(vector_fp_cvt_sew16),
		.fp_lhs(vector_fp_lhs), .fp_rhs(vector_fp_rhs), .fp_old_dest(vector_fp_old_dest),
		.fp_accumulator(vector_fp_accumulator),
		.fp_scalar(fp_regfile[mems_inst_bits[19:15]]),
		.fp_result(vector_fp_iter ? mems_fp_iter_result : vector_fp_cvt ? mems_fp_cvt_result :
			vector_fp_cmp ? {63'b0, mems_fp_int_result[0] ^ (vector_fp_funct == 6'h1c)} :
			vector_fp_estimate ? vector_fp_estimate_result :
			vector_fp_class ? UInt64'(mems_fp_int_result) : mems_fp_arith),
		.fp_lane_flags(vector_fp_iter ? mems_fp_iter_flags : vector_fp_cvt ? mems_fp_cvt_flags :
			vector_fp_estimate ? vector_fp_estimate_flags :
			(mems_fp_flags | (vector_fp_widen_lhs ? mems_fp_cvt_flags : 5'b0) |
				(vector_fp_wide ? vector_fp_second_flags : 5'b0))),
		.fp_flags_acc(vector_fp_flags),
		.fp_iter_req(vector_fp_iter_req), .fp_iter_consume(vector_fp_iter_consume),
		.fp_iter_done(mems_fp_iter_done),
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
		.stride(memq_rdata.rs2_data),
		.element_request(vector_element_request),
		.element_start(vector_element_start),
		.element_index(vector_element_index),
		.element_addr(vector_element_addr),
		.element_width(vector_element_width),
		.element_wdata(vector_store_data),
		.element_rdata(memu_rdata),
		.element_complete(!memu_stall),
		.element_trim(vector_element_trim),
		.trim_pending(vector_trim_pending),
`endif
		.illegal(vector_illegal),
		.done(vector_done),
		.scalar_result(vector_scalar_result)
	);
`else
	wire mems_vector_wait = 1'b0;
`endif

	logic mems_translation_hazard;
	logic mems_translation_flush_wait;
	assign mems_satp_access =
		mems_ctrl.is_csr &&
		(mems_inst_bits[31:20] == SATP
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
		|| mems_inst_bits[31:20] == VSATP
`endif
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
		|| mems_inst_bits[31:20] == HGATP
`endif
		);
	assign mems_sfence_vma = inst_is_sfence_vma(mems_inst_bits) || inst_is_sinval_vma(mems_inst_bits)
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
		|| inst_is_hfence_or_hinval_vvma(mems_inst_bits) || inst_is_hfence_or_hinval_gvma(mems_inst_bits)
`endif
		;
	wire mems_page_fence_drain =
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
		mems_sfence_vma;
`else
		inst_is_sinval_vma(mems_inst_bits);
`endif
	assign mems_fence_i =
		(mems_inst_bits[6:0] == OP_MISC_MEM) &&
		(mems_inst_bits[14:12] == 3'b001);
	assign mems_fence =
		(mems_inst_bits[6:0] == OP_MISC_MEM) &&
		(mems_inst_bits[14:12] == 3'b000);
	assign mems_translation_hazard = mems_satp_access || mems_sfence_vma;
	assign mems_translation_flush_wait =
		mems_valid &&
		mems_translation_hazard &&
		(dcache_flush_busy || (mems_page_fence_drain && !dmem_quiescent)) &&
		!csru_raise_trap;
	assign mems_branch_taken = inst_is_br(mems_ctrl) && memq_rdata.br_taken;

	assign ex_early_jal_pc_next = exs_alu_result;
	assign ex_early_jalr_pc_next = exs_alu_result & ~(Addr'(1));
	assign ex_early_jalr_misaligned =
		IALIGN == 32 &&
		ex_early_jalr_pc_next[1:0] != 2'b00;
	assign ex_early_is_jalr =
		exs_ctrl.is_jump &&
		exs_inst_bits[6:0] == OP_JALR;
	assign ex_early_is_return =
		ex_early_is_jalr &&
		exs_rd_addr == 5'd0 &&
		(exs_rs1_addr == 5'd1 || exs_rs1_addr == 5'd5);
	assign ex_early_is_call =
		exs_ctrl.is_jump &&
		(exs_rd_addr == 5'd1 || exs_rd_addr == 5'd5);
	assign ex_early_branch_pc_next = exs_pc + exs_imm;
	assign ex_early_branch_actual_next_pc =
		ex_early_branch_taken
			? ex_early_branch_pc_next
			: exs_pc + (exs_ctrl.is_rvc ? Addr'(2) : Addr'(4));
	assign ex_early_branch_taken = inst_is_br(exs_ctrl) && exs_brunit_take;
	assign ex_early_branch_misaligned =
		IALIGN == 32 &&
		ex_early_branch_taken &&
		ex_early_branch_pc_next[1:0] != 2'b00;
	assign ex_early_branch_prediction_correct =
		inst_is_br(exs_ctrl) &&
		exs_predicted_taken == ex_early_branch_taken &&
		(!exs_predicted_taken || exs_predicted_next_pc == ex_early_branch_pc_next);
	assign ex_early_jalr_prediction_correct =
		(exs_inst_bits[6:0] == OP_JALR) &&
		exs_predicted_taken &&
		exs_predicted_next_pc == ex_early_jalr_pc_next;
	assign ex_early_jal_redirect =
		exs_valid &&
		exq_rready &&
		!exq_rdata.expt.valid &&
		exs_ctrl.is_jump &&
		(exs_inst_bits[6:0] == OP_JAL) &&
		!mem_control_hazard;
	assign ex_early_jalr_redirect =
		exs_valid &&
		exq_rready &&
		!exq_rdata.expt.valid &&
		exs_ctrl.is_jump &&
		(exs_inst_bits[6:0] == OP_JALR) &&
		!ex_early_jalr_prediction_correct &&
		!ex_early_jalr_misaligned &&
		!mem_control_hazard;
	assign ex_early_branch_redirect =
		exs_valid &&
		exq_rready &&
		!exq_rdata.expt.valid &&
		inst_is_br(exs_ctrl) &&
		!ex_early_branch_prediction_correct &&
		!ex_early_branch_misaligned &&
		!mem_control_hazard;

	assign mem_control_hazard =
		mems_valid &&
		(csru_raise_trap ||
		 (mems_ctrl.is_jump &&
		  (mems_inst_bits[6:0] != OP_JAL) &&
		  (mems_inst_bits[6:0] != OP_JALR)) ||
		 mems_fence_i_fire ||
		 (mems_translation_hazard && !mems_translation_flush_wait && wbq_wready));
	assign control_hazard =
		mem_control_hazard ||
		ex_early_jal_redirect ||
		ex_early_jalr_redirect ||
		ex_early_branch_redirect;
	assign translation_flush_fetch_value =
		mems_valid &&
		mems_translation_hazard &&
		!mems_translation_flush_wait &&
		wbq_wready &&
		!csru_raise_trap &&
		!mems_expt.valid;
	// Fires once: mems_fence_i_fire is true only in the cycle fence.i leaves MEM
	// (it implies the MEM -> WB transfer below), so no is_new gating is needed.
	assign i_membus.fetch_invalidate = mems_fence_i_fire;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	// An I/O fetch may not run ahead of older instructions or posted writes.
	assign pbmt_fetch_ordered = !exq_rvalid && !memq_rvalid && !wbq_rvalid && dmem_quiescent;
`endif
	assign control_hazard_pc_next =
		mem_control_hazard
			? ((csru_raise_trap) ? csru_trap_vector :
			   (mems_translation_hazard || mems_fence_i_fire) ? mems_pc + Addr'(4) :
			   memq_rdata.jump_addr)
			: (ex_early_jal_redirect ? ex_early_jal_pc_next :
			   ex_early_jalr_redirect ? ex_early_jalr_pc_next :
			   ex_early_branch_actual_next_pc);


	always_ff @(posedge clk or negedge rst) begin
		if(!rst)begin
			mems_is_new <= 1'b0;
		end else begin
			if(memq_rvalid)begin
				mems_is_new <= memq_rready;
			end else begin
				mems_is_new <= 1'b1;
			end
		end
	end

		UIntX memu_rdata;
		Addr memu_paddr;
		logic memu_stall;
		ExceptionInfo memu_expt;
		logic [2:0] memu_debug_state;
		logic memu_debug_is_new;
		logic memu_debug_req_wen;
		logic memu_debug_need_translate;
		logic memu_debug_translation_req_valid;
		logic memu_debug_translation_req_ready;
		logic memu_debug_translation_rsp_valid;
		logic memu_debug_translation_mem_valid;
		logic memu_debug_data_mem_rvalid;
		logic memu_debug_bus_valid;
		logic memu_debug_bus_ready;
		logic memu_debug_bus_rvalid;
		logic memu_debug_fast_load_req;
		logic memu_debug_fast_load_valid;
		logic memu_debug_fast_store_req;
		logic memu_debug_fast_store_valid;
		ExceptionInfo csru_expt_info;
		Addr memu_addr;
		UIntX memu_store_data;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		assign memu_store_data = fp_is_store(mems_ctrl.fp_op) ? mems_fp_raw : memq_rdata.rs2_data;
`else
		assign memu_store_data = memq_rdata.rs2_data;
`endif
		Addr memu_addr_raw;
		assign memu_addr_raw =
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
			mems_vector_mem ? vector_element_addr :
`endif
			(mems_ctrl.is_amo || inst_cbo(mems_ctrl) != CBO_NONE
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
			 || mems_ctrl.hyper_mem != HMEM_NONE
`endif
			) ?
			memq_rdata.rs1_data : memq_rdata.alu_result;
`ifdef SVCPU_EXPERIMENTAL_SSNPM
		logic [1:0] mem_pointer_mask;
		// Only the explicit data path is transformed. Sign-extend in
		// Sv39, zero-extend in Bare. Translation still checks canonicality.
		wire pointer_va = satp_value[63:60] == 4'd8;
		always_comb begin
			unique case (mem_pointer_mask)
				2'b10: memu_addr = {{7{pointer_va && memu_addr_raw[56]}}, memu_addr_raw[56:0]};
				2'b11: memu_addr = {{16{pointer_va && memu_addr_raw[47]}}, memu_addr_raw[47:0]};
				default: memu_addr = memu_addr_raw;
			endcase
		end
`else
		assign memu_addr = memu_addr_raw;
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
		// A later synchronous element fault ends a fault-only-first load
		// normally. The sequencer consumes the fault without writing a lane.
		assign vector_element_trim = mems_vector_mem && vector_element_request &&
			vector_is_fof(mems_ctrl.vector_int_op, mems_inst_bits) && vector_element_index != 0 &&
			!mems_expt.valid && memu_expt.valid && memu_expt.cause != BREAKPOINT;
		assign csru_expt_info = mems_expt.valid ? mems_expt : (vector_element_trim ? '0 : memu_expt);
`else
		assign csru_expt_info = mems_expt.valid ? mems_expt : memu_expt;
`endif

		memunit memu (
			.clk    (clk),
			.rst    (rst),
			.valid  (mems_valid && !csru_raise_trap && !mems_expt.valid
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
				&& (!mems_vector_mem || vector_element_request)
`endif
			),
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
			.is_new (mems_vector_mem ? vector_element_start : mems_is_new),
			.ctrl   (mems_vector_mem ? vector_element_ctrl : mems_ctrl),
			.vector_ram_only (mems_vector_mem),
`else
			.is_new (mems_is_new),
			.ctrl   (mems_ctrl),
`endif
				.priv_mode(csru_mem_priv_mode),
			.satp   (satp_value),
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			.hgatp(hgatp_data_value),
			.gstage_mxr(gstage_mxr),
`endif
			.sstatus_sum(sstatus_sum),
			.sstatus_mxr(sstatus_mxr),
			.translation_flush(translation_flush_fetch_value
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
				|| guest_data_translation_flush
`endif
			),
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
			.pbmte(data_pbmte),
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			.gstage_pbmte(gstage_pbmte),
`endif
			.pbmt_uncached(pbmt_data_uncached),
`endif
			.pmpcfg0(pmpcfg0_value),
			.pmp_regions(pmp_regions),
			.mmap_dbg_addr(mmap_dbg_addr),
			.addr   (memu_addr),
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
			.dmem_quiescent(dmem_quiescent),
			.cbo_invalidate(dcache_cbo_invalidate),
`endif
			.rs2    (
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
				mems_vector_mem ? vector_store_data :
`endif
				memu_store_data),
			.rdata  (memu_rdata),
			.paddr  (memu_paddr),
			.stall  (memu_stall),
			.expt   (memu_expt),
			.debug_state(memu_debug_state),
			.debug_is_new(memu_debug_is_new),
			.debug_req_wen(memu_debug_req_wen),
			.debug_need_translate(memu_debug_need_translate),
			.debug_translation_req_valid(memu_debug_translation_req_valid),
			.debug_translation_req_ready(memu_debug_translation_req_ready),
			.debug_translation_rsp_valid(memu_debug_translation_rsp_valid),
			.debug_translation_mem_valid(memu_debug_translation_mem_valid),
			.debug_data_mem_rvalid(memu_debug_data_mem_rvalid),
			.debug_membus_valid(memu_debug_bus_valid),
			.debug_membus_ready(memu_debug_bus_ready),
			.debug_membus_rvalid(memu_debug_bus_rvalid),
			.debug_fast_load_req(memu_debug_fast_load_req),
			.debug_fast_load_valid(memu_debug_fast_load_valid),
			.debug_fast_store_req(memu_debug_fast_store_req),
			.debug_fast_store_valid(memu_debug_fast_store_valid),
			.membus (d_membus)
		);

		csrunit csru(
`ifdef SVCPU_FPGA_DEBUG
		.debug_irq_flags_o(csru_debug_irq_flags),
`endif
		.clk      (clk),
		.rst      (rst),
		.valid    (mems_valid),
		.pc       (mems_pc),
		.inst_bits(mems_inst_bits),
		.ctrl     (mems_ctrl),
		.expt_info(csru_expt_info),
		.rd_addr  (mems_rd_addr),
		.csr_addr (mems_inst_bits[31:20]),
		.rs1_addr (memq_rdata.rs1_addr),
		.rs1_data (memq_rdata.rs1_data),
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
		.vector_rs2_data(memq_rdata.rs2_data),
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
		.vector_vtype(vector_vtype),
		.vector_vl(vector_vl),
		.vector_vstart(vector_vstart),
		.vector_vxrm(vector_vxrm),
		.vector_sat_acc(vector_sat_acc),
		.vector_illegal(vector_illegal),
		.vector_commit(mems_vector_commit),
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
		.vector_mem_fault(mems_vector_mem && vector_element_request && !mems_expt.valid &&
			memu_expt.valid && !vector_element_trim),
		.vector_fault_index(vector_element_index),
		.vector_trim_pending(vector_trim_pending),
`endif
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		.rvc_bits(memq_rdata.rvc_bits),
		.fp_fpr_write_commit(mems_fp_write_commit),
`endif
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
		.fp_rm(mems_fp_rm),
		.fp_fflags_set(mems_fp_fflags_set),
`endif
			.can_intr (mems_is_new || mems_wrs),
`ifdef SVCPU_EXPERIMENTAL_ZAWRS
			.wrs_tw_timeout(wrs_tw_timeout),
			.wrs_irq_pending(csru_wrs_pending),
`endif
			.rdata    (csru_rdata),
				.mode     (csru_priv_mode),
				.raise_trap  (csru_raise_trap),
				.trap_vector (csru_trap_vector),
				.trap_return (csru_trap_return),
				.trap_interrupt_o(csru_trap_interrupt),
				.trap_cause_o(csru_trap_cause),
				.mem_priv_mode(csru_mem_priv_mode),
				.minstret_wen(minstret_wen),
				.minstret_wdata(minstret_wdata),
				.pmpcfg0_value(pmpcfg0_value),
			.pmpaddr0_value(pmpaddr0_value),
			.pmpaddr1_value(pmpaddr1_value),
			.pmpaddr2_value(pmpaddr2_value),
			.pmpaddr3_value(pmpaddr3_value),
			.pmpaddr4_value(pmpaddr4_value),
			.pmpaddr5_value(pmpaddr5_value),
			.pmpaddr6_value(pmpaddr6_value),
			.pmpaddr7_value(pmpaddr7_value),
			.satp_value(satp_value),
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			.fetch_hgatp_value(hgatp_fetch_value),
			.data_hgatp_value(hgatp_data_value),
			.gstage_mxr(gstage_mxr),
`endif
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
			.fetch_satp_value(satp_fetch_value),
			.guest_fetch_translation_flush(guest_fetch_translation_flush),
			.guest_data_translation_flush(guest_data_translation_flush),
`endif
			.sstatus_sum(sstatus_sum),
			.sstatus_mxr(sstatus_mxr),
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
			.pbmte(pbmte),
			.data_pbmte(data_pbmte),
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			.gstage_pbmte(gstage_pbmte),
`endif
`endif
`ifdef SVCPU_EXPERIMENTAL_SSNPM
			.mem_pointer_mask(mem_pointer_mask),
`endif
`ifdef SVCPU_EXPERIMENTAL_SSCOFPMF
			.hpm_retire(architectural_retire),
			.hpm_retire_mode(wbq_rdata.retire_mode),
			.hpm_retire_guest(wbq_rdata.retire_guest),
			.hpm_current_guest(hpm_current_guest),
			.hpm_fence(wbq_rdata.is_fence),
			.hpm_load(wbs_ctrl.is_load),
			.hpm_store(inst_is_store(wbs_ctrl)),
`endif
			.minstret (minstret_at_mem),
			.external_meip(external_meip),
			.external_seip(external_seip),
			.aclint(aclint)
		);


	// FENCE orders all memory and I/O in every mode, including U-mode and guest FIOM.
	// FENCE.I also redirects and invalidates the I-cache when it leaves MEM.
	assign mems_fence_wait =
		mems_valid &&
		(mems_fence || mems_fence_i) &&
		!dmem_quiescent &&
		!csru_raise_trap &&
		!mems_expt.valid;
	assign mems_fence_i_fire =
		mems_valid &&
		mems_fence_i &&
		dmem_quiescent &&
		wbq_wready &&
		!memu_stall &&
		!csru_raise_trap &&
		!mems_expt.valid;
	assign fence_drain = mems_fence_wait
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
		|| (mems_page_fence_drain && mems_translation_flush_wait)
`endif
		;

	always_comb begin
		//MEM -> WB
		memq_rready = wbq_wready && !memu_stall && !mems_translation_flush_wait &&
			!mems_fence_wait && !mems_fp_iter_wait && !mems_wrs_wait && !mems_vector_wait;
		wbq_wvalid = memq_rvalid && !memu_stall && !mems_translation_flush_wait &&
			!mems_fence_wait && !mems_fp_iter_wait && !mems_wrs_wait && !mems_vector_wait;
		wbq_wdata.addr = memq_rdata.addr;
		wbq_wdata.bits = memq_rdata.bits;
		wbq_wdata.ctrl = memq_rdata.ctrl;
		wbq_wdata.imm = memq_rdata.imm;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		wbq_wdata.alu_result = fp_writes_gpr(mems_ctrl.fp_op) ? mems_fp_xdata : memq_rdata.alu_result;
`else
		wbq_wdata.alu_result = memq_rdata.alu_result;
`endif
		wbq_wdata.mem_rdata = memu_rdata;
		wbq_wdata.csr_rdata =
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
			inst_is_vint(mems_ctrl) ? vector_scalar_result :
`endif
			csru_rdata;
		wbq_wdata.raise_trap = csru_raise_trap && !csru_trap_return;
		wbq_wdata.writes_minstret = minstret_wen;
`ifdef SVCPU_EXPERIMENTAL_SSCOFPMF
		wbq_wdata.retire_mode = csru_priv_mode;
		wbq_wdata.retire_guest = hpm_current_guest;
		wbq_wdata.is_fence = mems_fence;
`endif

		wbq_wdata.mem_valid =
			inst_is_memop(mems_ctrl) &&
			!csru_raise_trap &&
			!mems_expt.valid &&
			!memu_expt.valid;

		wbq_wdata.mem_write =
			mems_ctrl.is_amo
				? (
					(mems_inst_bits[31:27] == 5'b00010) // LR: read-only
						? 1'b0
						: (mems_inst_bits[31:27] == 5'b00011) // SC
							? (memu_rdata == UIntX'(0)) // SC writes only on success
							: 1'b1 // Other AMOs always perform a store
				  )
				: inst_is_store(mems_ctrl);
		wbq_wdata.mem_addr = memu_addr;
		wbq_wdata.mem_pa = memu_paddr;

		wbq_wdata.mem_mask =
			mems_ctrl.is_amo
				? (
					(mems_inst_bits[31:27] == 5'b00011) // SC
						? retire_arch_store_mask(mems_ctrl.funct3)
						: retire_store_mask(mems_ctrl.funct3, memu_addr)
				  )
				: inst_is_store(mems_ctrl)
					? retire_arch_store_mask(mems_ctrl.funct3)
					: 8'h00;

		wbq_wdata.mem_data =
			(
				mems_ctrl.is_amo &&
				(mems_inst_bits[31:27] == 5'b00011) // SC stores rs2 on success
			)
				? retire_arch_store_data(mems_ctrl.funct3, memq_rdata.rs2_data)
				: mems_ctrl.is_amo
					? amo_commit_wdata
					: inst_is_store(mems_ctrl)
						? retire_arch_store_data(mems_ctrl.funct3, memu_store_data)
						: memu_rdata;
	end

	//////////WB Stage //////////

	logic wbs_valid;

	assign wbs_valid = wbq_rvalid;
	Addr wbs_pc;
	assign wbs_pc = wbq_rdata.addr;
	Inst wbs_inst_bits;
	assign wbs_inst_bits = wbq_rdata.bits;
	assign wbs_ctrl = wbq_rdata.ctrl;
	UIntX wbs_imm;
	assign wbs_imm = wbq_rdata.imm;

	logic [4:0] wbs_rd_addr;

	assign wbs_rd_addr = wbs_inst_bits[11:7];
	UIntX wbs_wb_data;
	logic architectural_retire;
	logic minstret_auto_increment;

	// Architectural retire trace.
	logic [63:0] retire_order;
	logic        retire_rd_we;
	logic [4:0]  retire_rd_addr;
	UIntX        retire_rd_data;

	logic        retire_mem_valid;
	logic        retire_mem_write;
	Addr         retire_mem_addr;
	Addr         retire_mem_pa;
	logic [7:0]  retire_mem_mask;
	UIntX        retire_mem_data;
	logic perf_ifetch_stall;
	logic perf_data_hazard_stall;
	logic perf_muldiv_stall;
	logic perf_mem_stall;
	logic perf_branch_event;
	logic perf_control_flush_event;
	logic perf_control_branch_event;
	logic perf_control_jal_event;
	logic perf_control_jalr_event;
	logic perf_control_trap_event;
	logic perf_control_return_event;
	logic perf_control_satp_event;
	logic perf_control_sfence_event;
	logic perf_control_other_event;
	logic perf_bpred_event;
	logic perf_bpred_hit_event;
	logic perf_bpred_miss_event;
	logic perf_btb_jalr_event;
	logic perf_btb_jalr_hit_event;
	logic perf_btb_jalr_miss_event;
	logic perf_jalr_call_event;
	logic perf_jalr_return_event;
	logic perf_jalr_other_event;
	logic perf_ras_return_event;
	logic perf_ras_hit_event;
	logic perf_ras_miss_event;
	logic perf_ras_fallback_btb_event;
	logic perf_trap_flush_event;
	logic perf_load_event;
	logic perf_store_event;
	assign architectural_retire = wbq_rvalid && wbq_rready && !wbq_rdata.raise_trap;
	assign minstret_auto_increment = architectural_retire && !wbq_rdata.writes_minstret;
	// MEM-stage CSR reads and read-modify-writes must see the older
	// instruction retiring in WB on this edge. Reuse the counter adder.
	assign minstret_plus_one = minstret + UInt64'(1);
	assign minstret_at_mem = minstret_auto_increment ? minstret_plus_one : minstret;

	assign retire_rd_we =
		architectural_retire &&
		wbs_ctrl.rwb_en &&
		(wbs_rd_addr != 5'd0);

	assign retire_rd_addr =
		retire_rd_we ? wbs_rd_addr : 5'd0;

	assign retire_rd_data =
		retire_rd_we ? wbs_wb_data : UIntX'(0);

	assign retire_mem_valid =
		architectural_retire &&
		wbq_rdata.mem_valid;

	assign retire_mem_write =
		retire_mem_valid &&
		wbq_rdata.mem_write;

	assign retire_mem_addr =
		retire_mem_valid ? wbq_rdata.mem_addr : Addr'(0);

	assign retire_mem_pa =
		retire_mem_valid ? wbq_rdata.mem_pa : Addr'(0);

	assign retire_mem_mask =
		retire_mem_valid ? wbq_rdata.mem_mask : 8'h00;

	assign retire_mem_data =
		retire_mem_valid ? wbq_rdata.mem_data : UIntX'(0);

`ifdef SVCPU_WHISPER_LOCKSTEP
	assign retire_valid_o = architectural_retire;
	assign retire_pc_o = architectural_retire ? wbs_pc : Addr'(0);
	assign retire_inst_o = architectural_retire ? wbs_inst_bits : Inst'(0);
	assign retire_priv_o =
		(wbs_inst_bits == 32'h30200073) ? M : // MRET executes in M-mode
		(wbs_inst_bits == 32'h10200073) ? S : // SRET executes in S-mode
		csru_priv_mode;

	assign retire_rd_we_o = retire_rd_we;
	assign retire_rd_addr_o = retire_rd_addr;
	assign retire_rd_data_o = retire_rd_data;

	assign retire_mem_valid_o = retire_mem_valid;
	assign retire_mem_write_o = retire_mem_write;
	assign retire_mem_addr_o = retire_mem_addr;
	assign retire_mem_pa_o = retire_mem_pa;
	assign retire_mem_mask_o = retire_mem_mask;
	assign retire_mem_data_o = retire_mem_data;

	assign lockstep_interrupt_trap_taken_o =
		mems_valid &&
		csru_raise_trap &&
		!csru_trap_return &&
		csru_trap_interrupt;

	assign lockstep_interrupt_cause_o =
		lockstep_interrupt_trap_taken_o ? csru_trap_cause : CsrCause'(0);

	assign lockstep_interrupt_pc_o =
		lockstep_interrupt_trap_taken_o ? mems_pc : Addr'(0);

	assign lockstep_interrupt_inst_o =
		lockstep_interrupt_trap_taken_o ? mems_inst_bits : Inst'(0);

	assign lockstep_exception_trap_taken_o =
		mems_valid &&
		csru_raise_trap &&
		!csru_trap_return &&
		!csru_trap_interrupt;

	assign lockstep_exception_cause_o =
		lockstep_exception_trap_taken_o ? csru_trap_cause : CsrCause'(0);

	assign lockstep_exception_value_o =
		lockstep_exception_trap_taken_o ? csru_expt_info.value : UIntX'(0);

	assign lockstep_exception_pc_o =
		lockstep_exception_trap_taken_o ? mems_pc : Addr'(0);

	assign lockstep_exception_inst_o =
		lockstep_exception_trap_taken_o ? mems_inst_bits : Inst'(0);

	assign lockstep_mtip_trap_taken_o =
		lockstep_interrupt_trap_taken_o &&
		(csru_trap_cause == MACHINE_TIMER_INTERRUPT);

	assign lockstep_debug_id_valid_o = ids_valid;
	assign lockstep_debug_id_pc_o = ids_valid ? ids_pc : Addr'(0);
	assign lockstep_debug_ex_valid_o = exs_valid;
	assign lockstep_debug_ex_pc_o = exs_valid ? exs_pc : Addr'(0);
	assign lockstep_debug_ex_stall_o = exs_stall;
	assign lockstep_debug_mem_valid_o = mems_valid;
	assign lockstep_debug_mem_pc_o = mems_valid ? mems_pc : Addr'(0);
	assign lockstep_debug_mem_stall_o = memu_stall;
	assign lockstep_debug_wb_valid_o = wbs_valid;
	assign lockstep_debug_wb_pc_o = wbs_valid ? wbs_pc : Addr'(0);
	assign lockstep_debug_memu_state_o = memu_debug_state;
	assign lockstep_debug_memu_is_new_o = memu_debug_is_new;
	assign lockstep_debug_memu_req_wen_o = memu_debug_req_wen;
	assign lockstep_debug_memu_need_translate_o = memu_debug_need_translate;
	assign lockstep_debug_memu_translation_req_valid_o = memu_debug_translation_req_valid;
	assign lockstep_debug_memu_translation_req_ready_o = memu_debug_translation_req_ready;
	assign lockstep_debug_memu_translation_rsp_valid_o = memu_debug_translation_rsp_valid;
	assign lockstep_debug_memu_translation_mem_valid_o = memu_debug_translation_mem_valid;
	assign lockstep_debug_memu_data_mem_rvalid_o = memu_debug_data_mem_rvalid;
	assign lockstep_debug_memu_bus_valid_o = memu_debug_bus_valid;
	assign lockstep_debug_memu_bus_ready_o = memu_debug_bus_ready;
	assign lockstep_debug_memu_bus_rvalid_o = memu_debug_bus_rvalid;
	assign lockstep_debug_memu_fast_load_req_o = memu_debug_fast_load_req;
	assign lockstep_debug_memu_fast_load_valid_o = memu_debug_fast_load_valid;
	assign lockstep_debug_memu_fast_store_req_o = memu_debug_fast_store_req;
	assign lockstep_debug_memu_fast_store_valid_o = memu_debug_fast_store_valid;
`endif
	assign perf_ifetch_stall = !ids_valid && !control_hazard;
	assign perf_data_hazard_stall = exs_valid && exs_data_hazard;
	assign perf_muldiv_stall = exs_muldiv_stall;
	assign perf_mem_stall = memu_stall;
	assign perf_branch_event = mems_valid && mems_is_new && inst_is_br(mems_ctrl);
	assign perf_control_flush_event =
		(mems_valid &&
		 mems_is_new &&
		 (csru_raise_trap ||
		  (mems_ctrl.is_jump &&
		   (mems_inst_bits[6:0] != OP_JAL) &&
		   (mems_inst_bits[6:0] != OP_JALR)) ||
		  mems_translation_hazard)) ||
		ex_early_jal_redirect ||
		ex_early_jalr_redirect ||
		ex_early_branch_redirect;
	assign perf_control_trap_event =
		perf_control_flush_event &&
		mems_valid &&
		mems_is_new &&
		csru_raise_trap &&
		!csru_trap_return;
	assign perf_control_return_event =
		perf_control_flush_event &&
		mems_valid &&
		mems_is_new &&
		csru_raise_trap &&
		csru_trap_return;
	assign perf_control_jal_event =
		perf_control_flush_event &&
		ex_early_jal_redirect;
	assign perf_control_jalr_event =
		perf_control_flush_event &&
		ex_early_jalr_redirect;
	assign perf_control_branch_event =
		perf_control_flush_event &&
		ex_early_branch_redirect;
	assign perf_control_satp_event =
		perf_control_flush_event &&
		mems_valid &&
		mems_is_new &&
		!csru_raise_trap &&
		!mems_ctrl.is_jump &&
		!mems_branch_taken &&
		mems_satp_access;
	assign perf_control_sfence_event =
		perf_control_flush_event &&
		mems_valid &&
		mems_is_new &&
		!csru_raise_trap &&
		!mems_ctrl.is_jump &&
		!mems_branch_taken &&
		!mems_satp_access &&
		mems_sfence_vma;
	assign perf_control_other_event =
		perf_control_flush_event &&
		!(perf_control_trap_event ||
		  perf_control_return_event ||
		  perf_control_jal_event ||
		  perf_control_jalr_event ||
		  perf_control_branch_event ||
		  perf_control_satp_event ||
		  perf_control_sfence_event);
	assign perf_bpred_event =
		exs_valid &&
		exq_rready &&
		!exq_rdata.expt.valid &&
		inst_is_br(exs_ctrl);
	assign perf_bpred_hit_event =
		perf_bpred_event &&
		ex_early_branch_prediction_correct;
	assign perf_bpred_miss_event =
		perf_bpred_event &&
		!ex_early_branch_prediction_correct;
	assign perf_btb_jalr_event =
		exs_valid &&
		exq_rready &&
		!exq_rdata.expt.valid &&
		exs_inst_bits[6:0] == OP_JALR &&
		!ex_early_jalr_misaligned;
	assign perf_btb_jalr_hit_event =
		perf_btb_jalr_event &&
		ex_early_jalr_prediction_correct;
	assign perf_btb_jalr_miss_event =
		perf_btb_jalr_event &&
		!ex_early_jalr_prediction_correct;
	assign perf_jalr_call_event =
		perf_btb_jalr_event &&
		ex_early_is_call;
	assign perf_jalr_return_event =
		perf_btb_jalr_event &&
		ex_early_is_return;
	assign perf_jalr_other_event =
		perf_btb_jalr_event &&
		!ex_early_is_call &&
		!ex_early_is_return;
	assign perf_ras_return_event = perf_jalr_return_event;
	assign perf_ras_hit_event =
		perf_ras_return_event &&
		exs_predicted_from_ras &&
		ex_early_jalr_prediction_correct;
	assign perf_ras_miss_event =
		perf_ras_return_event &&
		!perf_ras_hit_event;
	assign perf_ras_fallback_btb_event =
		perf_ras_return_event &&
		!exs_predicted_from_ras &&
		exs_predicted_from_btb &&
		ex_early_jalr_prediction_correct;
	assign perf_trap_flush_event = perf_control_trap_event;
	assign amo_reservation_clear_o =
		mems_valid &&
		csru_raise_trap;
	assign perf_load_event = architectural_retire && wbs_ctrl.is_load;
	assign perf_store_event = architectural_retire && inst_is_store(wbs_ctrl);

	function automatic string linux_syscall_name(input UIntX nr);
		case (nr)
			UIntX'(17):  return "getcwd";
			UIntX'(29):  return "ioctl";
			UIntX'(40):  return "mount";
			UIntX'(56):  return "openat";
			UIntX'(57):  return "close";
			UIntX'(61):  return "getdents64";
			UIntX'(62):  return "lseek";
			UIntX'(63):  return "read";
			UIntX'(64):  return "write";
			UIntX'(66):  return "writev";
			UIntX'(78):  return "readlinkat";
			UIntX'(79):  return "newfstatat";
			UIntX'(80):  return "fstat";
			UIntX'(93):  return "exit";
			UIntX'(94):  return "exit_group";
			UIntX'(96):  return "set_tid_address";
			UIntX'(98):  return "futex";
			UIntX'(99):  return "set_robust_list";
			UIntX'(101): return "nanosleep";
			UIntX'(113): return "clock_gettime";
			UIntX'(129): return "kill";
			UIntX'(134): return "rt_sigaction";
			UIntX'(135): return "rt_sigprocmask";
			UIntX'(160): return "uname";
			UIntX'(172): return "getpid";
			UIntX'(173): return "getppid";
			UIntX'(174): return "getuid";
			UIntX'(175): return "geteuid";
			UIntX'(176): return "getgid";
			UIntX'(177): return "getegid";
			UIntX'(214): return "brk";
			UIntX'(215): return "munmap";
			UIntX'(221): return "execve";
			UIntX'(222): return "mmap";
			UIntX'(226): return "mprotect";
			UIntX'(260): return "wait4";
			UIntX'(261): return "prlimit64";
			default:     return "unknown";
		endcase
	endfunction

	always_comb begin
		if (wbs_ctrl.is_lui) begin
			wbs_wb_data = wbs_imm;
		end else if (wbs_ctrl.is_jump) begin
			wbs_wb_data = wbs_pc + (wbs_ctrl.is_rvc ? 2 : 4); // XLEN 64 前提
		end else if (wbs_ctrl.is_load || wbs_ctrl.is_amo) begin
			wbs_wb_data = wbq_rdata.mem_rdata;
		end else if (wbs_ctrl.is_csr || inst_is_vset(wbs_ctrl) || inst_is_vint(wbs_ctrl)) begin
			wbs_wb_data = wbq_rdata.csr_rdata;
		end else begin
			wbs_wb_data = wbq_rdata.alu_result;
		end
	end

	always_ff @(posedge clk or negedge rst) begin
		if (!rst) begin
			retire_order <= 64'd0;
		end else if (architectural_retire) begin
			retire_order <= retire_order + 64'd1;
		end
	end

	always_ff @(posedge clk or negedge rst)begin
		if(!rst)begin
			minstret <= '0;
			debug_cycle <= '0;
			strsize_trace_count <= '0;
			strsize_muldiv_trace_count <= '0;
			perf_retired <= '0;
			perf_commit_cycle <= '0;
			perf_no_commit_cycle <= '0;
			perf_ifetch_stall_cycle <= '0;
			perf_data_hazard_cycle <= '0;
			perf_muldiv_stall_cycle <= '0;
			perf_mem_stall_cycle <= '0;
			perf_other_stall_cycle <= '0;
			perf_ifetch_active_cycle <= '0;
			perf_data_hazard_active_cycle <= '0;
			perf_muldiv_active_cycle <= '0;
			perf_mem_active_cycle <= '0;
			perf_branch_count <= '0;
			perf_branch_taken_count <= '0;
			perf_control_flush_count <= '0;
			perf_control_branch_count <= '0;
			perf_control_jal_count <= '0;
			perf_control_jalr_count <= '0;
			perf_control_trap_count <= '0;
			perf_control_return_count <= '0;
			perf_control_satp_count <= '0;
			perf_control_sfence_count <= '0;
			perf_control_other_count <= '0;
			perf_bpred_pred_count <= '0;
			perf_bpred_hit_count <= '0;
			perf_bpred_miss_count <= '0;
			perf_btb_jalr_count <= '0;
			perf_btb_jalr_hit_count <= '0;
			perf_btb_jalr_miss_count <= '0;
			perf_jalr_call_count <= '0;
			perf_jalr_return_count <= '0;
			perf_jalr_other_count <= '0;
			perf_ras_return_count <= '0;
			perf_ras_hit_count <= '0;
			perf_ras_miss_count <= '0;
			perf_ras_fallback_btb_count <= '0;
			perf_trap_flush_count <= '0;
			perf_load_count <= '0;
			perf_store_count <= '0;
			perf_ibus_req_count <= '0;
			perf_dbus_req_count <= '0;
		end else begin
			debug_cycle <= debug_cycle + 1;
			if (architectural_retire) begin
				perf_retired <= perf_retired + 1;
				perf_commit_cycle <= perf_commit_cycle + 1;
			end else begin
				perf_no_commit_cycle <= perf_no_commit_cycle + 1;
				if (perf_mem_stall) begin
					perf_mem_stall_cycle <= perf_mem_stall_cycle + 1;
				end else if (perf_muldiv_stall) begin
					perf_muldiv_stall_cycle <= perf_muldiv_stall_cycle + 1;
				end else if (perf_data_hazard_stall) begin
					perf_data_hazard_cycle <= perf_data_hazard_cycle + 1;
				end else if (perf_ifetch_stall) begin
					perf_ifetch_stall_cycle <= perf_ifetch_stall_cycle + 1;
				end else begin
					perf_other_stall_cycle <= perf_other_stall_cycle + 1;
				end
			end
			if (perf_mem_stall) begin
				perf_mem_active_cycle <= perf_mem_active_cycle + 1;
			end
			if (perf_muldiv_stall) begin
				perf_muldiv_active_cycle <= perf_muldiv_active_cycle + 1;
			end
			if (perf_data_hazard_stall) begin
				perf_data_hazard_active_cycle <= perf_data_hazard_active_cycle + 1;
			end
			if (perf_ifetch_stall) begin
				perf_ifetch_active_cycle <= perf_ifetch_active_cycle + 1;
			end
			if (perf_branch_event) begin
				perf_branch_count <= perf_branch_count + 1;
				if (memq_rdata.br_taken) begin
					perf_branch_taken_count <= perf_branch_taken_count + 1;
				end
			end
			if (perf_control_flush_event) begin
				perf_control_flush_count <= perf_control_flush_count + 1;
			end
			if (perf_control_branch_event) begin
				perf_control_branch_count <= perf_control_branch_count + 1;
			end
			if (perf_control_jal_event) begin
				perf_control_jal_count <= perf_control_jal_count + 1;
			end
			if (perf_control_jalr_event) begin
				perf_control_jalr_count <= perf_control_jalr_count + 1;
			end
			if (perf_control_trap_event) begin
				perf_control_trap_count <= perf_control_trap_count + 1;
			end
			if (perf_control_return_event) begin
				perf_control_return_count <= perf_control_return_count + 1;
			end
			if (perf_control_satp_event) begin
				perf_control_satp_count <= perf_control_satp_count + 1;
			end
			if (perf_control_sfence_event) begin
				perf_control_sfence_count <= perf_control_sfence_count + 1;
			end
			if (perf_control_other_event) begin
				perf_control_other_count <= perf_control_other_count + 1;
			end
			if (perf_bpred_event) begin
				perf_bpred_pred_count <= perf_bpred_pred_count + 1;
			end
			if (perf_bpred_hit_event) begin
				perf_bpred_hit_count <= perf_bpred_hit_count + 1;
			end
			if (perf_bpred_miss_event) begin
				perf_bpred_miss_count <= perf_bpred_miss_count + 1;
			end
			if (perf_btb_jalr_event) begin
				perf_btb_jalr_count <= perf_btb_jalr_count + 1;
			end
			if (perf_btb_jalr_hit_event) begin
				perf_btb_jalr_hit_count <= perf_btb_jalr_hit_count + 1;
			end
			if (perf_btb_jalr_miss_event) begin
				perf_btb_jalr_miss_count <= perf_btb_jalr_miss_count + 1;
			end
			if (perf_jalr_call_event) begin
				perf_jalr_call_count <= perf_jalr_call_count + 1;
			end
			if (perf_jalr_return_event) begin
				perf_jalr_return_count <= perf_jalr_return_count + 1;
			end
			if (perf_jalr_other_event) begin
				perf_jalr_other_count <= perf_jalr_other_count + 1;
			end
			if (perf_ras_return_event) begin
				perf_ras_return_count <= perf_ras_return_count + 1;
			end
			if (perf_ras_hit_event) begin
				perf_ras_hit_count <= perf_ras_hit_count + 1;
			end
			if (perf_ras_miss_event) begin
				perf_ras_miss_count <= perf_ras_miss_count + 1;
			end
			if (perf_ras_fallback_btb_event) begin
				perf_ras_fallback_btb_count <= perf_ras_fallback_btb_count + 1;
			end
			if (perf_trap_flush_event) begin
				perf_trap_flush_count <= perf_trap_flush_count + 1;
			end
			if (perf_load_event) begin
				perf_load_count <= perf_load_count + 1;
			end
			if (perf_store_event) begin
				perf_store_count <= perf_store_count + 1;
			end
			if (i_membus.rvalid && i_membus.rready) begin
				perf_ibus_req_count <= perf_ibus_req_count + 1;
			end
			if (d_membus.valid && d_membus.ready) begin
				perf_dbus_req_count <= perf_dbus_req_count + 1;
			end
`ifndef SYNTHESIS
			if ($test$plusargs("TRACE_STRSIZE_REDUCE") &&
				wbs_valid &&
				(wbs_pc >= Addr'(64'hffff_ffff_803d_dfee)) &&
				(wbs_pc <= Addr'(64'hffff_ffff_803d_e032)) &&
				(strsize_trace_count < UInt64'(200))) begin
				strsize_trace_count <= strsize_trace_count + 1;
			end
`endif
`ifndef SYNTHESIS
			if ($test$plusargs("TRACE_STRSIZE_MULDIV") &&
				(exs_valid || exs_muldiv_rvalid) &&
				(exs_pc >= Addr'(64'hffff_ffff_803d_dfee)) &&
				(exs_pc <= Addr'(64'hffff_ffff_803d_e002)) &&
				(strsize_muldiv_trace_count < UInt64'(80))) begin
				strsize_muldiv_trace_count <= strsize_muldiv_trace_count + 1;
			end
`endif
			if (minstret_wen) begin
				minstret <= minstret_wdata;
			end else if (minstret_auto_increment)begin
				minstret <= minstret_plus_one;
			end
		end
	end

`ifndef SYNTHESIS
	final begin
		if ($test$plusargs("PERF_SUMMARY")) begin
			$display("[PERF-CONTROL] branch=%0d jal=%0d jalr=%0d trap=%0d return=%0d satp=%0d sfence=%0d other=%0d",
				perf_control_branch_count,
				perf_control_jal_count,
				perf_control_jalr_count,
				perf_control_trap_count,
				perf_control_return_count,
				perf_control_satp_count,
				perf_control_sfence_count,
				perf_control_other_count);
			$display("[PERF-BPRED] pred=%0d hit=%0d miss=%0d hit_rate_x1000=%0d",
				perf_bpred_pred_count,
				perf_bpred_hit_count,
				perf_bpred_miss_count,
				perf_bpred_pred_count == 0 ? UInt64'(0) : (perf_bpred_hit_count * UInt64'(1000)) / perf_bpred_pred_count);
			$display("[PERF-BTB] jalr=%0d hit=%0d miss=%0d hit_rate_x1000=%0d entries=%0d",
				perf_btb_jalr_count,
				perf_btb_jalr_hit_count,
				perf_btb_jalr_miss_count,
				perf_btb_jalr_count == 0 ? UInt64'(0) : (perf_btb_jalr_hit_count * UInt64'(1000)) / perf_btb_jalr_count,
				32);
			$display("[PERF-JALR] call=%0d return=%0d other=%0d",
				perf_jalr_call_count,
				perf_jalr_return_count,
				perf_jalr_other_count);
			$display("[PERF-RAS] return=%0d hit=%0d miss=%0d fallback_btb=%0d hit_rate_x1000=%0d depth=%0d",
				perf_ras_return_count,
				perf_ras_hit_count,
				perf_ras_miss_count,
				perf_ras_fallback_btb_count,
				perf_ras_return_count == 0 ? UInt64'(0) : (perf_ras_hit_count * UInt64'(1000)) / perf_ras_return_count,
				8);
			$display("[PERF] cycles=%0d retired=%0d cpi_x1000=%0d ipc_x1000=%0d",
				debug_cycle,
				perf_retired,
				(perf_retired == 0) ? UInt64'(0) : (debug_cycle * UInt64'(1000)) / perf_retired,
				(debug_cycle == 0) ? UInt64'(0) : (perf_retired * UInt64'(1000)) / debug_cycle);
			$display("[PERF] primary commit=%0d no_commit=%0d mem=%0d muldiv=%0d data_hazard=%0d ifetch=%0d other=%0d",
				perf_commit_cycle,
				perf_no_commit_cycle,
				perf_mem_stall_cycle,
				perf_muldiv_stall_cycle,
				perf_data_hazard_cycle,
				perf_ifetch_stall_cycle,
				perf_other_stall_cycle);
			$display("[PERF] active mem=%0d muldiv=%0d data_hazard=%0d ifetch=%0d",
				perf_mem_active_cycle,
				perf_muldiv_active_cycle,
				perf_data_hazard_active_cycle,
				perf_ifetch_active_cycle);
			$display("[PERF] events branch=%0d branch_taken=%0d control_flush=%0d trap_flush=%0d load=%0d store=%0d ibus_req=%0d dbus_req=%0d",
				perf_branch_count,
				perf_branch_taken_count,
				perf_control_flush_count,
				perf_trap_flush_count,
				perf_load_count,
				perf_store_count,
				perf_ibus_req_count,
				perf_dbus_req_count);
		end
	end
`endif

	always_ff @(posedge clk)begin
		if(wbs_valid && wbs_ctrl.rwb_en && (wbs_rd_addr != 5'd0) && !wbq_rdata.raise_trap)begin
			regfile[wbs_rd_addr] <= wbs_wb_data;
		end
	end

	always_comb begin
		//WB->END
		wbq_rready = 1;
	end

`ifndef SYNTHESIS
	// A bounded history is useful for rare redirects during long Linux boots.
	// +TRACE_RECENT_TRAP_PC=<hex> dumps only on the first matching trap.
	typedef struct packed {
		UInt64 cycle;
		Addr pc;
		Inst bits;
		logic trap;
		logic rd_we;
		logic [4:0] rd;
		UIntX rd_data;
		UIntX ra, sp;
	} recent_trace_t;
	recent_trace_t recent_trace [256];
	logic recent_trace_enabled, recent_trace_dumped;
	Addr recent_trace_trap_pc;
	logic [7:0] recent_trace_next;
	int unsigned recent_trace_count;
	logic trace_memory_watch_enabled;
	Addr trace_memory_watch_addr;
	logic trace_retire_window_enabled;
	UInt64 trace_retire_first_cycle, trace_retire_last_cycle;
	initial begin
		trace_retire_window_enabled =
			($value$plusargs("TRACE_WINDOW_BEGIN=%d", trace_retire_first_cycle) != 0) &&
			($value$plusargs("TRACE_WINDOW_END=%d", trace_retire_last_cycle) != 0);
		if (trace_retire_window_enabled && trace_retire_last_cycle < trace_retire_first_cycle)
			$fatal(1, "TRACE_WINDOW_END must be >= TRACE_WINDOW_BEGIN");
		recent_trace_enabled = $value$plusargs("TRACE_RECENT_TRAP_PC=%h", recent_trace_trap_pc) != 0;
		trace_memory_watch_enabled = $value$plusargs("TRACE_MEM_WATCH_ADDR=%h", trace_memory_watch_addr) != 0;
		recent_trace_dumped = 0;
		recent_trace_next = 0;
		recent_trace_count = 0;
	end
	always @(posedge clk) begin
		if (trace_memory_watch_enabled && retire_mem_valid && retire_mem_addr == trace_memory_watch_addr) begin
			$display("[MEM-WATCH] cycle=%0d pc=%h va=%h pa=%h write=%b mask=%h data=%h rd_data=%h",
				debug_cycle, wbs_pc, retire_mem_addr, retire_mem_pa, retire_mem_write,
				retire_mem_mask, retire_mem_data, retire_rd_data);
		end
		if (recent_trace_enabled && !recent_trace_dumped && wbs_valid) begin
			recent_trace[recent_trace_next] = '{debug_cycle, wbs_pc, wbs_inst_bits,
				wbq_rdata.raise_trap, retire_rd_we, retire_rd_addr, retire_rd_data,
				regfile[1], regfile[2]};
			recent_trace_next = recent_trace_next + 8'd1;
			if (recent_trace_count < 256) recent_trace_count = recent_trace_count + 1;
			if (wbq_rdata.raise_trap && wbs_pc == recent_trace_trap_pc) begin
				for (int unsigned older = recent_trace_count; older > 0; older--) begin
					recent_trace_t record;
					record = recent_trace[recent_trace_next - 8'(older)];
					$display("[RECENT] cycle=%0d pc=%h inst=%h trap=%b rd_we=%b rd=%0d rd_data=%h ra=%h sp=%h",
						record.cycle, record.pc, record.bits, record.trap, record.rd_we,
						record.rd, record.rd_data, record.ra, record.sp);
				end
				recent_trace_dumped = 1;
			end
		end
	end
`endif

	always_ff @(posedge clk) begin
`ifndef SYNTHESIS
		if (architectural_retire &&
			($test$plusargs("TRACE_RETIRE") ||
			 (trace_retire_window_enabled && debug_cycle >= trace_retire_first_cycle &&
			  debug_cycle <= trace_retire_last_cycle))) begin
			$display(
				"[RETIRE] cycle=%0d order=%0d pc=%016h inst=%08h priv=%0d rd_we=%0b rd=%0d rd_data=%016h mem_valid=%0b mem_write=%0b mem_addr=%016h mem_mask=%02h mem_data=%016h",
				debug_cycle,
				retire_order + 64'd1,
				wbs_pc,
				wbs_inst_bits,
				csru_priv_mode,
				retire_rd_we,
				retire_rd_addr,
				retire_rd_data,
				retire_mem_valid,
				retire_mem_write,
				retire_mem_addr,
				retire_mem_mask,
				retire_mem_data
			);
		end
`endif
`ifndef SYNTHESIS
		// Observe accepted pipeline events without logging source/result data.
		if (rst && $test$plusargs("TRACE_TIMING_STAGES")) begin
			if (exq_wvalid && exq_wready)
				$display("[TIMING_STAGE] kind=ID cycle=%0d pc=%016h", debug_cycle, exq_wdata.addr);
			if (exq_rvalid && exq_rready)
				$display("[TIMING_STAGE] kind=EX cycle=%0d pc=%016h", debug_cycle, exs_pc);
			if (wbq_wvalid && wbq_wready)
				$display("[TIMING_STAGE] kind=MEM cycle=%0d pc=%016h", debug_cycle, mems_pc);
			if (exs_muldiv_accept)
				$display("[TIMING_STAGE] kind=MDU_START cycle=%0d pc=%016h", debug_cycle, exs_pc);
			if (exs_muldiv_rvalid)
				$display("[TIMING_STAGE] kind=MDU_DONE cycle=%0d pc=%016h", debug_cycle, exs_pc);
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
			if (mems_vector_commit)
				$display("[TIMING_STAGE] kind=VEC_DONE cycle=%0d pc=%016h", debug_cycle, mems_pc);
`endif
		end
`endif
`ifndef SYNTHESIS
		if ($test$plusargs("TRACE_HEARTBEAT") && wbs_valid && (minstret[19:0] == 20'h0)) begin
			$display("[HEARTBEAT] minstret=%h pc=%h inst=%h mode=%0d satp=%h trap=%b",
				minstret,
				wbs_pc,
				wbs_inst_bits,
				csru_priv_mode,
				satp_fetch_value,
				wbq_rdata.raise_trap);
		end
`endif
`ifndef SYNTHESIS
		if (($test$plusargs("TRACE_SYSCALL") || $test$plusargs("TRACE_ECALL")) &&
			wbs_valid &&
			wbs_inst_bits == 32'h00000073) begin
			$display("[ECALL] cycle=%h minstret=%h pc=%h mode=%0d trap=%b expt=%b cause=%0d nr=%0d(%s) a0=%h a1=%h a2=%h a3=%h a4=%h a5=%h sp=%h ra=%h satp=%h",
				debug_cycle,
				minstret,
				wbs_pc,
				csru_priv_mode,
				wbq_rdata.raise_trap,
				mems_expt.valid,
				mems_expt.cause,
				regfile[17],
				linux_syscall_name(regfile[17]),
				regfile[10],
				regfile[11],
				regfile[12],
				regfile[13],
				regfile[14],
				regfile[15],
				regfile[2],
				regfile[1],
				satp_fetch_value);
		end
`endif
`ifndef SYNTHESIS
		if ($test$plusargs("TRACE_PIPE") && debug_cycle[19:0] == 20'h0) begin
			$display("[PIPE] cycle=%h minstret=%h mode=%0d satp=%h id_v=%b id_pc=%h ex_v=%b ex_pc=%h ex_stall=%b mem_v=%b mem_pc=%h mem_stall=%b wb_v=%b wb_pc=%h i_rvalid=%b i_rready=%b d_v=%b d_rdy=%b d_rvalid=%b",
				debug_cycle,
				minstret,
				csru_priv_mode,
				satp_fetch_value,
				ids_valid,
				ids_pc,
				exs_valid,
				exs_pc,
				exs_stall,
				mems_valid,
				mems_pc,
				memu_stall,
				wbs_valid,
				wbs_pc,
				i_membus.rvalid,
				i_membus.rready,
				d_membus.valid,
				d_membus.ready,
				d_membus.rvalid);
		end
`endif
`ifndef SYNTHESIS
		if (
			$test$plusargs("TRACE_BRANCH_FRONTEND") &&
			exs_valid &&
			exq_rready &&
			!exq_rdata.expt.valid &&
			inst_is_br(exs_ctrl)
		) begin
			$display("[BR-EX] cycle=%0d pc=%016h inst=%08h taken=%0b target=%016h actual_next=%016h pred_taken=%0b pred_next=%016h correct=%0b redirect=%0b",
				debug_cycle,
				exs_pc,
				exs_inst_bits,
				ex_early_branch_taken,
				ex_early_branch_pc_next,
				ex_early_branch_actual_next_pc,
				exs_predicted_taken,
				exs_predicted_next_pc,
				ex_early_branch_prediction_correct,
				ex_early_branch_redirect);
		end
`endif
`ifndef SYNTHESIS
		if ($test$plusargs("TRACE_STRSIZE_LOOP") &&
			wbs_valid &&
			(wbs_pc >= Addr'(64'hffff_ffff_803d_e024)) &&
			(wbs_pc <= Addr'(64'hffff_ffff_803d_e032))) begin
			$display("[STRSIZE] cycle=%h minstret=%h pc=%h inst=%h rd=%0d wdata=%h a0=%h a1=%h a3=%h a5=%h a6=%h a7=%h s2=%h trap=%b",
				debug_cycle,
				minstret,
				wbs_pc,
				wbs_inst_bits,
				wbs_rd_addr,
				wbs_wb_data,
				regfile[10],
				regfile[11],
				regfile[13],
				regfile[15],
				regfile[16],
				regfile[17],
				regfile[18],
				wbq_rdata.raise_trap);
		end
`endif
`ifndef SYNTHESIS
		if ($test$plusargs("TRACE_STRSIZE_REDUCE") &&
			wbs_valid &&
			(wbs_pc >= Addr'(64'hffff_ffff_803d_dfee)) &&
			(wbs_pc <= Addr'(64'hffff_ffff_803d_e032)) &&
			(strsize_trace_count < UInt64'(200))) begin
			$display("[STRREDUCE] cycle=%h minstret=%h pc=%h inst=%h rd=%0d wdata=%h a0=%h a1=%h a3=%h a4=%h a5=%h a6=%h a7=%h s1=%h s2=%h s7=%h trap=%b",
				debug_cycle,
				minstret,
				wbs_pc,
				wbs_inst_bits,
				wbs_rd_addr,
				wbs_wb_data,
				regfile[10],
				regfile[11],
				regfile[13],
				regfile[14],
				regfile[15],
				regfile[16],
				regfile[17],
				regfile[9],
				regfile[18],
				regfile[23],
				wbq_rdata.raise_trap);
		end
`endif
`ifndef SYNTHESIS
		if ($test$plusargs("TRACE_STRSIZE_MULDIV") &&
			(exs_valid || exs_muldiv_rvalid) &&
			(exs_pc >= Addr'(64'hffff_ffff_803d_dfee)) &&
			(exs_pc <= Addr'(64'hffff_ffff_803d_e002)) &&
			(strsize_muldiv_trace_count < UInt64'(80))) begin
			$display("[STRMULDIV] cycle=%h pc=%h inst=%h valid=%b stall=%b req=%b ready=%b rvalid=%b accept=%b requested=%b rvalided=%b funct3=%b op32=%b rs1=%0d rs1_data=%h rs2=%0d rs2_data=%h op1=%h op2=%h result=%h",
				debug_cycle,
				exs_pc,
				exs_inst_bits,
				exs_valid,
				exs_stall,
				exs_muldiv_valid,
				exs_muldiv_ready,
				exs_muldiv_rvalid,
				exs_muldiv_accept,
				exs_muldiv_is_requested,
				exs_muldiv_rvalided,
				exs_ctrl.funct3,
				exs_ctrl.is_op32,
				exs_rs1_addr,
				exs_rs1_data,
				exs_rs2_addr,
				exs_rs2_data,
				exs_op1,
				exs_op2,
				exs_muldiv_result);
		end
`endif
`ifndef SYNTHESIS
		if ($test$plusargs("TRACE_PAYLOAD") && wbs_valid && wbs_pc >= Addr'('h8020_0000)) begin
			$display("[PAYLOAD] pc=%h inst=%h rd=%0d wdata=%h trap=%b expt=%b cause=%0d value=%h",
				wbs_pc,
				wbs_inst_bits,
				wbs_rd_addr,
				wbs_wb_data,
				wbq_rdata.raise_trap,
				mems_expt.valid,
				mems_expt.cause,
				mems_expt.value);
		end
`endif
	end


`ifdef SVCPU_FPGA_DEBUG
	// Observation only: MEM PC, pipeline/IRQ flags and retiring progress.
	// The board snapshots this bus through a JTAG request/ack handshake.
	assign led = {minstret[15:0], csru_priv_mode,
		mems_valid, mems_is_new, memu_stall, csru_raise_trap,
		external_seip, aclint.mtip,
		csru_debug_irq_flags,
		memu_debug_state, ids_valid, mems_pc[63], mems_pc[31:0]};
`else
	assign led = '0;
`endif

	/////////////DEBUG ////////////////
///////////////////////////////// DEBUG //////////////////////////////////
`ifdef PRINT_DEBUG

    // ---- ID 管理カウンタ ----
    logic [63:0] gen_inst_id;
    logic [63:0] id_inst_id;
    logic [63:0] ex_inst_id;
    logic [63:0] mem_inst_id;
    logic [63:0] wb_inst_id;

    // --- ID は combinational で gen_inst_id を反映 ---
    always_comb begin
        id_inst_id = gen_inst_id;
    end

    // ---- pipeline inst_id 移動 ----
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            gen_inst_id <= 64'd0;
            ex_inst_id  <= 64'd0;
            mem_inst_id <= 64'd0;
            wb_inst_id  <= 64'd0;
        end else begin
            if (i_membus.rready && i_membus.rvalid) begin
                gen_inst_id <= gen_inst_id + 1;
            end
            if (exq_wready && exq_wvalid) begin
                ex_inst_id <= id_inst_id;
            end
            if (memq_wready && memq_wvalid) begin
                mem_inst_id <= ex_inst_id;
            end
            if (wbq_wready && wbq_wvalid) begin
                wb_inst_id <= mem_inst_id;
            end
        end
    end

    // ---- clock カウンタ ----
    logic [63:0] clock_count;

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            clock_count <= 64'd1;
        end else begin
            clock_count <= clock_count + 1;

            $display("");
            $display("clock,%0d", clock_count);

            // ---------------- ID ----------------
            $display("id.valid,b,%b", ids_valid);
            if (ids_valid) begin
                $display("id.inst_id,d,%0d", id_inst_id);
                $display("id.addr,h,%h", ids_pc);
                $display("id.inst,h,%h", ids_inst_bits);
                $display("id.itype,b,%b", ids_ctrl.itype);
                $display("id.imm,h,%h", ids_imm);
                $display("id.expt.valid,b,%b", exq_wdata.expt.valid);
                if (exq_wdata.expt.valid) begin
                    $display("id.expt.cause,d,%0d", exq_wdata.expt.cause);
                    $display("id.expt.value,d,%0d", exq_wdata.expt.value);
                end
            end

            // ---------------- EX ----------------
            $display("ex.valid,b,%b", exs_valid);
            if (exs_valid) begin
                $display("ex.inst_id,d,%0d", ex_inst_id);
                $display("ex.addr,h,%h", exq_rdata.addr);
                $display("ex.inst,h,%h", exq_rdata.bits);
                $display("ex.expt.valid,b,%b", exq_rdata.expt.valid);
                if (exq_rdata.expt.valid) begin
                    $display("ex.expt.cause,d,%0d", exq_rdata.expt.cause);
                    $display("ex.expt.value,d,%0d", exq_rdata.expt.cause);
                end
                $display("ex.op1,h,%h", exs_op1);
                $display("ex.op2,h,%h", exs_op2);
                $display("ex.alu,h,%h", exs_alu_result);
                $display("ex.dhazard,b,%b", exs_data_hazard);
                $display("ex.muldiv.stall,b,%b", exs_muldiv_stall);

                if (exs_ctrl.is_muldiv && exs_muldiv_rvalid) begin
                    $display("ex.muldiv.result,h,%h", exs_muldiv_result);
                end
                if (inst_is_br(exs_ctrl)) begin
                    $display("ex.br take,b,%b", exs_brunit_take);
                end
            end

            // ---------------- MEM ----------------
            $display("mem.valid,b,%b", mems_valid);
            if (mems_valid) begin
                $display("mem.inst_id,d,%0d", mem_inst_id);
                $display("mem.addr,h,%h", memq_rdata.addr);
                $display("mem.inst,h,%h", memq_rdata.bits);
                $display("mem.stall,b,%b", memu_stall);

                if (inst_is_memop(mems_ctrl)) begin
                    $display("mem.is_load,b,%b", mems_ctrl.is_load);
                    $display("mem.memaddr,h,%h", memu_addr);

                    if (mems_ctrl.is_load) begin
                        if (!memu_stall) begin
                            $display("mem.rdata,h,%h", memu_rdata);
                        end
                    end else begin
                        $display("mem.wdata,h,%h", memq_rdata.rs2_data);
                    end
                end

                if (mems_ctrl.is_csr || csru_raise_trap) begin
                    $display("mem.csr.rdata,h,%h", csru_rdata);
                    $display("mem.csr.trap,b,%b", csru_raise_trap);
                    $display("mem.csr.vec,h,%h", csru_trap_vector);
                end

                if (memq_rdata.br_taken) begin
                    $display("mem.jump.addr,h,%h", memq_rdata.jump_addr);
                end
            end

            // ---------------- WB ----------------
            $display("wb.valid,b,%b", wbs_valid);
            if (wbs_valid) begin
                $display("wb.inst_id,d,%0d", wb_inst_id);
                $display("wb.addr,h,%h", wbq_rdata.addr);
                $display("wb.inst,h,%h", wbq_rdata.bits);
                $display("wb.trap,b,%b", wbq_rdata.raise_trap);

                if (wbs_ctrl.rwb_en && !wbq_rdata.raise_trap) begin
                    $display("wb.rd.wen,b,%b", wbs_ctrl.rwb_en);
                    $display("wb.rd.addr,d,%0d", wbs_rd_addr);
                    $display("wb.rd.data,h,%h", wbs_wb_data);
                end
            end

            // ---------------- flush ----------------
            if (control_hazard) begin
                $display("flush.if,b,1");
                $display("flush.id,b,1");
                $display("flush.ex,b,%b", mem_control_hazard);
            end
        end
    end

`endif

	////////////////////////FIFO/////////////////////
	fifo#(
		.DATA_WIDTH($bits(exq_type)),
		.WIDTH(1)
	)id_ex_fifo(
		.clk (clk),
		.rst (rst),
		.flush(control_hazard),
		.wready_two(),         // ← 追加
		.wready(exq_wready),
		.wvalid(exq_wvalid),
		.wdata(exq_wdata),
		.rready(exq_rready),
		.rvalid(exq_rvalid),
		.rdata(exq_rdata)
	);

	fifo#(
		.DATA_WIDTH($bits(memq_type)),
		.WIDTH(1)
	)ex_mem_fifo(
		.clk (clk),
		.rst (rst),
		.flush(mem_control_hazard),
		.wready(memq_wready),
		.wready_two(),         // ← 追加
		.wvalid(memq_wvalid),
		.wdata(memq_wdata),
		.rready(memq_rready),
		.rvalid(memq_rvalid),
		.rdata(memq_rdata)
	);


	fifo#(
		.DATA_WIDTH($bits(wbq_type)),
		.WIDTH(1)
	)mem_wbq_fifo(
		.clk (clk),
		.rst (rst),
		.flush(0),
		.wready(wbq_wready),
		.wready_two(),         // ← 追加
		.wvalid(wbq_wvalid),
		.wdata(wbq_wdata),
		.rready(wbq_rready),
		.rvalid(wbq_rvalid),
		.rdata(wbq_rdata)
	);


endmodule : core
