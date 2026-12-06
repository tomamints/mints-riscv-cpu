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
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
	input  UIntX vector_rs2_data,
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
	output UIntX vector_vtype,
	output logic [7:0] vector_vl,
	output logic [6:0] vector_vstart,
	output logic [1:0] vector_vxrm,
	input logic vector_sat_acc,
	input logic vector_illegal,
	input logic vector_commit,
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
	input logic vector_mem_fault,
	input logic [6:0] vector_fault_index,
	input logic vector_trim_pending,
`endif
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
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	output UIntX fetch_hgatp_value,
	output UIntX data_hgatp_value,
	output logic gstage_mxr,
`endif
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
	output UIntX fetch_satp_value,
	output logic guest_fetch_translation_flush,
	output logic guest_data_translation_flush,
`endif
	output logic sstatus_sum,
	output logic sstatus_mxr,
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	output logic pbmte,
	output logic data_pbmte,
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	output logic gstage_pbmte,
`endif
`endif
`ifdef SVCPU_EXPERIMENTAL_SSNPM
	output logic [1:0] mem_pointer_mask,
`endif
`ifdef SVCPU_EXPERIMENTAL_SSCOFPMF
	input  logic hpm_retire,
	input  PrivMode hpm_retire_mode,
	input  logic hpm_retire_guest,
	output logic hpm_current_guest,
	input  logic hpm_fence,
	input  logic hpm_load,
	input  logic hpm_store,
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
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
	localparam UIntX VS_WMASK = UIntX'(64'h600);
`else
	localparam UIntX VS_WMASK = '0;
`endif

`ifdef SVCPU_EXPERIMENTAL_H_BARE
	localparam logic [11:0] VSSTATUS_ADDR = 12'h200, VSIE_ADDR = 12'h204,
		VSTVEC_ADDR = 12'h205, VSSCRATCH_ADDR = 12'h240, VSEPC_ADDR = 12'h241,
		VSCAUSE_ADDR = 12'h242, VSTVAL_ADDR = 12'h243, VSIP_ADDR = 12'h244,
		HSTATUS_ADDR = 12'h600, HEDELEG_ADDR = 12'h602,
		HIDELEG_ADDR = 12'h603, HIE_ADDR = 12'h604, HTIMEDELTA_ADDR = 12'h605,
		HCOUNTEREN_ADDR = 12'h606, HGEIE_ADDR = 12'h607, HENVCFG_ADDR = 12'h60a,
		HTVAL_ADDR = 12'h643,
		HIP_ADDR = 12'h644, HVIP_ADDR = 12'h645, HTINST_ADDR = 12'h64a,
		HGEIP_ADDR = 12'he12,
		MTINST_ADDR = 12'h34a, MTVAL2_ADDR = 12'h34b;
	localparam UIntX H_STATUS_MASK = UIntX'(64'h0070_01c0) // VTSR, VTW, VTVM, SPVP, SPV, GVA
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
		| (UIntX'(1) << 9) // HU
`endif
`ifdef SVCPU_EXPERIMENTAL_SSNPM
		| (UIntX'(3) << 48) // HUPMM
`endif
		;
	localparam UIntX H_VSXL = UIntX'(2) << 32;
	localparam UIntX H_HEDELEG_MASK = UIntX'(64'hb1ff)
`ifdef SVCPU_EXPERIMENTAL_RVA23_DISCOVERY
		// Privileged ISA 1.13 requires Software Check and Hardware Error
		// delegation bits to be writable, independently of exception sources.
		| (UIntX'(3) << 18)
`endif
		;
	localparam UIntX H_MSTATUS_MASK = (UIntX'(1) << 39) | (UIntX'(1) << 38); // MPV, GVA
	localparam UIntX H_MEDELEG_MASK = (UIntX'(1) << 10) | (UIntX'(1) << 22)
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
		| (UIntX'(1) << 20) | (UIntX'(1) << 21) | (UIntX'(1) << 23)
`endif
		;
	localparam UIntX H_IRQ_MASK = UIntX'(64'h444); // VSEI, VSTI, VSSI
	localparam UIntX H_VSSIP_MASK = UIntX'(4);
	localparam UIntX H_VS_ECALL = UIntX'(10), H_VIRTUAL_INSTRUCTION = UIntX'(22);
	logic guest_active;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	UIntX hgatp, htval, mtval2, htinst, mtinst;
`endif
	UIntX hstatus, hedeleg, hideleg, htimedelta, hvip;
	logic henvcfg_fiom;
`ifdef SVCPU_EXPERIMENTAL_SHA_STATEEN
	localparam logic [11:0] MSTATEEN0 = 12'h30c, MSTATEEN3 = 12'h30f,
		HSTATEEN0 = 12'h60c, HSTATEEN3 = 12'h60f,
		SSTATEEN0 = 12'h10c, SSTATEEN3 = 12'h10f;
	localparam UIntX STATEEN_SE = UIntX'(1) << 63, STATEEN_ENVCFG = UIntX'(1) << 62;
	logic [3:0] mstateen_se, hstateen_se;
	logic mstateen_envcfg, hstateen_envcfg;
`endif
	UInt32 hcounteren;
	UIntX vsstatus, vstvec, vsscratch, vsepc, vscause, vstval;
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
	UIntX vsatp;
`endif
	UIntX vsstatus_read;
	always_comb begin
		vsstatus_read = vsstatus;
		vsstatus_read[XLEN-1] =
			((FP_FS_WMASK != 0) && vsstatus[14:13] == 2'b11) ||
			((VS_WMASK != 0) && vsstatus[10:9] == 2'b11);
	end
	logic [11:0] csr_access_addr;
	always_comb begin
		csr_access_addr = csr_addr;
		if (guest_active) begin
			case (csr_addr)
				SSTATUS, SIE, STVEC, SSCRATCH, SEPC, SCAUSE, STVAL, SIP, SATP
`ifdef SVCPU_EXPERIMENTAL_SSTC
				, STIMECMP_ADDR
`endif
				: csr_access_addr = {4'h2, csr_addr[7:0]};
				default: ;
			endcase
		end
	end
`else
	localparam UIntX H_MSTATUS_MASK = '0, H_MEDELEG_MASK = '0, H_IRQ_MASK = '0;
	localparam UIntX H_VSSIP_MASK = '0;
	wire guest_active = 1'b0;
	wire [11:0] csr_access_addr = csr_addr;
`endif
	localparam UIntX MSTATUS_WMASK = UIntX'(64'h0000_0000_007e_19aa) | FP_FS_WMASK | VS_WMASK | H_MSTATUS_MASK;
	localparam UIntX MTVEC_WMASK  = 64'hffff_ffff_ffff_fffd; //MTVECは[1:0]はMODE設定
	// The optional guest slice adds VS ECALL and virtual-instruction causes.
	localparam UIntX MEDELEG_WMASK = UIntX'(64'h0000_0000_0000_b3ff) | H_MEDELEG_MASK;
`ifdef SVCPU_EXPERIMENTAL_SSCOFPMF
	localparam UIntX LCOFI_MASK = UIntX'(1) << 13;
	localparam UIntX HPM_ENABLE_MASK = UIntX'(64'h78); // counters 3–6
`else
	localparam UIntX LCOFI_MASK = '0;
	localparam UIntX HPM_ENABLE_MASK = '0;
`endif
	localparam UIntX LCOFI_CAUSE = UIntX'(64'h8000_0000_0000_000d);
	localparam UIntX MIDELEG_WMASK  = UIntX'(64'h0000_0000_0000_0222) | LCOFI_MASK;
	localparam UIntX MCOUNTEREN_WMASK  = UIntX'(64'h0000_0000_0000_0007) | HPM_ENABLE_MASK;
	localparam UIntX MSCRATCH_WMASK = 64'hffff_ffff_ffff_ffff;
	localparam UIntX MEPC_WMASK   = 64'hffff_ffff_ffff_fffe;
	localparam UIntX MCAUSE_WMASK = 64'hffff_ffff_ffff_ffff;
	localparam UIntX MTVAL_WMASK  = 64'hffff_ffff_ffff_ffff;
	localparam UIntX MIP_WMASK  = UIntX'(64'h0000_0000_0000_0222) | LCOFI_MASK;
	localparam UIntX MIE_WMASK  = UIntX'(64'h0000_0000_0000_0aaa) | LCOFI_MASK | H_IRQ_MASK;
	localparam UIntX MCYCLE_WMASK = 64'hffff_ffff_ffff_ffff;
	localparam UIntX MINSTRET_WMASK = 64'hffff_ffff_ffff_ffff;
	localparam UIntX SSTATUS_WMASK  = UIntX'(64'h0000_0000_000c_0122) | FP_FS_WMASK | VS_WMASK;
	// The supervisor can acknowledge SSIP and LCOFIP, not STIP or SEIP.
	localparam UIntX SIP_WMASK      = UIntX'(64'h0000_0000_0000_0002) | LCOFI_MASK;
	localparam UIntX SIE_WMASK      = UIntX'(64'h0000_0000_0000_0222) | LCOFI_MASK;
	localparam UIntX SCOUNTEREN_WMASK  = UIntX'(64'h0000_0000_0000_0007) | HPM_ENABLE_MASK;
	localparam UIntX SENVCFG_WMASK = UIntX'(1); // FIOM
	localparam UIntX STVEC_WMASK  = 64'hffff_ffff_ffff_fffd;
	localparam UIntX SSCRATCH_WMASK = 64'hffff_ffff_ffff_ffff;
	localparam UIntX SEPC_WMASK   = 64'hffff_ffff_ffff_fffe;
	localparam UIntX SCAUSE_WMASK = 64'hffff_ffff_ffff_ffff;
	localparam UIntX STVAL_WMASK  = 64'hffff_ffff_ffff_ffff;
	localparam UIntX SATP_WMASK   = 64'hffff_ffff_ffff_ffff;
	localparam logic [3:0] SATP_MODE_BARE = 4'd0;
	localparam logic [3:0] SATP_MODE_SV39 = 4'd8;

	// Unimplemented HPM slots remain WARL-zero. The user counter view
	// is gated by the corresponding bits of mcounteren and scounteren.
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
	wire is_hfence_gvma = inst_is_hfence_or_hinval_gvma(inst_bits);
	wire is_hfence = inst_is_hfence_or_hinval_vvma(inst_bits) || is_hfence_gvma;
	wire expt_translation_priv = mode == U && !guest_active &&
		(is_sfence_vma || inst_is_svinval_order(inst_bits) || is_hfence);

`ifdef SVCPU_EXPERIMENTAL_SSTC
	localparam logic [11:0] STIMECMP_ADDR = 12'h14d;
	localparam UIntX STCE_MASK = UIntX'(1) << 63;
	UInt64 stimecmp;
	logic menvcfg_stce;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
	localparam logic [11:0] VSTIMECMP_ADDR = 12'h24d;
	UInt64 vstimecmp;
	logic henvcfg_stce;
	wire guest_stce_enabled = menvcfg_stce && henvcfg_stce;
	wire virtual_timer_pending = guest_stce_enabled && ((aclint.mtime + htimedelta) >= vstimecmp);
	wire guest_timer_denied = ctrl.is_csr && csr_addr == STIMECMP_ADDR &&
		guest_active && menvcfg_stce && mcounteren[1] && (!henvcfg_stce || !hcounteren[1]);
`endif
	wire expt_stimecmp_priv = ctrl.is_csr &&
		(csr_addr == STIMECMP_ADDR
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		 || csr_addr == VSTIMECMP_ADDR
`endif
		) && mode != M && (!menvcfg_stce || !mcounteren[1]);
`else
	localparam UIntX STCE_MASK = '0;
	wire menvcfg_stce = 1'b0;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
	wire guest_stce_enabled = 1'b0, virtual_timer_pending = 1'b0, guest_timer_denied = 1'b0;
`endif
	wire expt_stimecmp_priv = 1'b0;
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOZ
	localparam UIntX CBZE_MASK = UIntX'(1) << 7;
	logic menvcfg_cbze, senvcfg_cbze;
	wire expt_cbo_zero_priv = inst_cbo(ctrl) == CBO_ZERO &&
		((mode != M && !menvcfg_cbze) || (mode == U && !guest_active && !senvcfg_cbze));
`ifdef SVCPU_EXPERIMENTAL_H_BARE
	logic henvcfg_cbze;
	wire expt_cbo_zero_vs = inst_cbo(ctrl) == CBO_ZERO &&
		(!henvcfg_cbze || (mode == U && !senvcfg_cbze));
`endif
`else
	localparam UIntX CBZE_MASK = '0;
	wire menvcfg_cbze = 1'b0;
	wire senvcfg_cbze = 1'b0;
	wire expt_cbo_zero_priv = 1'b0;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
	wire henvcfg_cbze = 1'b0, expt_cbo_zero_vs = 1'b0;
`endif
`endif

`ifdef SVCPU_EXPERIMENTAL_ZICBOM
	localparam UIntX CBOM_MASK = UIntX'(7) << 4;
	logic [2:0] menvcfg_cbom, senvcfg_cbom;
	wire expt_cbo_maint_priv = mode != M &&
		((inst_cbo(ctrl) == CBO_INVAL &&
		  (menvcfg_cbom[1:0] == 0 || (mode == U && !guest_active && senvcfg_cbom[1:0] == 0))) ||
		 ((inst_cbo(ctrl) == CBO_CLEAN || inst_cbo(ctrl) == CBO_FLUSH) &&
		  (!menvcfg_cbom[2] || (mode == U && !guest_active && !senvcfg_cbom[2]))));
`ifdef SVCPU_EXPERIMENTAL_H_BARE
	logic [2:0] henvcfg_cbom;
	wire expt_cbo_maint_vs =
		(inst_cbo(ctrl) == CBO_INVAL &&
		 (henvcfg_cbom[1:0] == 0 || (mode == U && senvcfg_cbom[1:0] == 0))) ||
		((inst_cbo(ctrl) == CBO_CLEAN || inst_cbo(ctrl) == CBO_FLUSH) &&
		 (!henvcfg_cbom[2] || (mode == U && !senvcfg_cbom[2])));
`endif
	function automatic logic [2:0] cbo_maint_warl(input logic [2:0] old_value, value);
		return {value[2], value[1:0] == 2'b10 ? old_value[1:0] : value[1:0]};
	endfunction
`else
	localparam UIntX CBOM_MASK = '0;
	wire [2:0] menvcfg_cbom = '0, senvcfg_cbom = '0;
	wire expt_cbo_maint_priv = 1'b0;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
	wire [2:0] henvcfg_cbom = '0;
	wire expt_cbo_maint_vs = 1'b0;
`endif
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
`ifdef SVCPU_EXPERIMENTAL_H_BARE
	logic [1:0] henvcfg_pmm;
`endif
	function automatic logic [1:0] pmm_warl(input logic [1:0] old_value, value);
		return value == 2'b01 ? old_value : value;
	endfunction
`else
	localparam UIntX PMM_MASK = '0;
	wire [1:0] senvcfg_pmm = '0;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
	wire [1:0] henvcfg_pmm = '0;
`endif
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
	logic csr_is_mhpmevent;
	logic csr_is_mhpmcounter;
	logic csr_is_hpmcounter;

	assign csr_is_menvcfg = (csr_addr == MENVCFG_ADDR);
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
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
	wire vector_fp_op = ctrl.vector_int_op inside {VINT_FP, VINT_FP_CVT, VINT_FP_ITER, VINT_FP_CMP,
		VINT_FP_REDUCE, VINT_FP_PERM, VINT_FP_SCALAR, VINT_FP_WIDE, VINT_FP_ESTIMATE};
`else
	wire vector_fp_op = 1'b0;
`endif
	wire expt_fp_off = (mstatus[14:13] == 2'b00
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		|| (guest_active && vsstatus[14:13] == 2'b00)
`endif
		) &&
		((ctrl.is_csr && csr_is_fp(csr_addr)) || ctrl.fp_op != FP_NONE || vector_fp_op);
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
	assign fp_rm = (ctrl.funct3 == 3'b111 || vector_fp_op) ? fcsr[7:5] : ctrl.funct3;
	// Reserved static/dynamic encodings trap without modifying FP state.
	wire expt_fp_rm = (fp_uses_rm(ctrl.fp_op) || vector_fp_op) && (fp_rm > 3'd4);
`endif
`else
	wire expt_fp_off = 1'b0;
`endif
`ifndef SVCPU_EXPERIMENTAL_FP_ARITH
	wire expt_fp_rm = 1'b0;
`endif

`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
	// VLEN=128, ELEN=64. Leave misa.V clear until vector data execution exists.
	localparam logic [11:0] VSTART_ADDR = 12'h008, VXSAT_ADDR = 12'h009,
		VXRM_ADDR = 12'h00a, VCSR_ADDR = 12'h00f,
		VL_ADDR = 12'hc20, VTYPE_ADDR = 12'hc21, VLENB_ADDR = 12'hc22;
	localparam UIntX VILL = UIntX'(1) << (XLEN - 1);
	UIntX vtype, vtype_request, next_vtype, avl;
	logic [7:0] vl, next_vl;
	logic [6:0] vstart;
	logic [2:0] vcsr;

	function automatic logic csr_is_vector(input logic [11:0] addr);
		return addr == VSTART_ADDR || addr == VXSAT_ADDR || addr == VXRM_ADDR ||
			addr == VCSR_ADDR || addr == VL_ADDR || addr == VTYPE_ADDR || addr == VLENB_ADDR;
	endfunction

	wire expt_vector_state = (mstatus[10:9] == 2'b00
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		|| (guest_active && vsstatus[10:9] == 2'b00)
`endif
		) &&
		(inst_is_vset(ctrl) || inst_is_vint(ctrl) || (ctrl.is_csr && csr_is_vector(csr_addr)));
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
	assign vector_vtype = vtype;
	assign vector_vl = vl;
	assign vector_vstart = vstart;
	assign vector_vxrm = vcsr[2:1];
	wire expt_vector_illegal = inst_is_vint(ctrl) && vector_illegal;
`else
	wire expt_vector_illegal = 1'b0;
`endif
	wire expt_vector_instruction = expt_vector_state || expt_vector_illegal;

	always_comb begin
		logic [7:0] max_vl;
		logic keep_vl;
		keep_vl = 1'b0;
		if (&inst_bits[31:30]) begin // vsetivli
			vtype_request = UIntX'(inst_bits[29:20]);
			avl = UIntX'(inst_bits[19:15]);
		end else begin
			vtype_request = inst_bits[31] ? vector_rs2_data : UIntX'(inst_bits[30:20]);
			keep_vl = rs1_addr == '0 && rd_addr == '0;
			avl = rs1_addr != '0 ? rs1_data : (keep_vl ? UIntX'(vl) : '1);
		end
		max_vl = vector_vlmax(vtype_request);
		if (max_vl == '0 || (keep_vl && max_vl != vector_vlmax(vtype))) begin
			next_vtype = VILL;
			next_vl = '0;
		end else begin
			next_vtype = vtype_request;
			next_vl = avl > UIntX'(max_vl) ? max_vl : 8'(avl);
		end
	end
`else
	wire expt_vector_instruction = 1'b0;
`endif
	// expt_write_readonly_csr: 書き込み系で、書き込み禁止CSRにアクセスしたとき
	logic expt_write_readonly_csr;
	assign expt_write_readonly_csr =
		csr_write_en && (csr_addr[11:10] == 2'b11);

	logic expt_csr_priv_violation;
	assign expt_csr_priv_violation = is_wsc && (csr_addr[9:8] > mode)
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		&& !(mode == S && !guest_active && csr_addr[9:8] == 2'b10)
`endif
		;

	logic expt_zicntr_priv;
	logic zicntr_denied_S;
	assign zicntr_denied_S =
		(csr_addr == CYCLE)   ? !mcounteren[0] :
		(csr_addr == TIME)    ? !mcounteren[1] :
		(csr_addr == INSTRET) ? !mcounteren[2] :
		(csr_is_hpmcounter && !mcounteren[csr_addr[4:0]]);

	logic zicntr_denied_U;
	assign zicntr_denied_U =
		(csr_addr == CYCLE)   ? !scounteren[0] :
		(csr_addr == TIME)    ? !scounteren[1] :
		(csr_addr == INSTRET) ? !scounteren[2] :
		(csr_is_hpmcounter && !scounteren[csr_addr[4:0]]);

	assign expt_zicntr_priv =
		is_wsc &&
		((mode == S && zicntr_denied_S) ||
		 (mode == U && (zicntr_denied_S || (!guest_active && zicntr_denied_U))));

	logic expt_trap_return_priv;
	assign expt_trap_return_priv = (is_mret && mode < M) ||
		(is_sret && !guest_active && (mode < S || (mode == S && mstatus_tsr)));
	//attempt to execute trap return instruction in low privilege level

	logic expt_tvm_priv;
	assign expt_tvm_priv = mode == S && !guest_active && mstatus_tvm &&
		(is_sfence_vma || is_hfence_gvma || (ctrl.is_csr && (csr_addr == SATP
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		|| csr_addr == HGATP
`endif
		)));
`ifdef SVCPU_EXPERIMENTAL_SHA_STATEEN
	wire stateen_s_bank = csr_addr inside {[SSTATEEN0:SSTATEEN3]};
	wire stateen_h_bank = csr_addr inside {[HSTATEEN0:HSTATEEN3]};
	wire [1:0] stateen_index = csr_addr[1:0];
	wire stateen_envcfg = csr_addr == SENVCFG || csr_addr == HENVCFG_ADDR;
	wire expt_stateen_illegal = is_wsc && mode != M &&
		(((stateen_s_bank || stateen_h_bank) && !mstateen_se[stateen_index]) ||
		 (stateen_envcfg && !mstateen_envcfg));
	wire stateen_vs_denied = is_wsc && !expt_stateen_illegal &&
		((stateen_s_bank && !hstateen_se[stateen_index]) ||
		 (csr_addr == SENVCFG && !hstateen_envcfg));
`else
	wire expt_stateen_illegal = 1'b0;
	wire stateen_vs_denied = 1'b0;
`endif
`ifdef SVCPU_EXPERIMENTAL_H_BARE
	wire h_csr_denied = is_wsc && csr_implemented && !expt_write_readonly_csr &&
		(csr_addr[9:8] == 2'b10 || (mode == U && csr_addr[9:8] == 2'b01));
	wire h_counter_denied = is_wsc && !csr_write_en && !zicntr_denied_S &&
		(csr_addr == CYCLE || csr_addr == TIME || csr_addr == INSTRET || csr_is_hpmcounter) &&
		(!hcounteren[csr_addr[4:0]] || (mode == U && zicntr_denied_U));
	wire expt_virtual_instruction = guest_active && !expt_stateen_illegal && !expt_stimecmp_priv &&
		(h_csr_denied || h_counter_denied || is_hfence || stateen_vs_denied || guest_timer_denied ||
`ifdef SVCPU_EXPERIMENTAL_ZAWRS
		// For WRS.NTO, the bounded guest wait applies in both VS and VU.
		// Machine TW takes precedence over the guest's VTW constraint.
		(wrs_tw_timeout && hstatus[21] && !mstatus[21]) ||
`endif
		(!expt_cbo_priv && (expt_cbo_zero_vs || expt_cbo_maint_vs)) ||
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
		ctrl.hyper_mem != HMEM_NONE ||
`endif
		(mode == S && ((is_sret && hstatus[22]) ||
			(is_wfi && hstatus[21] && !mstatus[21]) ||
			(hstatus[20] && (is_sfence_vma || (is_wsc && csr_addr == SATP))))) ||
		(mode == U && (is_sret || is_sfence_vma || inst_is_svinval_order(inst_bits) ||
			(is_wfi && !mstatus[21]))));
	wire expt_guest_wfi = guest_active && is_wfi && mstatus[21];
`else
	wire expt_virtual_instruction = 1'b0, expt_guest_wfi = 1'b0;
`endif

	// RV64 with the existing I/M/A/C/S/U bits. Advertise F/D only in the GC simulator.
	localparam logic [25:0] MISA_EXTENSIONS = 26'h141105
`ifdef SVCPU_EXPERIMENTAL_RVA23_DISCOVERY
`ifdef SVCPU_EXPERIMENTAL_VECTOR_FP
		| (26'd1 << 21) // Only the separately selected, full-vector development build.
`endif
`endif
`ifdef SVCPU_EXPERIMENTAL_H_KVM
		| (26'd1 << 7)  // Report H only in the experimental KVM simulator.
`endif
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

`ifdef SVCPU_EXPERIMENTAL_H_BARE
	// MPRV/MPV affect the data view, never the instruction-fetch view.
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
	wire hyper_access = valid && ctrl.hyper_mem != HMEM_NONE;
	// Current execution remains HS, M or U. Only this explicit access
	// borrows the guest context, regardless of MPRV/MPV/MPP.
	wire expt_hmem_priv = hyper_access && mode == U && !hstatus[9];
`else
	wire expt_hmem_priv = 1'b0;
`endif
	wire guest_data = guest_active || (mode == M && mstatus_mprv && mstatus[39] && mstatus_mpp != M)
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
		|| hyper_access
`endif
		;
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
	assign satp_value = guest_data ? vsatp : satp;
	assign fetch_satp_value = guest_active ? vsatp : satp;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	assign fetch_hgatp_value = guest_active ? hgatp : '0;
	assign data_hgatp_value = guest_data ? hgatp : '0;
	assign gstage_mxr = mstatus[19];
`endif

	// The current TLBs do not have a host/guest tag (including global
	// entries). Suppress lookups and discard old translations when their
	// effective context changes. The xRET/trap redirect kills the old fetch.
	// Changes confined to MPRV must not disturb the instruction stream.
	logic prior_guest_fetch, prior_guest_data;
	always_ff @(posedge clk or negedge rst) begin
		if (!rst) begin
			prior_guest_fetch <= 1'b0;
			prior_guest_data <= 1'b0;
		end else begin
			prior_guest_fetch <= guest_active;
			prior_guest_data <= guest_data;
		end
	end
	assign guest_fetch_translation_flush = guest_active != prior_guest_fetch;
	assign guest_data_translation_flush = guest_data != prior_guest_data;
`else
	// The earlier opt-in configuration supports Bare guest stages only.
	assign satp_value = guest_data ? '0 : satp;
`endif
	assign sstatus_sum = guest_data ? vsstatus[18] : mstatus[18];
	assign sstatus_mxr = mstatus[19] || (guest_data && vsstatus[19]);
`else
	wire expt_hmem_priv = 1'b0;
	assign satp_value = satp;
	assign sstatus_sum = mstatus[18];
	assign sstatus_mxr = mstatus[19];
`endif

	// STIP comes from the compare only while STCE is enabled.
	wire supervisor_timer_pending =
`ifdef SVCPU_EXPERIMENTAL_SSTC
		menvcfg_stce ? (aclint.mtime >= stimecmp) :
`endif
		mip_reg[5];
`ifdef SVCPU_EXPERIMENTAL_H_BARE
	wire UIntX hip_view = hvip | (UIntX'(virtual_timer_pending) << 6);
`endif
	assign mip = (mip_reg & ~(UIntX'(64'h0000_0000_0000_08a8))) |
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		hip_view |
`endif
		{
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
	assign mem_priv_mode =
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
		hyper_access ? (hstatus[8] ? S : U) :
`endif
		(mode == M && mstatus_mprv) ? mstatus_mpp : mode;

`ifdef SVCPU_EXPERIMENTAL_SSNPM
	always_comb begin
		mem_pointer_mask = 2'b00;
		if (!sstatus_mxr) begin
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
			// HLVX is an explicit access with fetch permissions, never masked.
			if (hyper_access && ctrl.hyper_mem == HMEM_EXEC_LOAD)
				mem_pointer_mask = 2'b00;
			else if (hyper_access && mode == U && mem_priv_mode == U)
				mem_pointer_mask = hstatus[49:48];
			else
`endif
`ifdef SVCPU_EXPERIMENTAL_H_BARE
			if (guest_data && mem_priv_mode == S)
				mem_pointer_mask = henvcfg_pmm;
			else
`endif
			if (mem_priv_mode == U)
				mem_pointer_mask = senvcfg_pmm;
		end
	end
`endif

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
		// SD is a read-only summary of dirty extension state.
		mstatus_read[XLEN-1] =
			((FP_FS_WMASK != 0) && mstatus[14:13] == 2'b11) ||
			((VS_WMASK != 0) && mstatus[10:9] == 2'b11);
	end
	assign sstatus = mstatus_read & SSTATUS_RMASK;
	UInt32 scounteren;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	localparam UIntX PBMTE_MASK = UIntX'(1) << 62;
	logic menvcfg_pbmte;
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
	localparam UIntX HENVCFG_PBMTE_MASK = PBMTE_MASK;
	logic henvcfg_pbmte;
	wire vs_pbmte = menvcfg_pbmte && henvcfg_pbmte;
	// An explicit hypervisor load/store or MPRV may change only the data view.
	assign pbmte = guest_active ? vs_pbmte : menvcfg_pbmte;
	assign data_pbmte = guest_data ? vs_pbmte : menvcfg_pbmte;
`else
	localparam UIntX HENVCFG_PBMTE_MASK = '0;
	wire vs_pbmte = 1'b0;
	assign pbmte = menvcfg_pbmte;
	assign data_pbmte = menvcfg_pbmte;
`endif
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	assign gstage_pbmte = menvcfg_pbmte;
`endif
`else
	localparam UIntX PBMTE_MASK = '0;
	localparam UIntX HENVCFG_PBMTE_MASK = '0;
	wire menvcfg_pbmte = 1'b0, vs_pbmte = 1'b0;
`endif
	// The memory pipeline already orders memory and I/O conservatively.
	logic menvcfg_fiom, senvcfg_fiom;

	// Supervisor interrupt CSRs are the delegated views of MIP and MIE.
	assign sip = mip & mideleg & ~H_IRQ_MASK;
	assign sie = mie & mideleg & ~H_IRQ_MASK;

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
		interrupt_pending_mmode[13] ? LCOFI_CAUSE :
							UIntX'(0);

	//Interrupt to S-mode
	UIntX interrupt_pending_smode;
	assign interrupt_pending_smode = (sip & sie)
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		| (hip_view & mie & ~hideleg)
`endif
		;
	logic raise_interrupt_smode;
	assign raise_interrupt_smode = (guest_active || mode < S || (mode == S && mstatus_sie)) &&
		interrupt_pending_smode != 0;

`ifdef SVCPU_EXPERIMENTAL_H_BARE
	wire UIntX guest_pending = hip_view & mie & hideleg;
	wire raise_interrupt_vs = guest_active && (mode == U || vsstatus[1]) && guest_pending != 0;
	wire UIntX interrupt_cause_vs =
		guest_pending[10] ? SUPERVISOR_EXTERNAL_INTERRUPT :
		guest_pending[2] ? SUPERVISOR_SOFTWARE_INTERRUPT : SUPERVISOR_TIMER_INTERRUPT;
`else
	wire raise_interrupt_vs = 1'b0;
`endif

	UIntX interrupt_cause_smode;
	assign interrupt_cause_smode =
		interrupt_pending_smode[9] ? SUPERVISOR_EXTERNAL_INTERRUPT :
		interrupt_pending_smode[1] ? SUPERVISOR_SOFTWARE_INTERRUPT :
		interrupt_pending_smode[5] ? SUPERVISOR_TIMER_INTERRUPT :
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		interrupt_pending_smode[10] ? SUPERVISOR_EXTERNAL_INTERRUPT + UIntX'(1) :
		interrupt_pending_smode[2] ? SUPERVISOR_SOFTWARE_INTERRUPT + UIntX'(1) :
		interrupt_pending_smode[6] ? SUPERVISOR_TIMER_INTERRUPT + UIntX'(1) :
`endif
		interrupt_pending_smode[13] ? LCOFI_CAUSE :
							UIntX'(0);


		//Interrupt
	logic raise_interrupt;
	assign raise_interrupt = valid && can_intr && (raise_interrupt_mmode || raise_interrupt_smode || raise_interrupt_vs);

	UIntX interrupt_cause;
	assign interrupt_cause = raise_interrupt_mmode ? interrupt_cause_mmode :
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		(!raise_interrupt_smode && raise_interrupt_vs) ? interrupt_cause_vs :
`endif
		interrupt_cause_smode;

	Addr interrupt_xtvec;
	assign interrupt_xtvec = (interrupt_mode == M) ? mtvec :
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		(!raise_interrupt_smode && raise_interrupt_vs) ? vstvec :
`endif
		stvec;

	Addr interrupt_vector;
	assign interrupt_vector = (interrupt_xtvec[0] == 0) ? {interrupt_xtvec[XLEN-1 : 2], 2'b0} : { (interrupt_xtvec[XLEN-1:2] + interrupt_cause[XLEN-1-2:0]),2'b0}; //vectored

	PrivMode interrupt_mode;
	assign interrupt_mode = (raise_interrupt_mmode) ? M : S ;

	//Exception
	logic raise_expt;
	assign raise_expt = valid && (expt_info.valid || expt_unimplemented_csr || expt_vector_instruction || expt_write_readonly_csr || expt_csr_priv_violation || expt_zicntr_priv || expt_trap_return_priv || expt_tvm_priv || expt_fp_off || expt_fp_rm || expt_translation_priv || expt_stimecmp_priv || expt_cbo_priv || expt_wrs_timeout || expt_virtual_instruction || expt_guest_wfi || expt_hmem_priv || expt_stateen_illegal);
	UIntX expt_cause ;
	always_comb begin
		if(expt_info.valid) begin
			expt_cause = expt_info.cause;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
			if (guest_active && expt_info.cause == ENVIRONMENT_CALL_FROM_U_MODE + UIntX'(1))
				expt_cause = H_VS_ECALL;
		end else if (expt_virtual_instruction) begin
			expt_cause = H_VIRTUAL_INSTRUCTION;
`endif
		end else if (expt_hmem_priv || expt_guest_wfi || expt_stateen_illegal || expt_unimplemented_csr || expt_vector_instruction || expt_fp_off || expt_fp_rm || expt_translation_priv || expt_stimecmp_priv || expt_cbo_priv || expt_wrs_timeout) begin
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
		end else if (expt_cause == ILLEGAL_INSTRUCTION
`ifdef SVCPU_EXPERIMENTAL_H_BARE
			|| expt_cause == H_VIRTUAL_INSTRUCTION
`endif
		) begin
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
	assign expt_xtvec = (expt_mode == M) ? mtvec :
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		(guest_active && hedeleg[expt_cause[5:0]]) ? vstvec :
`endif
		stvec;

	Addr expt_vector;
	assign expt_vector = {expt_xtvec[XLEN-1 : 2], 2'b0};

	PrivMode expt_mode;
	assign expt_mode = (mode == M || !medeleg[expt_cause[5:0]]) ? M : S;

	// Trap Return
	assign trap_return = valid && (is_mret || is_sret) && !raise_expt && !raise_interrupt;
	PrivMode trap_return_mode;
	assign trap_return_mode = is_mret ? mstatus_mpp :
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		guest_active ? (vsstatus[8] ? S : U) :
`endif
		mstatus_spp;
	Addr trap_return_vector;
	assign trap_return_vector = is_mret ? mepc :
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		guest_active ? vsepc :
`endif
		sepc;

`ifdef SVCPU_EXPERIMENTAL_H_BARE
	wire trap_to_guest = raise_expt ? (expt_mode != M && guest_active && hedeleg[expt_cause[5:0]]) :
		(raise_interrupt && !raise_interrupt_mmode && !raise_interrupt_smode && raise_interrupt_vs);
	wire return_to_guest = is_mret ? (mstatus_mpp != M && mstatus[39]) :
		(guest_active || hstatus[7]);
	logic trap_guest_address;
	always_comb begin
		case (expt_cause)
			INSTRUCTION_ADDRESS_MISALIGNED, INSTRUCTION_ACCESS_FAULT,
			INSTRUCTION_PAGE_FAULT, BREAKPOINT: trap_guest_address = raise_expt && guest_active;
			LOAD_ADDRESS_MISALIGNED, LOAD_ACCESS_FAULT, LOAD_PAGE_FAULT,
			STORE_AMO_ADDRESS_MISALIGNED, STORE_AMO_ACCESS_FAULT, STORE_AMO_PAGE_FAULT:
				trap_guest_address = raise_expt && guest_data;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			INSTRUCTION_GUEST_PAGE_FAULT, LOAD_GUEST_PAGE_FAULT,
			STORE_AMO_GUEST_PAGE_FAULT: trap_guest_address = raise_expt;
`endif
			default: trap_guest_address = 1'b0;
		endcase
	end
`endif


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
		case (csr_access_addr)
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
				(UIntX'(menvcfg_cbom) << 4) | (menvcfg_pbmte ? PBMTE_MASK : '0);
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
			TIME    : rdata = aclint.mtime
`ifdef SVCPU_EXPERIMENTAL_H_BARE
				+ (guest_active ? htimedelta : UIntX'(0))
`endif
				;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
			HSTATUS_ADDR: rdata = hstatus;
			HENVCFG_ADDR: rdata = UIntX'(henvcfg_fiom) | (guest_stce_enabled ? STCE_MASK : '0) |
				(UIntX'(henvcfg_pmm) << 32) | (henvcfg_cbze ? CBZE_MASK : '0) |
				(UIntX'(henvcfg_cbom) << 4) | (vs_pbmte ? HENVCFG_PBMTE_MASK : '0);
`ifdef SVCPU_EXPERIMENTAL_SSTC
			VSTIMECMP_ADDR: rdata = vstimecmp;
`endif
`ifdef SVCPU_EXPERIMENTAL_SHA_STATEEN
			12'h30c, 12'h30d, 12'h30e, 12'h30f: rdata =
				(mstateen_se[stateen_index] ? STATEEN_SE : '0) |
				(csr_addr == MSTATEEN0 && mstateen_envcfg ? STATEEN_ENVCFG : '0);
			12'h60c, 12'h60d, 12'h60e, 12'h60f: rdata =
				(mstateen_se[stateen_index] && hstateen_se[stateen_index] ? STATEEN_SE : '0) |
				(csr_addr == HSTATEEN0 && mstateen_envcfg && hstateen_envcfg ? STATEEN_ENVCFG : '0);
			// No user state in this profile is controlled by sstateen.
			12'h10c, 12'h10d, 12'h10e, 12'h10f: rdata = '0;
`endif
			HEDELEG_ADDR: rdata = hedeleg;
			HIDELEG_ADDR: rdata = hideleg;
			HCOUNTEREN_ADDR: rdata = UIntX'(hcounteren);
			HTIMEDELTA_ADDR: rdata = htimedelta;
			HIE_ADDR: rdata = mie & H_IRQ_MASK;
			HVIP_ADDR: rdata = hvip;
			HIP_ADDR: rdata = hip_view;
			VSSTATUS_ADDR: rdata = vsstatus_read;
			VSTVEC_ADDR: rdata = vstvec;
			VSSCRATCH_ADDR: rdata = vsscratch;
			VSEPC_ADDR: rdata = vsepc;
			VSCAUSE_ADDR: rdata = vscause;
			VSTVAL_ADDR: rdata = vstval;
			VSIP_ADDR: rdata = (hip_view & hideleg) >> 1;
			VSIE_ADDR: rdata = (mie & hideleg) >> 1;
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
			VSATP: rdata = vsatp;
`else
			VSATP: rdata = '0;
`endif
			HGEIE_ADDR, HGEIP_ADDR: rdata = '0; // GEILEN=0.
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			HGATP: rdata = hgatp;
			HTVAL_ADDR: rdata = htval;
			MTVAL2_ADDR: rdata = mtval2;
			HTINST_ADDR: rdata = htinst;
			MTINST_ADDR: rdata = mtinst;
`else
			HGATP, HTVAL_ADDR, HTINST_ADDR, MTVAL2_ADDR, MTINST_ADDR: rdata = '0;
`endif
`endif
			INSTRET : rdata = minstret;
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
			VSTART_ADDR : rdata = UIntX'(vstart);
			VXSAT_ADDR : rdata = UIntX'(vcsr[0]);
			VXRM_ADDR : rdata = UIntX'(vcsr[2:1]);
			VCSR_ADDR : rdata = UIntX'(vcsr);
			VL_ADDR : rdata = UIntX'(vl);
			VTYPE_ADDR : rdata = vtype;
			VLENB_ADDR : rdata = UIntX'(VECTOR_VLEN) / UIntX'(8);
`endif
`ifdef SVCPU_EXPERIMENTAL_SSCOFPMF
			SCOUNTOVF_ADDR: rdata = scountovf;
			MCOUNTINHIBIT_ADDR: rdata = hpm_inhibit;
`endif
			default: begin
				rdata = '0;
`ifdef SVCPU_EXPERIMENTAL_SSCOFPMF
				if (hpm_addr_supported) begin
					if (csr_is_mhpmevent) rdata = hpm_event_view[hpm_index];
					if (csr_is_mhpmcounter || csr_is_hpmcounter)
						rdata = hpm_counter_view[hpm_index];
				end
`endif
			end
		endcase

`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
		if (inst_is_vset(ctrl)) rdata = UIntX'(next_vl);
`endif

		// write mask
		case (csr_access_addr)
			MSTATUS  : wmask = MSTATUS_WMASK;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
			FFLAGS_ADDR : wmask = UIntX'(8'h1f);
			FRM_ADDR    : wmask = UIntX'(8'h07);
			FCSR_ADDR   : wmask = UIntX'(8'hff);
`endif
			MTVEC    : wmask = MTVEC_WMASK;
			MEDELEG    : wmask = MEDELEG_WMASK;
			MIDELEG    : wmask = MIDELEG_WMASK;
				MIP      : wmask = (MIP_WMASK | H_VSSIP_MASK) & ~(menvcfg_stce ? UIntX'(32) : '0);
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
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
			VSTART_ADDR : wmask = UIntX'(127);
			VCSR_ADDR : wmask = UIntX'(7);
			VXRM_ADDR : wmask = UIntX'(3);
			VXSAT_ADDR : wmask = UIntX'(1);
`endif
			SCAUSE : wmask = SCAUSE_WMASK;
			STVAL : wmask = STVAL_WMASK;
			SIP : wmask = SIP_WMASK & mideleg;
			SIE : wmask = SIE_WMASK & mideleg;
			SATP : wmask = SATP_WMASK;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
			HSTATUS_ADDR: wmask = H_STATUS_MASK;
			HENVCFG_ADDR: wmask = UIntX'(1) | (menvcfg_stce ? STCE_MASK : '0) |
				PMM_MASK | CBZE_MASK | CBOM_MASK | (menvcfg_pbmte ? HENVCFG_PBMTE_MASK : '0);
`ifdef SVCPU_EXPERIMENTAL_SSTC
			VSTIMECMP_ADDR: wmask = '1;
`endif
`ifdef SVCPU_EXPERIMENTAL_SHA_STATEEN
			12'h30c, 12'h30d, 12'h30e, 12'h30f: wmask = STATEEN_SE |
				(csr_addr == MSTATEEN0 ? STATEEN_ENVCFG : '0);
			12'h60c, 12'h60d, 12'h60e, 12'h60f: wmask =
				(mstateen_se[stateen_index] ? STATEEN_SE : '0) |
				(csr_addr == HSTATEEN0 && mstateen_envcfg ? STATEEN_ENVCFG : '0);
`endif
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			HGATP, HTVAL_ADDR, MTVAL2_ADDR, HTINST_ADDR, MTINST_ADDR: wmask = '1;
`endif
			HEDELEG_ADDR: wmask = H_HEDELEG_MASK;
			HIDELEG_ADDR, HVIP_ADDR, HIE_ADDR: wmask = H_IRQ_MASK;
			HIP_ADDR: wmask = H_VSSIP_MASK;
			HCOUNTEREN_ADDR: wmask = MCOUNTEREN_WMASK;
			HTIMEDELTA_ADDR: wmask = '1;
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
			VSATP: wmask = SATP_WMASK;
`endif
			VSSTATUS_ADDR: wmask = SSTATUS_WMASK;
			VSTVEC_ADDR: wmask = STVEC_WMASK;
			VSSCRATCH_ADDR: wmask = SSCRATCH_WMASK;
			VSEPC_ADDR: wmask = SEPC_WMASK;
			VSCAUSE_ADDR: wmask = SCAUSE_WMASK;
			VSTVAL_ADDR: wmask = STVAL_WMASK;
			VSIE_ADDR: wmask = hideleg >> 1;
			VSIP_ADDR: wmask = (hideleg & H_VSSIP_MASK) >> 1;
`endif
`ifdef SVCPU_EXPERIMENTAL_SSCOFPMF
			MCOUNTINHIBIT_ADDR: wmask = HPM_ENABLE_MASK;
`endif
			default: begin
				wmask = '0;
`ifdef SVCPU_EXPERIMENTAL_SSCOFPMF
				if (hpm_addr_supported) begin
					if (csr_is_mhpmcounter) wmask = '1;
					if (csr_is_mhpmevent) wmask = HPM_EVENT_MASK;
				end
`endif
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
`ifdef SVCPU_EXPERIMENTAL_SSCOFPMF
	localparam logic [11:0] SCOUNTOVF_ADDR = 12'hda0;
	// OF, MINH, SINH, UINH, and the event selector. With H there are
	// independent VSINH and VUINH bits, not aliases of SINH and UINH.
	localparam UIntX HPM_EVENT_MASK = UIntX'(64'hf000_0000_0000_0007)
`ifdef SVCPU_EXPERIMENTAL_H_BARE
		| (UIntX'(3) << 58)
`endif
		;
	localparam logic [2:0] HPM_FENCE = 3'd1, HPM_CYCLE = 3'd2, HPM_RETIRE = 3'd3,
		HPM_LOAD = 3'd4, HPM_STORE = 3'd5;
	UIntX hpm_counter [4], hpm_counter_view [4];
	UIntX hpm_event [4], hpm_event_view [4];
	UIntX hpm_inhibit, scountovf;
	logic [3:0] hpm_wrap;
	wire hpm_addr_supported = csr_addr[4:0] >= 5'd3 && csr_addr[4:0] <= 5'd6;
	wire [1:0] hpm_index = 2'(csr_addr[4:0] - 5'd3);
	wire hpm_write = valid && csr_write_en && !raise_trap;
	assign hpm_current_guest = guest_active;

	assign set_s_interrupt_pending = setssip | setstip | ((|hpm_wrap) ? LCOFI_MASK : '0);

	for (genvar n = 0; n < 4; n++) begin : gen_hpm
		PrivMode event_mode;
		logic event_guest, event_fire, tick;
		UIntX counter_next;

		always_comb begin
			event_mode = hpm_retire_mode;
			event_guest = hpm_retire_guest;
			case (hpm_event[n][2:0])
				HPM_FENCE: event_fire = hpm_retire && hpm_fence;
				HPM_CYCLE: begin
					event_mode = mode;
					event_guest = guest_active;
					event_fire = 1'b1;
				end
				HPM_RETIRE: event_fire = hpm_retire;
				HPM_LOAD: event_fire = hpm_retire && hpm_load;
				HPM_STORE: event_fire = hpm_retire && hpm_store;
				default: event_fire = 1'b0;
			endcase
			tick = event_fire && !hpm_inhibit[n+3] &&
				!((event_mode == M && hpm_event[n][62]) ||
				  (event_mode == S && hpm_event[n][event_guest ? 59 : 61]) ||
				  (event_mode == U && hpm_event[n][event_guest ? 58 : 60]));
		end

		assign counter_next = hpm_counter[n] + UIntX'(tick);
		assign hpm_wrap[n] = tick && (&hpm_counter[n]) && !hpm_event[n][63];
		// Forward older instructions retiring this cycle to the CSR in MEM.
		// Cycle events instead expose the sampled counter, like mcycle.
		wire forward_retire = hpm_event[n][2:0] != HPM_CYCLE;
		assign hpm_counter_view[n] = forward_retire ? counter_next : hpm_counter[n];
		assign hpm_event_view[n] = hpm_event[n] |
			((forward_retire && hpm_wrap[n]) ? (UIntX'(1) << 63) : '0);

		always_ff @(posedge clk or negedge rst) begin
			if (!rst) begin
				hpm_counter[n] <= '0;
				hpm_event[n] <= '0;
			end else begin
				hpm_counter[n] <= counter_next;
				if (hpm_write && hpm_index == 2'(n) && hpm_addr_supported) begin
					if (csr_is_mhpmcounter) hpm_counter[n] <= wdata;
					if (csr_is_mhpmevent)
						hpm_event[n] <= (wdata & HPM_EVENT_MASK) |
							(hpm_wrap[n] ? (UIntX'(1) << 63) : '0);
				end
				if (hpm_wrap[n]) hpm_event[n][63] <= 1'b1;
			end
		end
	end

	always_comb begin
		scountovf = '0;
		for (int n = 0; n < 4; n++) begin
			scountovf[n+3] = hpm_event_view[n][63] && (mode == M || (mcounteren[n+3]
`ifdef SVCPU_EXPERIMENTAL_H_BARE
				&& (!guest_active || hcounteren[n+3])
`endif
				));
		end
	end

	always_ff @(posedge clk or negedge rst) begin
		if (!rst) hpm_inhibit <= '0;
		else if (hpm_write && csr_addr == MCOUNTINHIBIT_ADDR)
			hpm_inhibit <= wdata & HPM_ENABLE_MASK;
	end
`else
	assign set_s_interrupt_pending = setssip | setstip;
`endif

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
`ifdef SVCPU_EXPERIMENTAL_H_BARE
			guest_active <= 1'b0;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			hgatp <= '0;
			htval <= '0;
			mtval2 <= '0;
			htinst <= '0;
			mtinst <= '0;
`endif
			hstatus <= H_VSXL;
			henvcfg_fiom <= 1'b0;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
			henvcfg_pbmte <= 1'b0;
`endif
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOZ
			henvcfg_cbze <= 1'b0;
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
			henvcfg_cbom <= '0;
`endif
`ifdef SVCPU_EXPERIMENTAL_SSNPM
			henvcfg_pmm <= '0;
`endif
`ifdef SVCPU_EXPERIMENTAL_SSTC
			henvcfg_stce <= 1'b0;
			vstimecmp <= '1;
`endif
`ifdef SVCPU_EXPERIMENTAL_SHA_STATEEN
			mstateen_se <= '0;
			hstateen_se <= '0;
			mstateen_envcfg <= 1'b0;
			hstateen_envcfg <= 1'b0;
`endif
			hedeleg <= '0;
			hideleg <= '0;
			hcounteren <= '0;
			htimedelta <= '0;
			hvip <= '0;
			vsstatus <= MSTATUS_UXL;
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
			vsatp <= '0;
`endif
			vstvec <= '0;
			vsscratch <= '0;
			vsepc <= '0;
			vscause <= '0;
			vstval <= '0;
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
			vstart <= '0;
			vcsr <= '0;
			vtype <= VILL;
			vl <= '0;
`endif
			mstatus  <=  MSTATUS_UXL | MSTATUS_SXL;
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
			fcsr     <= '0;
`endif
			mtvec    <= '0;
			medeleg    <= '0;
			mideleg    <= H_IRQ_MASK;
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
			menvcfg_pbmte <= 1'b0;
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
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
					if (raise_expt && vector_mem_fault) begin
						// Earlier elements are committed. Restart the same PC
						// at the element whose translation/access failed.
						vstart <= vector_fault_index;
						mstatus[10:9] <= 2'b11;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
						if (guest_active) vsstatus[10:9] <= 2'b11;
`endif
					end
`endif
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
`ifdef SVCPU_EXPERIMENTAL_H_BARE
						guest_active <= trap_to_guest;
						if (trap_to_guest) begin
							vsepc <= xepc;
							vscause <= trap_cause;
							vstval <= raise_expt ? expt_value : '0;
							vsstatus[5] <= vsstatus[1];
							vsstatus[1] <= 1'b0;
							vsstatus[8] <= mode[0];
						end else
`endif
						if (trap_mode_next == M) begin
`ifdef SVCPU_EXPERIMENTAL_H_BARE
							mstatus[39] <= guest_active;
							mstatus[38] <= trap_guest_address;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
							mtval2 <= raise_expt && expt_info.valid ? expt_info.gpa_shift : '0;
							mtinst <= raise_expt && expt_info.valid ? expt_info.fault_inst : '0;
`endif
`endif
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
`ifdef SVCPU_EXPERIMENTAL_H_BARE
							hstatus[7] <= guest_active;
							if (guest_active) hstatus[8] <= mode[0];
							hstatus[6] <= trap_guest_address;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
							htval <= raise_expt && expt_info.valid ? expt_info.gpa_shift : '0;
							htinst <= raise_expt && expt_info.valid ? expt_info.fault_inst : '0;
`endif
`endif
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
`ifdef SVCPU_EXPERIMENTAL_H_BARE
						guest_active <= return_to_guest;
`endif
						if (is_mret) begin
`ifdef SVCPU_EXPERIMENTAL_H_BARE
							mstatus[39] <= 1'b0;
`endif
							//save mstatus.mie to mstatus.mipe
							// and set mstatus.mpie = 1
							mstatus[3] <= mstatus[7];
							mstatus[7] <= 1'b1;
							// set mstatus.mpp = U (least priviledge level)
							mstatus[12:11] <= U;
						end else if (is_sret) begin
`ifdef SVCPU_EXPERIMENTAL_H_BARE
							if (guest_active) begin
								vsstatus[1] <= vsstatus[5];
								vsstatus[5] <= 1'b1;
								vsstatus[8] <= 1'b0;
							end else begin
								hstatus[7] <= 1'b0;
`endif
							//set sstatus.sie = sstatus.spie
							//    sstatus.spie = 1
							mstatus[1] <= mstatus[5];
							mstatus[5] <= 1'b1;
							//set sstatus.spp <= U
							mstatus[8] <= 0;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
							end
`endif
						end
						if (trace_timer_active) begin
							trace_post_timer_count <= 3'd4;
							trace_post_timer_last_minstret <= minstret;
							trace_timer_active <= 1'b0;
						end
					end
					mode <= trap_mode_next;
				end else begin
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
					if (inst_is_vset(ctrl)) begin
						vl <= next_vl;
						vtype <= next_vtype;
						vstart <= '0;
						mstatus[10:9] <= 2'b11;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
						if (guest_active) vsstatus[10:9] <= 2'b11;
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_INT
					end else if (vector_commit) begin
						vstart <= '0;
						if (vector_sat_acc) vcsr[0] <= 1'b1;
						mstatus[10:9] <= 2'b11;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
						if (guest_active) vsstatus[10:9] <= 2'b11;
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
						if (vector_trim_pending) vl <= {1'b0, vector_fault_index};
`endif
`endif
					end else if (csr_write_en && csr_is_vector(csr_addr)) begin
						mstatus[10:9] <= 2'b11;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
						if (guest_active) vsstatus[10:9] <= 2'b11;
`endif
						case (csr_addr)
							VSTART_ADDR: vstart <= wdata[6:0];
							VCSR_ADDR: vcsr <= wdata[2:0];
							VXRM_ADDR: vcsr[2:1] <= wdata[1:0];
							VXSAT_ADDR: vcsr[0] <= wdata[0];
							default: ;
						endcase
					end
`endif
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
					if (fp_fpr_write_commit || (csr_write_en && csr_is_fp(csr_addr))) begin
						mstatus[14:13] <= 2'b11;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
						if (guest_active) vsstatus[14:13] <= 2'b11;
`endif
					end
`endif
`ifdef SVCPU_EXPERIMENTAL_FP_ARITH
					// FP compare writes a GPR but can still modify FP state.
					if (|(fp_fflags_set & ~fcsr[4:0])) begin
						fcsr[4:0] <= fcsr[4:0] | fp_fflags_set;
						mstatus[14:13] <= 2'b11;
`ifdef SVCPU_EXPERIMENTAL_H_BARE
						if (guest_active) vsstatus[14:13] <= 2'b11;
`endif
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
						case (csr_access_addr) //これらはそれぞれのCSRレジスタにwdataを入れている。
							MSTATUS  : mstatus  <= validate_mstatus(mstatus, wdata);
`ifdef SVCPU_EXPERIMENTAL_H_BARE
							HSTATUS_ADDR: begin
								hstatus <= wdata;
`ifdef SVCPU_EXPERIMENTAL_SSNPM
								hstatus[49:48] <= pmm_warl(hstatus[49:48], wdata[49:48]);
`endif
							end
							// FENCE already orders both memory and I/O.
							HENVCFG_ADDR: begin
								henvcfg_fiom <= wdata[0];
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
								if (menvcfg_pbmte) henvcfg_pbmte <= wdata[62];
`endif
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOZ
								henvcfg_cbze <= wdata[7];
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
								henvcfg_cbom <= cbo_maint_warl(henvcfg_cbom, wdata[6:4]);
`endif
`ifdef SVCPU_EXPERIMENTAL_SSNPM
								henvcfg_pmm <= pmm_warl(henvcfg_pmm, wdata[33:32]);
`endif
`ifdef SVCPU_EXPERIMENTAL_SSTC
								if (menvcfg_stce) henvcfg_stce <= wdata[63];
`endif
							end
`ifdef SVCPU_EXPERIMENTAL_SSTC
							VSTIMECMP_ADDR: vstimecmp <= wdata;
`endif
`ifdef SVCPU_EXPERIMENTAL_SHA_STATEEN
							12'h30c, 12'h30d, 12'h30e, 12'h30f: begin
								mstateen_se[stateen_index] <= wdata[63];
								if (csr_addr == MSTATEEN0) mstateen_envcfg <= wdata[62];
							end
							12'h60c, 12'h60d, 12'h60e, 12'h60f: begin
								if (mstateen_se[stateen_index]) hstateen_se[stateen_index] <= wdata[63];
								if (csr_addr == HSTATEEN0 && mstateen_envcfg) hstateen_envcfg <= wdata[62];
							end
`endif
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
							HGATP: begin
								// WARL Bare/Sv39x4, 16 KiB root, VMIDLEN=0.
								case (wdata[63:60])
									4'd0: hgatp <= '0;
									4'd8: hgatp <= {4'd8, 16'b0, wdata[43:2], 2'b0};
									default: ;
								endcase
							end
							HTVAL_ADDR: htval <= wdata;
							MTVAL2_ADDR: mtval2 <= wdata;
							HTINST_ADDR: htinst <= wdata == UIntX'(64'h3000) ? wdata : '0;
							MTINST_ADDR: mtinst <= wdata == UIntX'(64'h3000) ? wdata : '0;
`endif
							HEDELEG_ADDR: hedeleg <= wdata;
							HIDELEG_ADDR: hideleg <= wdata;
							HCOUNTEREN_ADDR: hcounteren <= wdata[31:0];
							HTIMEDELTA_ADDR: htimedelta <= wdata;
							HIE_ADDR: mie <= (mie & ~H_IRQ_MASK) | (wdata & H_IRQ_MASK);
							HVIP_ADDR: hvip <= wdata & H_IRQ_MASK;
							HIP_ADDR: hvip[2] <= wdata[2];
`ifdef SVCPU_EXPERIMENTAL_H_VS_SV39
							VSATP: vsatp <= validate_satp(vsatp, wdata);
`endif
							VSSTATUS_ADDR: vsstatus <= wdata & ~UIntX'(64'h8000_0000_0000_0000);
							VSTVEC_ADDR: vstvec <= wdata;
							VSSCRATCH_ADDR: vsscratch <= wdata;
							VSEPC_ADDR: vsepc <= wdata;
							VSCAUSE_ADDR: vscause <= wdata;
							VSTVAL_ADDR: vstval <= wdata;
							VSIE_ADDR: mie <= (mie & ~hideleg) | ((wdata << 1) & hideleg);
							VSIP_ADDR: if (hideleg[2]) hvip[2] <= wdata[1];
`endif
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
`ifdef SVCPU_EXPERIMENTAL_H_BARE
									hvip[2] <= wdata[2];
`endif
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
								menvcfg_pbmte <= wdata[62];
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
								senvcfg_pmm <= pmm_warl(senvcfg_pmm, wdata[33:32]);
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
`ifdef SVCPU_EXPERIMENTAL_SHA_STATEEN
			if (addr inside {[MSTATEEN0:MSTATEEN3], [HSTATEEN0:HSTATEEN3],
				[SSTATEEN0:SSTATEEN3]}) return 1'b1;
`endif
`ifdef SVCPU_EXPERIMENTAL_FP_STATE
			if (csr_is_fp(addr)) begin
				return 1'b1;
			end
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_CFG
			if (csr_is_vector(addr)) return 1'b1;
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
`ifdef SVCPU_EXPERIMENTAL_SSCOFPMF
					SCOUNTOVF_ADDR,
`endif
					SENVCFG,
					SSCRATCH,
					SEPC,
					SCAUSE,
					STVAL,
					SIP,
					SATP,
`ifdef SVCPU_EXPERIMENTAL_H_BARE
					VSSTATUS_ADDR, VSIE_ADDR, VSTVEC_ADDR, VSSCRATCH_ADDR, VSEPC_ADDR,
					VSCAUSE_ADDR, VSTVAL_ADDR, VSIP_ADDR, VSATP, HSTATUS_ADDR,
					HEDELEG_ADDR, HIDELEG_ADDR, HIE_ADDR, HTIMEDELTA_ADDR, HCOUNTEREN_ADDR,
					HGEIE_ADDR, HENVCFG_ADDR, HTVAL_ADDR, HIP_ADDR, HVIP_ADDR, HTINST_ADDR, HGATP,
					HGEIP_ADDR, MTINST_ADDR, MTVAL2_ADDR,
`ifdef SVCPU_EXPERIMENTAL_SSTC
					VSTIMECMP_ADDR,
`endif
`endif
					CYCLE,
					TIME,
					INSTRET: csr_is_implemented = 1'b1;
					default: csr_is_implemented = 1'b0;
				endcase
			end
		end
	endfunction
endmodule : csrunit
