import eei::*;
import corectrl::*;

module csrunit (
	input  logic clk,
	input  logic rst,
`ifdef SVCPU_FPGA_DEBUG
	output logic [2:0] debug_irq_flags_o,
`endif
	input  logic valid,
	input  Addr  pc,
	input  Inst  inst_bits,
	input  InstCtrl ctrl,
	input  ExceptionInfo expt_info,
	input  logic [4:0]  rd_addr,
	input  logic [11:0] csr_addr,
	input  logic [4:0]  rs1_addr,
	input  UIntX rs1_data,
	input  logic can_intr,
`ifdef SVCPU_EXPERIMENTAL_ZAWRS
	input  logic wrs_tw_timeout,
	output logic wrs_irq_pending,
`endif
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
	input  logic [15:0] rvc_bits,
	input  logic fp_fpr_write_commit,
`endif
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
	output logic [2:0] fp_rm,
	input  logic [4:0] fp_fflags_set,
`endif
	output UIntX rdata,
	output PrivMode mode,
	output logic raise_trap,
	output Addr  trap_vector,
	output logic trap_return,
	output logic trap_interrupt_o,
	output CsrCause trap_cause_o,
	output PrivMode mem_priv_mode,
	output logic minstret_wen,
	output UInt64 minstret_wdata,
	output UIntX pmpcfg0_value,
	output UIntX pmpaddr0_value,
	output UIntX pmpaddr1_value,
	output UIntX pmpaddr2_value,
	output UIntX pmpaddr3_value,
	output UIntX pmpaddr4_value,
	output UIntX pmpaddr5_value,
	output UIntX pmpaddr6_value,
	output UIntX pmpaddr7_value,
	output UIntX satp_value,
	output logic sstatus_sum,
	output logic sstatus_mxr,
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	output logic pbmte,
`endif
`ifdef SVCPU_EXPERIMENTAL_SSNPM
	output logic [1:0] mem_pointer_mask,
`endif
	input  UInt64  minstret,
	input  logic external_meip,
	input  logic external_seip,
	aclint_if.slave aclint
);

//WMASK determines which bit can change or not. WARL can write anything but read legal.
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
	localparam UIntX FP_FS_WMASK = UIntX'(64'h0000_0000_0000_6000);
`else
	localparam UIntX FP_FS_WMASK = '0;
`endif
	localparam UIntX MSTATUS_WMASK = UIntX'(64'h0000_0000_007e_19aa) | FP_FS_WMASK;
	localparam UIntX MTVEC_WMASK  = 64'hffff_ffff_ffff_fffd; //MTVECは[1:0]はMODE設定
	// Delegatable causes implemented by this M/S/U, Sv39 core: 0–9, 12, 13, 15.
	localparam UIntX MEDELEG_WMASK = UIntX'(64'h0000_0000_0000_b3ff);
	localparam UIntX MIDELEG_WMASK  = UIntX'(64'h0000_0000_0000_0222);
	localparam UIntX MCOUNTEREN_WMASK  = UIntX'(64'h0000_0000_0000_0007);
	localparam UIntX MSCRATCH_WMASK = 64'hffff_ffff_ffff_ffff;
	localparam UIntX MEPC_WMASK   = 64'hffff_ffff_ffff_fffe;
	localparam UIntX MCAUSE_WMASK = 64'hffff_ffff_ffff_ffff;
	localparam UIntX MTVAL_WMASK  = 64'hffff_ffff_ffff_ffff;
	localparam UIntX MIP_WMASK  = UIntX'(64'h0000_0000_0000_0222);
	localparam UIntX MIE_WMASK  = UIntX'(64'h0000_0000_0000_0aaa);
	localparam UIntX MCYCLE_WMASK = 64'hffff_ffff_ffff_ffff;
	localparam UIntX MINSTRET_WMASK = 64'hffff_ffff_ffff_ffff;
	localparam UIntX SSTATUS_WMASK  = UIntX'(64'h0000_0000_000c_0122) | FP_FS_WMASK;
	// The supervisor can acknowledge SSIP, not STIP or SEIP.
	localparam UIntX SIP_WMASK      = UIntX'(64'h0000_0000_0000_0002);
	localparam UIntX SIE_WMASK      = UIntX'(64'h0000_0000_0000_0222);
	localparam UIntX SCOUNTEREN_WMASK  = UIntX'(64'h0000_0000_0000_0007);
	localparam UIntX SENVCFG_WMASK = UIntX'(1); // FIOM
	localparam UIntX STVEC_WMASK  = 64'hffff_ffff_ffff_fffd;
	localparam UIntX SSCRATCH_WMASK = 64'hffff_ffff_ffff_ffff;
	localparam UIntX SEPC_WMASK   = 64'hffff_ffff_ffff_fffe;
	localparam UIntX SCAUSE_WMASK = 64'hffff_ffff_ffff_ffff;
	localparam UIntX STVAL_WMASK  = 64'hffff_ffff_ffff_ffff;
	localparam UIntX SATP_WMASK   = 64'hffff_ffff_ffff_ffff;
	localparam logic [3:0] SATP_MODE_BARE = 4'd0;
	localparam logic [3:0] SATP_MODE_SV39 = 4'd8;

	// Implement the HPM CSR address ranges with zero active counters.
	// The read-only counter view is gated by privilege and counter enables.
	localparam logic [11:0] MENVCFG_ADDR         = 12'h30a;
	localparam logic [11:0] MCOUNTINHIBIT_ADDR   = 12'h320;
	localparam logic [11:0] MHPMEVENT_FIRST_ADDR = 12'h323;
	localparam logic [11:0] MHPMEVENT_LAST_ADDR  = 12'h33f;
	localparam logic [11:0] MHPMCOUNTER_FIRST_ADDR = 12'hb03;
	localparam logic [11:0] MHPMCOUNTER_LAST_ADDR  = 12'hb1f;
	localparam logic [11:0] HPMCOUNTER_FIRST_ADDR  = 12'hc03;
	localparam logic [11:0] HPMCOUNTER_LAST_ADDR   = 12'hc1f;

	// RV64 PMP exposes a 16-entry CSR bank with eight usable entries.
	// pmpcfg2 and pmpaddr8–15 are WARL zero and have no storage.
	localparam logic [11:0] PMPCFG2_ADDR = 12'h3a2;
	localparam logic [11:0] PMPADDR8_ADDR = 12'h3b8;
	localparam logic [11:0] PMPADDR15_ADDR = 12'h3bf;


	//read masks
	localparam UIntX SSTATUS_RMASK  = UIntX'(64'h8000_0003_000d_e762);


	//CSRR(W|S|C)かどうか
	logic is_wsc;
	assign is_wsc = ctrl.is_csr && ctrl.funct3[1:0] != 0;

	logic [4:0] csr_rs1_addr;
	assign csr_rs1_addr = inst_bits[19:15];

	logic is_mret;
	assign is_mret = (inst_bits == 32'h30200073);

	logic is_sret;
	assign is_sret = (inst_bits == 32'h10200073);

	logic is_wfi;
	assign is_wfi = (inst_bits == 32'h10500073);
`ifdef SVCPU_FPGA_DEBUG
	assign debug_irq_flags_o = {mstatus[3], mstatus[1], mip[5]};
`endif

	wire is_sfence_vma = inst_is_sfence_vma(inst_bits) || inst_is_sinval_vma(inst_bits);
	wire expt_translation_priv = mode == U &&
		(is_sfence_vma || inst_is_svinval_order(inst_bits));

`ifdef SVCPU_EXPERIMENTAL_SSTC
	localparam logic [11:0] STIMECMP_ADDR = 12'h14d;
	localparam UIntX STCE_MASK = UIntX'(1) << 63;
	UInt64 stimecmp;
	logic menvcfg_stce;
	wire expt_stimecmp_priv = ctrl.is_csr && csr_addr == STIMECMP_ADDR &&
		mode != M && (!menvcfg_stce || !mcounteren[1]);
`else
	localparam UIntX STCE_MASK = '0;
	wire menvcfg_stce = 1'b0;
	wire expt_stimecmp_priv = 1'b0;
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOZ
	localparam UIntX CBZE_MASK = UIntX'(1) << 7;
	logic menvcfg_cbze, senvcfg_cbze;
	wire expt_cbo_zero_priv = inst_cbo(ctrl) == CBO_ZERO &&
		((mode != M && !menvcfg_cbze) || (mode == U && !senvcfg_cbze));
`else
	localparam UIntX CBZE_MASK = '0;
	wire menvcfg_cbze = 1'b0;
	wire senvcfg_cbze = 1'b0;
	wire expt_cbo_zero_priv = 1'b0;
`endif

`ifdef SVCPU_EXPERIMENTAL_ZICBOM
	localparam UIntX CBOM_MASK = UIntX'(7) << 4;
	logic [2:0] menvcfg_cbom, senvcfg_cbom;
	wire expt_cbo_maint_priv = mode != M &&
		((inst_cbo(ctrl) == CBO_INVAL &&
		  (menvcfg_cbom[1:0] == 0 || (mode == U && senvcfg_cbom[1:0] == 0))) ||
		 ((inst_cbo(ctrl) == CBO_CLEAN || inst_cbo(ctrl) == CBO_FLUSH) &&
		  (!menvcfg_cbom[2] || (mode == U && !senvcfg_cbom[2]))));
	function automatic logic [2:0] cbo_maint_warl(input logic [2:0] old_value, value);
		return {value[2], value[1:0] == 2'b10 ? old_value[1:0] : value[1:0]};
	endfunction
`else
	localparam UIntX CBOM_MASK = '0;
	wire [2:0] menvcfg_cbom = '0, senvcfg_cbom = '0;
	wire expt_cbo_maint_priv = 1'b0;
`endif
	wire expt_cbo_priv = expt_cbo_zero_priv || expt_cbo_maint_priv;

`ifdef SVCPU_EXPERIMENTAL_ZAWRS
	// Follow WFI wakeup rules: honor local enables, regardless of global
	// MIE/SIE or delegation. A wakeup need not enter the trap handler.
	assign wrs_irq_pending = |(mip & mie);
	wire expt_wrs_timeout = wrs_tw_timeout && mode != M && mstatus[21];
`else
	wire expt_wrs_timeout = 1'b0;
`endif

`ifdef SVCPU_EXPERIMENTAL_SSNPM
	localparam UIntX PMM_MASK = UIntX'(3) << 32;
	logic [1:0] senvcfg_pmm;
	// In this non-H core Ssnpm controls U-mode, including MPRV with MPP=U.
	assign mem_pointer_mask = (mem_priv_mode == U && !sstatus_mxr) ? senvcfg_pmm : 2'b00;
`else
	localparam UIntX PMM_MASK = '0;
	wire [1:0] senvcfg_pmm = '0;
`endif

	// will_not_write_csr: CSRRSI / CSRRCI で rs1=0 のとき → 読み取り専用動作
	logic will_not_write_csr;
	assign will_not_write_csr =
		((ctrl.funct3[1:0] == 2'b10) || (ctrl.funct3[1:0] == 2'b11))
		&& (csr_rs1_addr == 5'd0);

	logic csr_write_en;
	assign csr_write_en = is_wsc && !will_not_write_csr;

	logic csr_implemented;
	assign csr_implemented = csr_is_implemented(csr_addr);

	logic csr_is_menvcfg;
	logic csr_is_mcountinhibit;
	logic csr_is_mhpmevent;
	logic csr_is_mhpmcounter;
	logic csr_is_hpmcounter;

	assign csr_is_menvcfg = (csr_addr == MENVCFG_ADDR);
	assign csr_is_mcountinhibit = (csr_addr == MCOUNTINHIBIT_ADDR);
	assign csr_is_mhpmevent =
		(csr_addr >= MHPMEVENT_FIRST_ADDR) &&
		(csr_addr <= MHPMEVENT_LAST_ADDR);
	assign csr_is_mhpmcounter =
		(csr_addr >= MHPMCOUNTER_FIRST_ADDR) &&
		(csr_addr <= MHPMCOUNTER_LAST_ADDR);
	assign csr_is_hpmcounter =
		(csr_addr >= HPMCOUNTER_FIRST_ADDR) &&
		(csr_addr <= HPMCOUNTER_LAST_ADDR);

	logic expt_unimplemented_csr;
	assign expt_unimplemented_csr = ctrl.is_csr && !csr_implemented;

`ifdef SVCPU_EXPERIMENTAL_FP_STATE
	localparam logic [11:0] FFLAGS_ADDR = 12'h001;
	localparam logic [11:0] FRM_ADDR = 12'h002;
	localparam logic [11:0] FCSR_ADDR = 12'h003;
	logic [7:0] fcsr;
	wire expt_fp_off = (mstatus[14:13] == 2'b00) &&
		((ctrl.is_csr && csr_is_fp(csr_addr)) || ctrl.fp_op != FP_NONE);
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
	assign fp_rm = (ctrl.funct3 == 3'b111) ? fcsr[7:5] : ctrl.funct3;
	// Reserved static/dynamic encodings trap without modifying FP state.
	wire expt_fp_rm = fp_uses_rm(ctrl.fp_op) && (fp_rm > 3'd4);
`endif
`else
	wire expt_fp_off = 1'b0;
`endif
`ifndef SVCPU_EXPERIMENTAL_FP_ARITH
	wire expt_fp_rm = 1'b0;
`endif

	// expt_write_readonly_csr: 書き込み系で、書き込み禁止CSRにアクセスしたとき
	logic expt_write_readonly_csr;
	assign expt_write_readonly_csr =
		csr_write_en && (csr_addr[11:10] == 2'b11);

	logic expt_csr_priv_violation;
	assign expt_csr_priv_violation = is_wsc && (csr_addr[9:8] > mode);

	logic expt_zicntr_priv;
	logic zicntr_denied_S;
	assign zicntr_denied_S =
		(csr_addr == CYCLE)   ? !mcounteren[0] :
		(csr_addr == TIME)    ? !mcounteren[1] :
		(csr_addr == INSTRET) ? !mcounteren[2] :
		// The HPM enable bits in mcounteren are hardwired to zero.
		csr_is_hpmcounter;

	logic zicntr_denied_U;
	assign zicntr_denied_U =
		(csr_addr == CYCLE)   ? !scounteren[0] :
		(csr_addr == TIME)    ? !scounteren[1] :
		(csr_addr == INSTRET) ? !scounteren[2] :
										1'b0;

	assign expt_zicntr_priv =
		is_wsc &&
		((mode == S && zicntr_denied_S) ||
		 (mode == U && (zicntr_denied_S || zicntr_denied_U)));

	logic expt_trap_return_priv;
	assign expt_trap_return_priv = (is_mret && mode < M) || (is_sret && (mode < S || (mode == S && mstatus_tsr)));
	//attempt to execute trap return instruction in low privilege level

	logic expt_tvm_priv;
	assign expt_tvm_priv = mode == S && mstatus_tvm && (is_sfence_vma || (ctrl.is_csr && csr_addr == SATP));

	// RV64 with the existing I/M/A/C/S/U bits. Advertise F/D only in the GC simulator.
	localparam logic [25:0] MISA_EXTENSIONS = 26'h141105
`ifdef SVCPU_EXPERIMENTAL_BITMANIP
		| (26'd1 << 1)  // B comprises Zba, Zbb and Zbs.
`endif
`ifdef SVCPU_EXPERIMENTAL_RV64GC
		| (26'd1 << 5) | (26'd1 << 3)
`endif
		;
	UIntX misa;
	assign misa = {2'd2, {(XLEN-28){1'b0}}, MISA_EXTENSIONS};

	UIntX mhartid = 0;
	UIntX mstatus, mtvec, mideleg, mie, mip, mip_reg, mscratch, mepc, mcause, mtval;
	UIntX pmpcfg0, pmpaddr0, pmpaddr1, pmpaddr2, pmpaddr3, pmpaddr4, pmpaddr5, pmpaddr6, pmpaddr7;
	UIntX satp;
	UInt32 mcounteren;
	UInt64 mcycle, medeleg;
	logic [2:0] trace_post_timer_count;
	logic trace_timer_active;
	UInt64 trace_post_timer_last_minstret;
	UInt64 trace_timer_start_minstret;

	initial begin
`ifndef SYNTHESIS
		if (!$value$plusargs("TRACE_TIMER_MINSTRET=%h", trace_timer_start_minstret)) begin
			trace_timer_start_minstret = '0;
		end
`endif
	end

	assign pmpcfg0_value = pmpcfg0;
	assign pmpaddr0_value = pmpaddr0;
	assign pmpaddr1_value = pmpaddr1;
	assign pmpaddr2_value = pmpaddr2;
	assign pmpaddr3_value = pmpaddr3;
	assign pmpaddr4_value = pmpaddr4;
	assign pmpaddr5_value = pmpaddr5;
	assign pmpaddr6_value = pmpaddr6;
	assign pmpaddr7_value = pmpaddr7;

	// L locks its own address even with A=OFF. A locked TOR entry also
	// locks the preceding address, which supplies its lower bound.
	logic [7:0] pmpaddr_locked;
	genvar pmp_lock_index;
	generate
		for (pmp_lock_index = 0; pmp_lock_index < 7; pmp_lock_index = pmp_lock_index + 1) begin : g_pmpaddr_lock
			localparam int BIT_BASE = 8*pmp_lock_index;
			assign pmpaddr_locked[pmp_lock_index] = pmpcfg0[BIT_BASE + 7] ||
				(pmpcfg0[BIT_BASE + 15] && pmpcfg0[BIT_BASE + 11 +: 2] == 2'b01);
		end
	endgenerate
	assign pmpaddr_locked[7] = pmpcfg0[63];

	assign satp_value = satp;
	assign sstatus_sum = mstatus[18];
	assign sstatus_mxr = mstatus[19];

	// STIP comes from the compare only while STCE is enabled.
	wire supervisor_timer_pending =
`ifdef SVCPU_EXPERIMENTAL_SSTC
		menvcfg_stce ? (aclint.mtime >= stimecmp) :
`endif
		mip_reg[5];
	assign mip = (mip_reg & ~(UIntX'(64'h0000_0000_0000_08a8))) | {
		{(XLEN - 12){1'b0}},
		external_meip, // MEIP
		1'b0, // 0
		external_seip, // SEIP
		1'b0, // 0
		aclint.mtip, // MTIP
		1'b0, // 0
		supervisor_timer_pending, // STIP
		1'b0, // 0
		aclint.msip, //MSIP
		1'b0, // 0
		1'b0, // SSIP
		1'b0 // 0
	};



	//mstatus bits

	logic mstatus_tsr;
	assign mstatus_tsr = mstatus[22];

	logic mstatus_tvm;
	assign mstatus_tvm = mstatus[20];

	logic mstatus_mprv;
	assign mstatus_mprv = mstatus[17];

	PrivMode mstatus_mpp;
	assign mstatus_mpp = PrivMode'(mstatus[12:11]);
	assign mem_priv_mode = (mode == M && mstatus_mprv) ? mstatus_mpp : mode;

	PrivMode mstatus_spp;
	assign mstatus_spp = (mstatus[8]) ? S : U;

	logic mstatus_mpie;
	assign mstatus_mpie = mstatus[7];

	logic mstatus_mie;
	assign mstatus_mie = mstatus[3];

	logic mstatus_sie;
	assign mstatus_sie = mstatus[1];

	//Supevisor mode CSR
	UIntX  sstatus , stvec, sscratch, sip, sie, sepc, scause, stval;
	UIntX mstatus_read;
	always_comb begin
		mstatus_read = mstatus;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		// SD is a read-only summary. Neither VS nor XS is implemented.
		mstatus_read[XLEN-1] = mstatus[14:13] == 2'b11;
`endif
	end
	assign sstatus = mstatus_read & SSTATUS_RMASK;
	UInt32 scounteren;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	localparam UIntX PBMTE_MASK = UIntX'(1) << 62;
`else
	localparam UIntX PBMTE_MASK = '0;
	wire pbmte = 1'b0;
`endif
	// The memory pipeline already orders memory and I/O conservatively.
	logic menvcfg_fiom, senvcfg_fiom;

	// Supervisor interrupt CSRs are the delegated views of MIP and MIE.
	assign sip = mip & mideleg;
	assign sie = mie & mideleg;

	//Interrupt to M-mode
	UIntX interrupt_pending_mmode;
	assign interrupt_pending_mmode = mip & mie & ~mideleg;
	logic raise_interrupt_mmode;
	assign raise_interrupt_mmode = (mode != M || mstatus_mie) && interrupt_pending_mmode != 0;

	UIntX interrupt_cause_mmode;
	assign interrupt_cause_mmode =
		interrupt_pending_mmode[11] ? MACHINE_EXTERNAL_INTERRUPT :
		interrupt_pending_mmode[3] ? MACHINE_SOFTWARE_INTERRUPT :
		interrupt_pending_mmode[7] ? MACHINE_TIMER_INTERRUPT :
		interrupt_pending_mmode[9] ? SUPERVISOR_EXTERNAL_INTERRUPT :
		interrupt_pending_mmode[1] ? SUPERVISOR_SOFTWARE_INTERRUPT :
		interrupt_pending_mmode[5] ? SUPERVISOR_TIMER_INTERRUPT :
							UIntX'(0);

	//Interrupt to S-mode
	UIntX interrupt_pending_smode;
	assign interrupt_pending_smode = sip & sie;
	logic raise_interrupt_smode;
	assign raise_interrupt_smode = (mode < S || (mode == S && mstatus_sie)) && interrupt_pending_smode != 0;

	UIntX interrupt_cause_smode;
	assign interrupt_cause_smode =
		interrupt_pending_smode[9] ? SUPERVISOR_EXTERNAL_INTERRUPT :
		interrupt_pending_smode[1] ? SUPERVISOR_SOFTWARE_INTERRUPT :
		interrupt_pending_smode[5] ? SUPERVISOR_TIMER_INTERRUPT :
							UIntX'(0);


		//Interrupt
	logic raise_interrupt;
	assign raise_interrupt = valid && can_intr && (raise_interrupt_mmode || raise_interrupt_smode);

	UIntX interrupt_cause;
	assign interrupt_cause = (raise_interrupt_mmode) ? interrupt_cause_mmode : interrupt_cause_smode;

	Addr interrupt_xtvec;
	assign interrupt_xtvec = (interrupt_mode == M) ? mtvec: stvec;

	Addr interrupt_vector;
	assign interrupt_vector = (interrupt_xtvec[0] == 0) ? {interrupt_xtvec[XLEN-1 : 2], 2'b0} : { (interrupt_xtvec[XLEN-1:2] + interrupt_cause[XLEN-1-2:0]),2'b0}; //vectored

	PrivMode interrupt_mode;
	assign interrupt_mode = (raise_interrupt_mmode) ? M : S ;

	//Exception
	logic raise_expt;
	assign raise_expt = valid && (expt_info.valid || expt_unimplemented_csr || expt_write_readonly_csr || expt_csr_priv_violation || expt_zicntr_priv || expt_trap_return_priv || expt_tvm_priv || expt_fp_off || expt_fp_rm || expt_translation_priv || expt_stimecmp_priv || expt_cbo_priv || expt_wrs_timeout);
	UIntX expt_cause ;
	always_comb begin
		if(expt_info.valid) begin
			expt_cause = expt_info.cause;
		end else if (expt_unimplemented_csr || expt_fp_off || expt_fp_rm || expt_translation_priv || expt_stimecmp_priv || expt_cbo_priv || expt_wrs_timeout) begin
			expt_cause = ILLEGAL_INSTRUCTION;
		end else if (expt_write_readonly_csr) begin
			expt_cause = ILLEGAL_INSTRUCTION;
		end else if (expt_csr_priv_violation) begin
			expt_cause = ILLEGAL_INSTRUCTION;
		end else if (expt_zicntr_priv) begin
			expt_cause = ILLEGAL_INSTRUCTION;
		end else if (expt_trap_return_priv) begin
			expt_cause = ILLEGAL_INSTRUCTION;
		end else if (expt_tvm_priv) begin
			expt_cause = ILLEGAL_INSTRUCTION;
		end else begin
			expt_cause = '0;
		end
	end

	UIntX expt_value;
	always_comb begin
		if (expt_info.valid)begin
			expt_value = expt_info.value;
		end else if (expt_cause == ILLEGAL_INSTRUCTION) begin
			expt_value =
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
				// Report fetched bits, not the decompressed FLD/FSD.
				ctrl.is_rvc ? UIntX'(rvc_bits) :
`endif
				UIntX'(inst_bits);
		end else begin
			expt_value = '0;
		end
	end

	Addr expt_xtvec;
	assign expt_xtvec = (expt_mode == M) ? mtvec : stvec;

	Addr expt_vector;
	assign expt_vector = {expt_xtvec[XLEN-1 : 2], 2'b0};

	PrivMode expt_mode;
	assign expt_mode = (mode == M || !medeleg[expt_cause[5:0]]) ? M : S;

	// Trap Return
	assign trap_return = valid && (is_mret || is_sret) && !raise_expt && !raise_interrupt;
	PrivMode trap_return_mode;
	assign trap_return_mode = (is_mret) ? mstatus_mpp : mstatus_spp;
	Addr trap_return_vector ;
	assign trap_return_vector = (is_mret) ? mepc : sepc;


	//Trap
	assign raise_trap  = raise_expt || raise_interrupt || trap_return;

	UIntX  trap_cause ;
	assign trap_cause =
    raise_expt      ? expt_cause :
    raise_interrupt ? interrupt_cause :
                      UIntX'(0);

	assign trap_interrupt_o = raise_interrupt;
	assign trap_cause_o = CsrCause'(trap_cause);

	assign trap_vector =
		raise_expt      ? expt_vector :
		raise_interrupt ? interrupt_vector :
		trap_return     ? trap_return_vector :
						UIntX'(0);

	PrivMode trap_mode_next;
	assign trap_mode_next =
		raise_expt      ? expt_mode :
		raise_interrupt ? interrupt_mode :
		trap_return     ? trap_return_mode :
						  U;   // enum名は環境に合わせて



	UIntX wdata;
	UIntX wmask;
	UInt64 minstret_next;

	logic [XLEN-1:0] wsource; //always_comb の外で定義

	always_comb begin
		// read
		case (csr_addr)
			MVENDORID: rdata = '0;
			MARCHID : rdata = '0;
			MISA    : rdata = misa;
			MIMPID  : rdata = MACHINE_IMPLEMENTATION_ID;
			MHARTID : rdata = mhartid;
			MCONFIGPTR: rdata = '0; // No machine configuration data structure.
			MSTATUS : rdata = mstatus_read;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
			FFLAGS_ADDR : rdata = UIntX'(fcsr[4:0]);
			FRM_ADDR    : rdata = UIntX'(fcsr[7:5]);
			FCSR_ADDR   : rdata = UIntX'(fcsr);
`endif
			MTVEC   : rdata = mtvec;
			MEDELEG   : rdata = medeleg;
			MIDELEG   : rdata = mideleg;
			MIP   : rdata = mip;
			MIE   : rdata = mie;
			MCOUNTEREN   : rdata = {{(XLEN-32){1'b0}},mcounteren};
			MENVCFG_ADDR : rdata = UIntX'(menvcfg_fiom) |
				(menvcfg_cbze ? CBZE_MASK : '0) | (menvcfg_stce ? STCE_MASK : '0) |
				(UIntX'(menvcfg_cbom) << 4) | (pbmte ? PBMTE_MASK : '0);
`ifdef SVCPU_EXPERIMENTAL_SSTC
			STIMECMP_ADDR : rdata = stimecmp;
`endif
			PMPCFG0 : rdata = pmpcfg0;
			PMPADDR0 : rdata = pmpaddr0;
			PMPADDR1 : rdata = pmpaddr1;
			PMPADDR2 : rdata = pmpaddr2;
			PMPADDR3 : rdata = pmpaddr3;
			PMPADDR4 : rdata = pmpaddr4;
			PMPADDR5 : rdata = pmpaddr5;
			PMPADDR6 : rdata = pmpaddr6;
			PMPADDR7 : rdata = pmpaddr7;
			MCYCLE  : rdata = mcycle;
			MINSTRET: rdata = minstret;
			MSCRATCH: rdata = mscratch;
			MEPC    : rdata = mepc;
			MCAUSE  : rdata = mcause;
			MTVAL   : rdata = mtval;
			SSTATUS   : rdata = sstatus;
			SCOUNTEREN : rdata = {{(XLEN - 32){1'b0}}, scounteren};
			SENVCFG   : rdata = UIntX'(senvcfg_fiom) | (senvcfg_cbze ? CBZE_MASK : '0) |
				(UIntX'(senvcfg_cbom) << 4) | (UIntX'(senvcfg_pmm) << 32);
			STVEC   : rdata = stvec;
			SSCRATCH : rdata = sscratch;
			SEPC    : rdata = sepc;
			SCAUSE  : rdata = scause;
			STVAL   : rdata = stval;
			SIP     : rdata = sip;
			SIE     : rdata = sie;
			SATP    : rdata = satp;
			CYCLE   : rdata = mcycle;
			TIME    : rdata = aclint.mtime;
			INSTRET : rdata = minstret;
			default: begin
				if (csr_is_mcountinhibit ||
					csr_is_mhpmevent ||
					csr_is_mhpmcounter ||
					csr_is_hpmcounter) begin
					rdata = '0;
				end else begin
					rdata = '0;
				end
			end
		endcase

		// write mask
		case (csr_addr)
			MSTATUS  : wmask = MSTATUS_WMASK;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
			FFLAGS_ADDR : wmask = UIntX'(8'h1f);
			FRM_ADDR    : wmask = UIntX'(8'h07);
			FCSR_ADDR   : wmask = UIntX'(8'hff);
`endif
			MTVEC    : wmask = MTVEC_WMASK;
			MEDELEG    : wmask = MEDELEG_WMASK;
			MIDELEG    : wmask = MIDELEG_WMASK;
				MIP      : wmask = MIP_WMASK & ~(menvcfg_stce ? UIntX'(32) : '0);
				MIE      : wmask = MIE_WMASK;
				MCYCLE   : wmask = MCYCLE_WMASK;
				MINSTRET : wmask = MINSTRET_WMASK;
				MCOUNTEREN : wmask = MCOUNTEREN_WMASK;
				MENVCFG_ADDR : wmask = UIntX'(1) | CBZE_MASK | STCE_MASK | CBOM_MASK | PBMTE_MASK;
`ifdef SVCPU_EXPERIMENTAL_SSTC
				STIMECMP_ADDR : wmask = '1;
`endif
			PMPCFG0 : wmask = PMPCFG0_WMASK;
			PMPADDR0 : wmask = PMPADDR_WMASK;
			PMPADDR1 : wmask = PMPADDR_WMASK;
			PMPADDR2 : wmask = PMPADDR_WMASK;
			PMPADDR3 : wmask = PMPADDR_WMASK;
			PMPADDR4 : wmask = PMPADDR_WMASK;
			PMPADDR5 : wmask = PMPADDR_WMASK;
			PMPADDR6 : wmask = PMPADDR_WMASK;
			PMPADDR7 : wmask = PMPADDR_WMASK;
			MSCRATCH : wmask = MSCRATCH_WMASK;
			MEPC     : wmask = MEPC_WMASK;
			MCAUSE   : wmask = MCAUSE_WMASK;
			MTVAL    : wmask = MTVAL_WMASK;
			SSTATUS  : wmask = SSTATUS_WMASK;
			SCOUNTEREN : wmask = SCOUNTEREN_WMASK;
			SENVCFG  : wmask = SENVCFG_WMASK | CBZE_MASK | CBOM_MASK | PMM_MASK;
			STVEC : wmask = STVEC_WMASK;
			SSCRATCH : wmask = SSCRATCH_WMASK;
			SEPC : wmask = SEPC_WMASK;
			SCAUSE : wmask = SCAUSE_WMASK;
			STVAL : wmask = STVAL_WMASK;
			SIP : wmask = SIP_WMASK & mideleg;
			SIE : wmask = SIE_WMASK & mideleg;
			SATP : wmask = SATP_WMASK;
			default: begin
				// HPM CSRs are implemented as WARL-zero registers while the
				// reference model is configured with zero active counters.
				if (csr_is_mcountinhibit ||
					csr_is_mhpmevent ||
					csr_is_mhpmcounter ||
					csr_is_hpmcounter) begin
					wmask = '0;
				end else begin
					wmask = '0;
				end
			end
		endcase

		// wsource
		// (funct3[2] == 1 : immediate → inst[19:15] is used as zimm)
		if (ctrl.funct3[2]) begin
			wsource = {{(XLEN-5){1'b0}}, csr_rs1_addr};
		end else begin
			wsource = rs1_data;
		end

		// wdata (CSRRS, CSRRC, etc.)
		case (ctrl.funct3[1:0])
			2'b01:  wdata = wsource;            // CSRRW / CSRRWI
			2'b10:  wdata = rdata | wsource;    // CSRRS / CSRRSI
			2'b11:  wdata = rdata & ~wsource;   // CSRRC / CSRRCI
			default: wdata = 'x;
		endcase

		// mip.SEIP reads software pending OR the external input, but changing
		// the CSR must never latch the external input into software pending.
		if (csr_addr == MIP) begin
			case (ctrl.funct3[1:0])
				2'b10: wdata[9] = mip_reg[9] | wsource[9];
				2'b11: wdata[9] = mip_reg[9] & ~wsource[9];
				default: ; // Full write uses the source bit.
			endcase
		end
		// apply write mask
		wdata = (wdata & wmask) | (rdata & ~wmask);
		minstret_next = UInt64'(wdata);
	end

	assign minstret_wen = valid && csr_write_en && !raise_trap && csr_addr == MINSTRET;
	assign minstret_wdata = minstret_next;

	UIntX setssip;
	assign setssip = {{(XLEN - 2){1'b0}}, aclint.setssip, 1'b0 };
	UIntX setstip;
	assign setstip = {{(XLEN - 6){1'b0}}, (aclint.setstip && !menvcfg_stce), 5'b0 };
	UIntX set_s_interrupt_pending;
	assign set_s_interrupt_pending = setssip | setstip;

	Addr xepc;

	//WARL: Write Any Read Legal対応
	function automatic UIntX validate_satp(
		input UIntX current,
		input UIntX value
	);
		unique case (value[63:60])
			SATP_MODE_BARE: validate_satp = '0;
			SATP_MODE_SV39: validate_satp = value;
			default:        validate_satp = current;
		endcase
	endfunction

	always_ff @(posedge clk or negedge rst) begin
		if (!rst) begin
			mode     <=  M;
			mstatus  <=  MSTATUS_UXL | MSTATUS_SXL;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
			fcsr     <= '0;
`endif
			mtvec    <= '0;
			medeleg    <= '0;
			mideleg    <= '0;
			mie      <= '0;
			mip_reg  <= '0;
			pmpcfg0  <= '0;
			pmpaddr0 <= '0;
			pmpaddr1 <= '0;
			pmpaddr2 <= '0;
			pmpaddr3 <= '0;
			pmpaddr4 <= '0;
			pmpaddr5 <= '0;
			pmpaddr6 <= '0;
			pmpaddr7 <= '0;
			satp <= '0;
			mcounteren <= '0;
			mscratch <= '0;
			mcycle   <= '0;
			mepc     <= '0;
			mcause   <= '0;
			mtval    <= '0;
			scounteren <= '0;
			menvcfg_fiom <= 1'b0;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
			pbmte <= 1'b0;
`endif
`ifdef SVCPU_EXPERIMENTAL_SSTC
			menvcfg_stce <= 1'b0;
			stimecmp <= '1;
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOZ
			menvcfg_cbze <= 1'b0;
			senvcfg_cbze <= 1'b0;
`endif
			senvcfg_fiom <= 1'b0;
`ifdef SVCPU_EXPERIMENTAL_SSNPM
			senvcfg_pmm <= 2'b00;
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
			menvcfg_cbom <= '0;
			senvcfg_cbom <= '0;
`endif
			stvec <= '0;
			sscratch <= '0;
			sepc <= '0;
			scause <= '0;
			stval <= '0;
			trace_post_timer_count <= '0;
			trace_timer_active <= 1'b0;
			trace_post_timer_last_minstret <= '0;
		end else begin
			mcycle += 1;
			mip_reg <= mip_reg | set_s_interrupt_pending;
			if (valid) begin
`ifndef SYNTHESIS
				if ($test$plusargs("TRACE_TIMER_IRQ") &&
					minstret >= trace_timer_start_minstret &&
					trace_post_timer_count != 0 &&
					minstret != trace_post_timer_last_minstret &&
					!raise_trap) begin
					$display("[TIMER-POST] minstret=%h pc=%h inst=%h mode=%0d mtime=%h mtip=%0b mip=%h mip_reg=%h sip=%h mstatus=%h count=%0d",
						minstret,
						pc,
						inst_bits,
						mode,
						aclint.mtime,
						aclint.mtip,
						mip,
						mip_reg,
						sip,
						mstatus,
						trace_post_timer_count);
					trace_post_timer_count <= trace_post_timer_count - 1'b1;
					trace_post_timer_last_minstret <= minstret;
				end
`endif
				if (raise_trap) begin
`ifndef SYNTHESIS
					if ($test$plusargs("TRACE_TRAP")) begin
						$display("[TRAP] pc=%h inst=%h mode=%0d expt=%b intr=%b ret=%b cause=%h tval=%h vector=%h next_mode=%0d satp=%h stvec=%h mtvec=%h",
							pc,
							inst_bits,
							mode,
							raise_expt,
							raise_interrupt,
							trap_return,
							trap_cause,
							expt_value,
							trap_vector,
							trap_mode_next,
							satp,
							stvec,
							mtvec);
					end
`endif
`ifndef SYNTHESIS
					if ($test$plusargs("TRACE_TIMER_IRQ") &&
						minstret >= trace_timer_start_minstret &&
						raise_interrupt &&
						(trap_cause == SUPERVISOR_TIMER_INTERRUPT || trap_cause == MACHINE_TIMER_INTERRUPT)) begin
						$display("[TIMER-ENTRY] pc=%h mode=%0d cause=%h vector=%h next_mode=%0d mtime=%h mtip=%0b mip=%h mip_reg=%h sip=%h mstatus=%h",
							pc,
							mode,
							trap_cause,
							trap_vector,
							trap_mode_next,
							aclint.mtime,
							aclint.mtip,
							mip,
							mip_reg,
							sip,
							mstatus);
					end
`endif
					if (raise_expt || raise_interrupt) begin
						if (raise_interrupt &&
							(trap_cause == SUPERVISOR_TIMER_INTERRUPT || trap_cause == MACHINE_TIMER_INTERRUPT)) begin
							trace_timer_active <= 1'b1;
						end
						if (raise_expt)begin
							xepc = pc; //exception
						end else if (raise_interrupt && is_wfi) begin
							xepc = pc + 4;
						end else begin
							xepc = pc;
						end
						if (trap_mode_next == M) begin
							mepc <= xepc;
							mcause <= trap_cause;
							if (raise_expt) begin
								mtval <= expt_value;
							end else begin
								mtval <= '0;
							end
							//save mstatus.mie to mstatus.mpie
							//and set mstatus.mie = 0
							mstatus[7] <= mstatus[3];
							mstatus[3] <= 0;
							//save current priviledge level to mstatus.mpp
							mstatus[12:11] <= mode;
						end else begin
							sepc <= xepc;
							scause <= trap_cause;
							if (raise_expt) begin
								stval <= expt_value;
							end else begin
								stval <= '0;
							end
							//save sstatus.sie to sstatus.spie
							//and set sstatus.sie = 0
							mstatus[5] <= mstatus[1];
							mstatus[1] <= 0;
							//save current privilege mode (S or U) to sstatus.spp
							mstatus[8] <= mode[0];
						end
					end else if (trap_return) begin
						// An xRET to S/U must not leave M-mode's effective
						// memory-privilege override active on a later trap.
						if (trap_return_mode != M)
						    mstatus[17] <= 1'b0;
`ifndef SYNTHESIS
						if ($test$plusargs("TRACE_TIMER_IRQ") &&
							minstret >= trace_timer_start_minstret &&
							trace_timer_active) begin
							$display("[TIMER-RETURN] pc=%h mode=%0d sret=%0b mret=%0b vector=%h next_mode=%0d mtime=%h mtip=%0b mip=%h mip_reg=%h sip=%h mstatus=%h",
								pc,
								mode,
								is_sret,
								is_mret,
								trap_vector,
								trap_mode_next,
								aclint.mtime,
								aclint.mtip,
								mip,
								mip_reg,
								sip,
								mstatus);
						end
`endif
						if (is_mret) begin
							//save mstatus.mie to mstatus.mipe
							// and set mstatus.mpie = 1
							mstatus[3] <= mstatus[7];
							mstatus[7] <= 1'b1;
							// set mstatus.mpp = U (least priviledge level)
							mstatus[12:11] <= U;
						end else if (is_sret) begin
							//set sstatus.sie = sstatus.spie
							//    sstatus.spie = 1
							mstatus[1] <= mstatus[5];
							mstatus[5] <= 1'b1;
							//set sstatus.spp <= U
							mstatus[8] <= 0;
						end
						if (trace_timer_active) begin
							trace_post_timer_count <= 3'd4;
							trace_post_timer_last_minstret <= minstret;
							trace_timer_active <= 1'b0;
						end
					end
					mode <= trap_mode_next;
				end else begin
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
					if (fp_fpr_write_commit || (csr_write_en && csr_is_fp(csr_addr)))
						mstatus[14:13] <= 2'b11;
`endif
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
					// FP compare writes a GPR but can still modify FP state.
					if (|(fp_fflags_set & ~fcsr[4:0])) begin
						fcsr[4:0] <= fcsr[4:0] | fp_fflags_set;
						mstatus[14:13] <= 2'b11;
					end
`endif
					if (csr_write_en) begin
`ifndef SYNTHESIS
						if ($test$plusargs("TRACE_CSR") && (
							csr_addr == MSTATUS ||
							csr_addr == SSTATUS ||
							csr_addr == MTVEC ||
							csr_addr == STVEC ||
							csr_addr == MEDELEG ||
							csr_addr == MIDELEG ||
							csr_addr == MIE ||
							csr_addr == SIE ||
							csr_addr == MIP ||
							csr_addr == SIP ||
							csr_addr == SATP
						)) begin
							$display("[CSR] pc=%h mode=%0d csr=%03h old=%h new=%h inst=%h",
								pc,
								mode,
								csr_addr,
								rdata,
								(csr_addr == SATP) ? validate_satp(satp, wdata) : wdata,
								inst_bits);
						end
`endif
`ifndef SYNTHESIS
						if ($test$plusargs("TRACE_TIMER_IRQ") &&
							minstret >= trace_timer_start_minstret &&
							(csr_addr == SIP || csr_addr == MIP) &&
							(rdata[5] != wdata[5] || aclint.setstip)) begin
							$display("[TIMER-CSR] pc=%h mode=%0d csr=%03h old=%h new=%h mtime=%h mtip=%0b mip=%h mip_reg=%h sip=%h setstip=%0b",
								pc,
								mode,
								csr_addr,
								rdata,
								wdata,
								aclint.mtime,
								aclint.mtip,
								mip,
								mip_reg,
								sip,
								aclint.setstip);
						end
`endif
						case (csr_addr) //これらはそれぞれのCSRレジスタにwdataを入れている。
							MSTATUS  : mstatus  <= validate_mstatus(mstatus, wdata);
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
							FFLAGS_ADDR : fcsr[4:0] <= wdata[4:0];
							FRM_ADDR    : fcsr[7:5] <= wdata[2:0];
							FCSR_ADDR   : fcsr      <= wdata[7:0];
`endif
							MTVEC    : mtvec    <= wdata;
							MEDELEG    : medeleg    <= wdata;
							MIDELEG   : mideleg    <= wdata;
								MIP      : begin
									mip_reg <= (wdata & MIP_WMASK) | set_s_interrupt_pending;
									if (menvcfg_stce) mip_reg[5] <= mip_reg[5];
								end
								MIE      : mie      <= wdata & MIE_WMASK;
								MCYCLE   : mcycle   <= wdata;
								MCOUNTEREN : mcounteren <= wdata[31:0];
							PMPCFG0 : begin
								for (int i = 0; i < 8; i++) begin
									if (!pmpcfg0[i*8 + 7])
										pmpcfg0[i*8 +: 8] <= wdata[i*8 +: 8] & PMPCFG0_WMASK[i*8 +: 8];
								end
							end
							PMPADDR0 : if (!pmpaddr_locked[0]) pmpaddr0 <= wdata & PMPADDR_WMASK;
							PMPADDR1 : if (!pmpaddr_locked[1]) pmpaddr1 <= wdata & PMPADDR_WMASK;
							PMPADDR2 : if (!pmpaddr_locked[2]) pmpaddr2 <= wdata & PMPADDR_WMASK;
							PMPADDR3 : if (!pmpaddr_locked[3]) pmpaddr3 <= wdata & PMPADDR_WMASK;
							PMPADDR4 : if (!pmpaddr_locked[4]) pmpaddr4 <= wdata & PMPADDR_WMASK;
							PMPADDR5 : if (!pmpaddr_locked[5]) pmpaddr5 <= wdata & PMPADDR_WMASK;
							PMPADDR6 : if (!pmpaddr_locked[6]) pmpaddr6 <= wdata & PMPADDR_WMASK;
							PMPADDR7 : if (!pmpaddr_locked[7]) pmpaddr7 <= wdata & PMPADDR_WMASK;
							MSCRATCH : mscratch <= wdata;
							MEPC     : mepc     <= wdata;
							MCAUSE   : mcause   <= wdata;
							MTVAL    : mtval    <= wdata;
							SSTATUS  : mstatus  <= validate_mstatus(mstatus, wdata | mstatus & ~SSTATUS_WMASK);
							SCOUNTEREN : scounteren <= wdata[31:0];
							MENVCFG_ADDR : begin
								menvcfg_fiom <= wdata[0];
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
								pbmte <= wdata[62];
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
								menvcfg_cbom <= cbo_maint_warl(menvcfg_cbom, wdata[6:4]);
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOZ
								menvcfg_cbze <= wdata[7];
`endif
`ifdef SVCPU_EXPERIMENTAL_SSTC
								menvcfg_stce <= wdata[63];
`endif
							end
							SENVCFG : begin
								senvcfg_fiom <= wdata[0];
`ifdef SVCPU_EXPERIMENTAL_SSNPM
								if (wdata[33:32] != 2'b01) senvcfg_pmm <= wdata[33:32];
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
								senvcfg_cbom <= cbo_maint_warl(senvcfg_cbom, wdata[6:4]);
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOZ
								senvcfg_cbze <= wdata[7];
`endif
							end
`ifdef SVCPU_EXPERIMENTAL_SSTC
							STIMECMP_ADDR : stimecmp <= wdata;
`endif
							STVEC : stvec <= wdata;
							SSCRATCH : sscratch <= wdata;
							SEPC : sepc <= wdata;
							SCAUSE : scause <= wdata;
							STVAL : stval <= wdata;
							SIP : mip_reg <= (mip_reg & ~(SIP_WMASK & mideleg)) | (wdata & (SIP_WMASK & mideleg)) | set_s_interrupt_pending;
							SIE : mie <= (mie & ~(SIE_WMASK & mideleg)) | (wdata & SIE_WMASK & mideleg);
							SATP : satp <= validate_satp(satp, wdata);
							default  : /* do nothing */ ;
						endcase
					end
				end
			end
		end
	end
	function automatic UIntX validate_mstatus(
		input UIntX mstatus,
		input UIntX wdata
	);
		UIntX result;
		result = wdata;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
		result[XLEN-1] = 1'b0; // SD is derived by the read view.
`endif

		// MPP: only M(11) or U(00) allowed
		if (wdata[12:11] == 2'b10)
		begin
			result[12:11] = mstatus[12:11];
		end

		return result;
	endfunction

`ifdef SVCPU_EXPERIMENTAL_FP_STATE
	function automatic logic csr_is_fp(input logic [11:0] addr);
		return addr == FFLAGS_ADDR || addr == FRM_ADDR || addr == FCSR_ADDR;
	endfunction
`endif

	function automatic logic csr_is_implemented(
		input logic [11:0] addr
	);
		begin
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
			if (csr_is_fp(addr)) begin
				return 1'b1;
			end
`endif
			if ((addr == MENVCFG_ADDR) ||
				(addr == MCOUNTINHIBIT_ADDR) ||
				(addr == PMPCFG2_ADDR) ||
				((addr >= PMPADDR8_ADDR) && (addr <= PMPADDR15_ADDR)) ||
				((addr >= MHPMEVENT_FIRST_ADDR) &&
				 (addr <= MHPMEVENT_LAST_ADDR)) ||
				((addr >= MHPMCOUNTER_FIRST_ADDR) &&
				 (addr <= MHPMCOUNTER_LAST_ADDR)) ||
				((addr >= HPMCOUNTER_FIRST_ADDR) &&
				 (addr <= HPMCOUNTER_LAST_ADDR))) begin
				csr_is_implemented = 1'b1;
			end else begin
				case (addr)
					MVENDORID,
					MARCHID,
					MIMPID,
					MHARTID,
					MCONFIGPTR,
					MSTATUS,
					MISA,
					MEDELEG,
					MIDELEG,
					MIE,
					MTVEC,
					MCOUNTEREN,
					PMPCFG0,
					PMPADDR0,
					PMPADDR1,
					PMPADDR2,
					PMPADDR3,
					PMPADDR4,
					PMPADDR5,
					PMPADDR6,
					PMPADDR7,
					MSCRATCH,
					MEPC,
					MCAUSE,
					MTVAL,
					MIP,
					MCYCLE,
					MINSTRET,
					SSTATUS,
					SIE,
					STVEC,
					SCOUNTEREN,
`ifdef SVCPU_EXPERIMENTAL_SSTC
					STIMECMP_ADDR,
`endif
					SENVCFG,
					SSCRATCH,
					SEPC,
					SCAUSE,
					STVAL,
					SIP,
					SATP,
					CYCLE,
					TIME,
					INSTRET: csr_is_implemented = 1'b1;
					default: csr_is_implemented = 1'b0;
				endcase
			end
		end
	endfunction
endmodule : csrunit
