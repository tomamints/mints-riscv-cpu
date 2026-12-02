// TLB size (I and D translation each): performance only. Default 8.
`ifndef SVCPU_TLB_ENTRIES
`define SVCPU_TLB_ENTRIES 8
`endif
`ifndef SVCPU_PMP_CARRY_COMPARE
`define SVCPU_PMP_CARRY_COMPARE 0
`endif
import eei::*;

module address_translation #(
	parameter string PERF_NAME = "TRANSLATION"
) (
	input logic clk,
	input logic rst,
	input logic flush,
	input logic tlb_flush,

	input logic req_valid,
	output logic req_ready,
	input Addr req_va,
	input PrivMode req_priv_mode,
	input PmpAccessType req_access_type,
	input logic req_sum,
	input logic req_mxr,
	input UIntX satp,
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	input UIntX hgatp,
	input logic gstage_mxr,
`endif
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	input logic pbmte,
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	input logic gstage_pbmte,
`endif
	output Pbmt rsp_pbmt,
`endif
	input UIntX pmpcfg0,
	input PmpRegion [7:0] pmp_regions,

	output logic rsp_valid,
	input logic rsp_ready,
	output Addr rsp_pa,
	output logic rsp_fault,
	output Sv39Fault rsp_fault_detail,
	output CsrCause rsp_fault_cause,
	output Addr rsp_fault_value,
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	output Addr rsp_fault_gpa_shift,
	output UIntX rsp_fault_inst,
`endif

	output logic ptw_mem_valid,
	output Addr ptw_mem_addr,
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	output Pbmt ptw_mem_pbmt,
`endif
	input logic ptw_mem_ready,
	input logic ptw_mem_rvalid,
	input logic ptw_mem_error,
	input logic [MEMBUS_DATA_WIDTH-1:0] ptw_mem_rdata
);

	typedef enum logic [1:0] {
		Idle,
		PtwWait,
		Refill,
		Response
	} State;

	State state;

	Addr pending_va;
	PrivMode pending_priv_mode;
	PmpAccessType pending_access_type;
	logic pending_sum;
	logic pending_mxr;
	UIntX pending_satp;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	logic pending_pbmte;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	logic pending_gstage_pbmte;
	Pbmt nested_pbmt, nested_mem_pbmt;
`endif
`endif
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	UIntX pending_hgatp;
	logic pending_gstage_mxr;
	Addr result_gpa_shift, walk_gpa_shift;
	UIntX result_fault_inst, walk_fault_inst;
	wire use_gstage = req_priv_mode != M && hgatp[63:60] == 4'd8;
	wire pending_gstage = pending_hgatp[63:60] == 4'd8 && pending_priv_mode != M;
	assign rsp_fault_gpa_shift = fast_rsp_valid ? '0 : result_gpa_shift;
	assign rsp_fault_inst = fast_rsp_valid ? '0 : result_fault_inst;
`else
	wire use_gstage = 1'b0;
`endif
`ifdef SVCPU_EXPERIMENTAL_H_G_TLB
	// Cache only a successful VA-to-system-PA mapping for one access type
	// and permission context. Keep final physical PMP/PMA checks downstream.
	// A cached read can never authorize a write or an execute-read.
	typedef struct packed {
		logic [51:0] vpn;
		UIntX vsatp_key;
		UIntX hgatp_key;
		PmpAccessType access_type;
		PrivMode priv_mode;
		logic sum;
		logic vs_mxr;
		logic hs_mxr;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		logic vs_pbmte;
		logic g_pbmte;
`endif
	} GuestTlbKey;
	typedef struct packed {
		logic valid;
		GuestTlbKey key;
		logic [51:0] ppn;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		Pbmt pbmt;
`endif
	} GuestTlbEntry;

	localparam int GUEST_TLB_ENTRIES = 8;
	GuestTlbEntry guest_tlb [GUEST_TLB_ENTRIES];
	logic [$clog2(GUEST_TLB_ENTRIES)-1:0] guest_tlb_next;
	GuestTlbKey guest_lookup_key, guest_refill_key;
	logic guest_tlb_hit;
	Addr guest_tlb_pa;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	Pbmt guest_tlb_pbmt;
`endif
	assign guest_lookup_key = '{req_va[63:12], satp, hgatp, req_access_type,
		req_priv_mode, req_sum, req_mxr, gstage_mxr
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		, pbmte, gstage_pbmte
`endif
	};
	assign guest_refill_key = '{pending_va[63:12], pending_satp, pending_hgatp,
		pending_access_type, pending_priv_mode, pending_sum, pending_mxr, pending_gstage_mxr
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		, pending_pbmte, pending_gstage_pbmte
`endif
	};

	always_comb begin
		guest_tlb_hit = 1'b0;
		guest_tlb_pa = '0;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		guest_tlb_pbmt = PBMT_PMA;
`endif
		if (state == Idle && req_valid && use_gstage && !flush && !tlb_flush) begin
			for (int i = 0; i < GUEST_TLB_ENTRIES; i++) begin
				if (guest_tlb[i].valid && guest_tlb[i].key == guest_lookup_key) begin
					guest_tlb_hit = 1'b1;
					guest_tlb_pa = {guest_tlb[i].ppn, req_va[11:0]};
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
					guest_tlb_pbmt = guest_tlb[i].pbmt;
`endif
				end
			end
		end
	end

	always_ff @(posedge clk or negedge rst) begin
		if (!rst) begin
			guest_tlb <= '{default: '0};
			guest_tlb_next <= '0;
		end else if (tlb_flush) begin
			// SFENCE and both HFENCE instructions use whole-TLB invalidation.
			for (int i = 0; i < GUEST_TLB_ENTRIES; i++) guest_tlb[i].valid <= 1'b0;
			guest_tlb_next <= '0;
		end else if (!flush && state == PtwWait && pending_gstage && ptw_done && !ptw_fault) begin
			guest_tlb[guest_tlb_next] <= '{1'b1, guest_refill_key, ptw_pa[63:12]
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
				, nested_pbmt
`endif
			};
			guest_tlb_next <= guest_tlb_next + 1'b1;
		end
	end
`else
	wire guest_tlb_hit = 1'b0;
	wire Addr guest_tlb_pa = '0;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	wire Pbmt guest_tlb_pbmt = PBMT_PMA;
`endif
`endif
	logic ptw_started;

	Addr result_pa;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	Pbmt result_pbmt, tlb_pbmt;
	Pbmt fast_rsp_pbmt;
	logic fast_rsp_pbmt_disabled;
	assign fast_rsp_pbmt = guest_tlb_hit ? guest_tlb_pbmt :
		fast_rsp_is_tlb_hit ? tlb_pbmt : PBMT_PMA;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	assign ptw_mem_pbmt = nested_mem_valid ? nested_mem_pbmt : PBMT_PMA;
`else
	assign ptw_mem_pbmt = PBMT_PMA;
`endif
	assign fast_rsp_pbmt_disabled = fast_rsp_is_tlb_hit && !pbmte && tlb_pbmt != PBMT_PMA;
	assign rsp_pbmt = fast_rsp_valid ? fast_rsp_pbmt : result_pbmt;
`else
	wire fast_rsp_pbmt_disabled = 1'b0;
`endif
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
`ifndef SYNTHESIS
	always_ff @(posedge clk)
		if (rst && req_valid && req_ready && guest_tlb_hit &&
		    guest_tlb_pbmt != PBMT_PMA && $test$plusargs("TRACE_SVPBMT"))
			$display("[SVPBMT-GTLB] port=%s type=%0d pa=%h",
				PERF_NAME, guest_tlb_pbmt, guest_tlb_pa);
`endif
`endif
	logic result_fault;
	Sv39Fault result_fault_detail;
	CsrCause result_fault_cause;
	Addr result_fault_value;
	Addr refill_pa;
	UIntX refill_leaf_pte;
	logic [1:0] refill_leaf_level;
	logic refill_leaf_valid;

	logic tlb_hit;
	Addr tlb_pa;
	logic tlb_fault;
	Sv39Fault tlb_fault_detail;
	logic tlb_lookup_valid;
	logic tlb_refill_valid;
	logic req_needs_ptw;
	logic fast_rsp_valid;
	Addr fast_rsp_pa;
	logic fast_rsp_fault;
	Sv39Fault fast_rsp_fault_detail;
	CsrCause fast_rsp_fault_cause;
	Addr fast_rsp_fault_value;
	logic fast_rsp_is_bare;
	logic fast_rsp_is_unsupported;
	logic fast_rsp_is_tlb_hit;

	logic ptw_start;
	logic ptw_ready;
	logic ptw_done;
	logic ptw_fault;
	Sv39Fault ptw_fault_detail;
	Addr ptw_pa;
	CsrCause ptw_fault_cause;
	Addr ptw_fault_value;
	logic ptw_leaf_valid;
	UIntX ptw_leaf_pte;
	logic [1:0] ptw_leaf_level;
	logic ptw_mem_valid_raw;
	logic ptw_mem_pmp_allow;
	logic ptw_mem_ready_to_ptw;
	logic ptw_mem_rvalid_to_ptw;
	logic ptw_mem_error_to_ptw;
	logic [MEMBUS_DATA_WIDTH-1:0] ptw_mem_rdata_to_ptw;
	logic ptw_pmp_fault_pending;
	logic ptw_pmp_deny_fire;
	logic ptw_perf_state_req;
	logic ptw_perf_state_wait_resp;
	logic ptw_perf_state_check;
	logic ptw_perf_state_done;

	UInt64 perf_req_count;
	UInt64 perf_bare_count;
	UInt64 perf_unsupported_mode_count;
	UInt64 perf_lookup_count;
	UInt64 perf_hit_count;
	UInt64 perf_hit_fault_count;
	UInt64 perf_miss_count;
	UInt64 perf_miss_cycle_count;
	UInt64 perf_ptw_start_count;
	UInt64 perf_ptw_done_count;
	UInt64 perf_ptw_fault_count;
	UInt64 perf_ptw_mem_req_count;
	UInt64 perf_ptw_mem_resp_count;
	UInt64 perf_leaf_l0_count;
	UInt64 perf_leaf_l1_count;
	UInt64 perf_leaf_l2_count;
	UInt64 perf_refill_count;
	UInt64 perf_superpage_refill_count;
	UInt64 perf_flush_count;
	UInt64 perf_ptw_req_wait_cycle;
	UInt64 perf_ptw_rsp_wait_cycle;
	UInt64 perf_ptw_check_cycle;
	UInt64 perf_ptw_pmp_deny_count;
	UInt64 perf_ptw_pmp_deny_cycle;
	UInt64 perf_ptw_other_cycle;
	UInt64 perf_fast_bare_count;
	UInt64 perf_fast_unsupported_count;
	UInt64 perf_fast_hit_count;
	UInt64 perf_fast_hit_fault_count;
	UInt64 perf_held_response_count;

	// The TLB tag contains only VPN[26:0]. Reject a non-canonical Sv39
	// address before it can alias an existing entry with the same VPN.
	assign req_needs_ptw =
		use_gstage || (satp[63:60] == 4'd8 &&
		req_priv_mode != M &&
		req_va[63:39] == {25{req_va[38]}});

	assign fast_rsp_is_bare =
		!use_gstage && (satp[63:60] == 4'd0 || req_priv_mode == M);

	assign fast_rsp_is_unsupported =
		!req_needs_ptw && !fast_rsp_is_bare;

	/*
	 * req_readyを決めるためにtlb_hitを使用する。
	 * そのため、TLB lookup自体をreq_readyへ依存させてはいけない。
	 */
	assign tlb_lookup_valid =
		state == Idle &&
		req_valid &&
		req_needs_ptw &&
		!use_gstage &&
		!flush &&
		!tlb_flush;

	assign fast_rsp_is_tlb_hit =
		req_needs_ptw && !use_gstage && tlb_hit;

	/*
	 * Bare/M-modeまたはunsupported mode:
	 *   PTWは不要なので、Idleなら受理できる。
	 *
	 * Sv39でTLB hit:
	 *   PTWがbusyまたはflush後の応答をdrain中でも受理できる。
	 *
	 * Sv39でTLB miss:
	 *   PTWがreadyの場合にだけ受理する。
	 */
	assign req_ready =
		state == Idle &&
		!flush &&
		!tlb_flush &&
		(
			!req_needs_ptw ||
			tlb_hit ||
			guest_tlb_hit ||
			ptw_ready
		);

	assign fast_rsp_valid =
		state == Idle &&
		req_valid &&
		req_ready &&
		(
			fast_rsp_is_bare ||
			fast_rsp_is_unsupported ||
			fast_rsp_is_tlb_hit ||
			guest_tlb_hit
		);

	assign fast_rsp_pa =
		fast_rsp_is_bare ? req_va :
		guest_tlb_hit ? guest_tlb_pa :
		fast_rsp_is_tlb_hit ? tlb_pa :
		'0;

	assign fast_rsp_fault =
		fast_rsp_is_unsupported || fast_rsp_pbmt_disabled ||
		(fast_rsp_is_tlb_hit && tlb_fault);

	assign fast_rsp_fault_detail =
		fast_rsp_is_unsupported ? SV39_FAULT_ADDR_INVALID :
		fast_rsp_pbmt_disabled ? SV39_FAULT_RESERVED :
		(fast_rsp_is_tlb_hit && tlb_fault) ? tlb_fault_detail :
		SV39_FAULT_NONE;

	assign fast_rsp_fault_cause =
		fast_rsp_fault ?
			page_fault_cause(req_access_type) :
			CsrCause'(0);

	assign fast_rsp_fault_value = req_va;

	assign rsp_valid =
		fast_rsp_valid ||
		state == Response;

	assign rsp_pa =
		fast_rsp_valid ?
			fast_rsp_pa :
			result_pa;

	assign rsp_fault =
		fast_rsp_valid ?
			fast_rsp_fault :
			result_fault;

	assign rsp_fault_detail =
		fast_rsp_valid ?
			fast_rsp_fault_detail :
			result_fault_detail;

	assign rsp_fault_cause =
		fast_rsp_valid ?
			fast_rsp_fault_cause :
			result_fault_cause;

	assign rsp_fault_value =
		fast_rsp_valid ?
			fast_rsp_fault_value :
			result_fault_value;

	assign ptw_start =
		state == PtwWait &&
		!ptw_started &&
		ptw_ready;

	assign tlb_refill_valid =
		state == Refill &&
		refill_leaf_valid;

	assign ptw_mem_valid =
		ptw_mem_valid_raw &&
		ptw_mem_pmp_allow;

	assign ptw_mem_ready_to_ptw =
		ptw_mem_pmp_allow ?
			ptw_mem_ready :
			!flush;

	assign ptw_mem_rvalid_to_ptw =
		ptw_mem_rvalid ||
		ptw_pmp_fault_pending;

	assign ptw_mem_error_to_ptw =
		ptw_mem_error ||
		ptw_pmp_fault_pending;

	assign ptw_mem_rdata_to_ptw =
		ptw_pmp_fault_pending ?
			'0 :
			ptw_mem_rdata;

	assign ptw_pmp_deny_fire =
		ptw_mem_valid_raw &&
		!ptw_mem_pmp_allow &&
		ptw_mem_ready_to_ptw;

	function automatic CsrCause page_fault_cause(
		input PmpAccessType access_type
	);
		unique case (access_type)
			PMP_ACCESS_EXEC: begin
				return INSTRUCTION_PAGE_FAULT;
			end

			PMP_ACCESS_WRITE: begin
				return STORE_AMO_PAGE_FAULT;
			end

			default: begin
				return LOAD_PAGE_FAULT;
			end
		endcase
	endfunction

	tlb #(
		.ENTRY_COUNT(`SVCPU_TLB_ENTRIES),
		.VPN_WIDTH(27),
		.PPN_WIDTH(44),
		.ASID_WIDTH(16)
	) translation_tlb (
		.clk(clk),
		.rst(rst),
		.flush(tlb_flush),

		.lookup_valid(tlb_lookup_valid),
		.lookup_va(req_va),
		.lookup_asid(satp[59:44]),
		.lookup_priv_mode(req_priv_mode),
		.lookup_access_type(req_access_type),
		.lookup_sum(req_sum),
		.lookup_mxr(req_mxr),

		.hit(tlb_hit),
		.pa(tlb_pa),
		.fault(tlb_fault),
		.fault_detail(tlb_fault_detail),

		.refill_valid(tlb_refill_valid),
		.refill_va(pending_va),
		.refill_asid(pending_satp[59:44]),
		.refill_ppn(refill_leaf_pte[53:10]),
		.refill_level(refill_leaf_level),
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		.refill_pbmt(Pbmt'(refill_leaf_pte[62:61])),
		.pbmt(tlb_pbmt),
`endif
		.refill_r(refill_leaf_pte[1]),
		.refill_w(refill_leaf_pte[2]),
		.refill_x(refill_leaf_pte[3]),
		.refill_u(refill_leaf_pte[4]),
		.refill_g(refill_leaf_pte[5]),
		.refill_a(refill_leaf_pte[6]),
		.refill_d(refill_leaf_pte[7])
	);

	pmp_checker #(.CARRY_COMPARE(`SVCPU_PMP_CARRY_COMPARE)) ptw_pmp_checker (
		.priv_mode(S),
		.access_start(ptw_mem_addr),
		.access_size(UIntX'(8)),
		.access_type(PMP_ACCESS_READ),
		.pmpcfg0(pmpcfg0),
		.pmp_regions(pmp_regions),
		.allow(ptw_mem_pmp_allow)
	);

`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	// Never overlap the two physical walkers. Both observe a late
	// response so the originally accepted read can drain on redirect.
	logic base_ready, base_done, base_fault, base_mem_valid;
	Sv39Fault base_fault_detail;
	CsrCause base_fault_cause;
	Addr base_pa, base_fault_value, base_mem_addr;
	logic base_leaf_valid;
	UIntX base_leaf_pte;
	logic [1:0] base_leaf_level;
	logic nested_ready, nested_done, nested_fault, nested_mem_valid;
	Sv39Fault nested_fault_detail;
	CsrCause nested_fault_cause;
	Addr nested_pa, nested_fault_value, nested_mem_addr;
	assign ptw_ready = base_ready && nested_ready;
	assign ptw_done = pending_gstage ? nested_done : base_done;
	assign ptw_fault = pending_gstage ? nested_fault : base_fault;
	assign ptw_fault_detail = pending_gstage ? nested_fault_detail : base_fault_detail;
	assign ptw_fault_cause = pending_gstage ? nested_fault_cause : base_fault_cause;
	assign ptw_fault_value = pending_gstage ? nested_fault_value : base_fault_value;
	assign ptw_pa = pending_gstage ? nested_pa : base_pa;
	assign ptw_leaf_valid = !pending_gstage && base_leaf_valid;
	assign ptw_leaf_pte = pending_gstage ? '0 : base_leaf_pte;
	assign ptw_leaf_level = pending_gstage ? '0 : base_leaf_level;
	assign ptw_mem_valid_raw = nested_mem_valid || base_mem_valid;
	assign ptw_mem_addr = nested_mem_valid ? nested_mem_addr : base_mem_addr;

	guest_address_walk nested_walk (
		.clk(clk), .rst(rst), .flush(flush),
		.start(ptw_start && pending_gstage), .ready(nested_ready),
		.va(pending_va), .access_type(pending_access_type), .priv_mode(pending_priv_mode),
		.sum(pending_sum), .vs_mxr(pending_mxr), .hs_mxr(pending_gstage_mxr),
		.vsatp(pending_satp), .hgatp(pending_hgatp),
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		.vs_pbmte(pending_pbmte), .g_pbmte(pending_gstage_pbmte),
		.pbmt(nested_pbmt), .mem_pbmt(nested_mem_pbmt),
`endif
		.done(nested_done), .fault(nested_fault), .fault_detail(nested_fault_detail),
		.fault_cause(nested_fault_cause), .fault_value(nested_fault_value),
		.fault_gpa_shift(walk_gpa_shift), .fault_inst(walk_fault_inst), .pa(nested_pa),
		.mem_valid(nested_mem_valid), .mem_addr(nested_mem_addr),
		.mem_ready(ptw_mem_ready_to_ptw && nested_mem_valid),
		.mem_rvalid(ptw_mem_rvalid_to_ptw), .mem_error(ptw_mem_error_to_ptw),
		.mem_rdata(ptw_mem_rdata_to_ptw)
	);
`endif

	sv39_ptw ptw (
		.clk(clk),
		.rst(rst),
		.flush(flush),
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
		.start(ptw_start && !pending_gstage),
		.ready(base_ready),
`else
		.start(ptw_start),
		.ready(ptw_ready),
`endif
		.va(pending_va),
		.access_type(pending_access_type),
		.priv_mode(pending_priv_mode),
		.satp(pending_satp),
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		.pbmte(pending_pbmte),
`endif
		.sum(pending_sum),
		.mxr(pending_mxr),
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
		.done(base_done),
		.fault(base_fault),
		.fault_detail(base_fault_detail),
		.pa(base_pa),
		.fault_cause(base_fault_cause),
		.fault_value(base_fault_value),
		.leaf_valid(base_leaf_valid),
		.leaf_pte(base_leaf_pte),
		.leaf_level(base_leaf_level),
		.mem_valid(base_mem_valid),
		.mem_addr(base_mem_addr),
		.mem_ready(ptw_mem_ready_to_ptw && base_mem_valid),
`else
		.done(ptw_done),
		.fault(ptw_fault),
		.fault_detail(ptw_fault_detail),
		.pa(ptw_pa),
		.fault_cause(ptw_fault_cause),
		.fault_value(ptw_fault_value),
		.leaf_valid(ptw_leaf_valid),
		.leaf_pte(ptw_leaf_pte),
		.leaf_level(ptw_leaf_level),
		.mem_valid(ptw_mem_valid_raw),
		.mem_addr(ptw_mem_addr),
		.mem_ready(ptw_mem_ready_to_ptw),
`endif
		.mem_rvalid(ptw_mem_rvalid_to_ptw),
		.mem_error(ptw_mem_error_to_ptw),
		.mem_rdata(ptw_mem_rdata_to_ptw),
		.perf_state_req(ptw_perf_state_req),
		.perf_state_wait_resp(ptw_perf_state_wait_resp),
		.perf_state_check(ptw_perf_state_check),
		.perf_state_done(ptw_perf_state_done)
	);

	always_ff @(posedge clk or negedge rst) begin
		if (!rst) begin
			ptw_pmp_fault_pending <= 1'b0;
		end else if (flush) begin
			ptw_pmp_fault_pending <= 1'b0;
		end else begin
			ptw_pmp_fault_pending <= 1'b0;

			if (ptw_pmp_deny_fire) begin
				ptw_pmp_fault_pending <= 1'b1;
			end
		end
	end

	always_ff @(posedge clk or negedge rst) begin
		if (!rst) begin
			perf_req_count <= '0;
			perf_bare_count <= '0;
			perf_unsupported_mode_count <= '0;
			perf_lookup_count <= '0;
			perf_hit_count <= '0;
			perf_hit_fault_count <= '0;
			perf_miss_count <= '0;
			perf_miss_cycle_count <= '0;
			perf_ptw_start_count <= '0;
			perf_ptw_done_count <= '0;
			perf_ptw_fault_count <= '0;
			perf_ptw_mem_req_count <= '0;
			perf_ptw_mem_resp_count <= '0;
			perf_leaf_l0_count <= '0;
			perf_leaf_l1_count <= '0;
			perf_leaf_l2_count <= '0;
			perf_refill_count <= '0;
			perf_superpage_refill_count <= '0;
			perf_flush_count <= '0;
			perf_ptw_req_wait_cycle <= '0;
			perf_ptw_rsp_wait_cycle <= '0;
			perf_ptw_check_cycle <= '0;
			perf_ptw_pmp_deny_count <= '0;
			perf_ptw_pmp_deny_cycle <= '0;
			perf_ptw_other_cycle <= '0;
			perf_fast_bare_count <= '0;
			perf_fast_unsupported_count <= '0;
			perf_fast_hit_count <= '0;
			perf_fast_hit_fault_count <= '0;
			perf_held_response_count <= '0;
		end else begin
			if (tlb_flush) begin
				perf_flush_count <=
					perf_flush_count +
					UInt64'(1);
			end

			if (state == Idle && req_valid && req_ready) begin
				perf_req_count <=
					perf_req_count +
					UInt64'(1);

				if (
					!use_gstage && (satp[63:60] == 4'd0 ||
					req_priv_mode == M)
				) begin
					perf_bare_count <=
						perf_bare_count +
						UInt64'(1);
				end else if (!use_gstage && satp[63:60] != 4'd8) begin
					perf_unsupported_mode_count <=
						perf_unsupported_mode_count +
						UInt64'(1);
				end else begin
					perf_lookup_count <=
						perf_lookup_count +
						UInt64'(1);

					if (tlb_hit || guest_tlb_hit) begin
						perf_hit_count <=
							perf_hit_count +
							UInt64'(1);

						if (tlb_fault) begin
							perf_hit_fault_count <=
								perf_hit_fault_count +
								UInt64'(1);
						end
					end else begin
						perf_miss_count <=
							perf_miss_count +
							UInt64'(1);
					end
				end
			end

			if (fast_rsp_valid && rsp_ready) begin
				if (fast_rsp_is_bare) begin
					perf_fast_bare_count <=
						perf_fast_bare_count +
						UInt64'(1);
				end else if (fast_rsp_is_unsupported) begin
					perf_fast_unsupported_count <=
						perf_fast_unsupported_count +
						UInt64'(1);
				end else begin
					perf_fast_hit_count <=
						perf_fast_hit_count +
						UInt64'(1);

					if (fast_rsp_fault) begin
						perf_fast_hit_fault_count <=
							perf_fast_hit_fault_count +
							UInt64'(1);
					end
				end
			end else if (fast_rsp_valid) begin
				perf_held_response_count <=
					perf_held_response_count +
					UInt64'(1);
			end

			if (state == PtwWait) begin
				perf_miss_cycle_count <=
					perf_miss_cycle_count +
					UInt64'(1);

				if (
					ptw_perf_state_req &&
					ptw_mem_valid_raw &&
					ptw_mem_pmp_allow &&
					!ptw_mem_ready
				) begin
					perf_ptw_req_wait_cycle <=
						perf_ptw_req_wait_cycle +
						UInt64'(1);
				end else if (ptw_perf_state_wait_resp) begin
					perf_ptw_rsp_wait_cycle <=
						perf_ptw_rsp_wait_cycle +
						UInt64'(1);
				end else if (ptw_perf_state_check) begin
					perf_ptw_check_cycle <=
						perf_ptw_check_cycle +
						UInt64'(1);
				end else if (
					ptw_perf_state_req &&
					ptw_mem_valid_raw &&
					!ptw_mem_pmp_allow
				) begin
					perf_ptw_pmp_deny_cycle <=
						perf_ptw_pmp_deny_cycle +
						UInt64'(1);
				end else if (!ptw_done) begin
					perf_ptw_other_cycle <=
						perf_ptw_other_cycle +
						UInt64'(1);
				end
			end

			if (ptw_start) begin
				perf_ptw_start_count <=
					perf_ptw_start_count +
					UInt64'(1);
			end

			if (ptw_done) begin
				perf_ptw_done_count <=
					perf_ptw_done_count +
					UInt64'(1);

				if (ptw_fault) begin
					perf_ptw_fault_count <=
						perf_ptw_fault_count +
						UInt64'(1);
				end else if (ptw_leaf_valid) begin
					unique case (ptw_leaf_level)
						2'd0: begin
							perf_leaf_l0_count <=
								perf_leaf_l0_count +
								UInt64'(1);
						end

						2'd1: begin
							perf_leaf_l1_count <=
								perf_leaf_l1_count +
								UInt64'(1);
						end

						2'd2: begin
							perf_leaf_l2_count <=
								perf_leaf_l2_count +
								UInt64'(1);
						end

						default: begin
						end
					endcase

					if (ptw_leaf_level != 2'd0) begin
						perf_superpage_refill_count <=
							perf_superpage_refill_count +
							UInt64'(1);
					end
				end
			end

			if (ptw_mem_valid && ptw_mem_ready) begin
				perf_ptw_mem_req_count <=
					perf_ptw_mem_req_count +
					UInt64'(1);
			end

			if (ptw_pmp_deny_fire) begin
				perf_ptw_pmp_deny_count <=
					perf_ptw_pmp_deny_count +
					UInt64'(1);
			end

			if (state == PtwWait && ptw_mem_rvalid) begin
				perf_ptw_mem_resp_count <=
					perf_ptw_mem_resp_count +
					UInt64'(1);
			end

			if (tlb_refill_valid) begin
				perf_refill_count <=
					perf_refill_count +
					UInt64'(1);
			end
		end
	end

`ifndef SYNTHESIS
	always_ff @(posedge clk) begin
		if (rst && !flush && !tlb_flush) begin
			if (
				state == Idle &&
				req_valid &&
				req_needs_ptw &&
				tlb_hit
			) begin
				assert (req_ready)
					else $error(
						"[TRANSLATION] TLB hit was blocked: ptw_ready=%b va=%h",
						ptw_ready,
						req_va
					);
			end
		end
	end
`endif

`ifndef SYNTHESIS
	final begin
		if ($test$plusargs("PERF_SUMMARY")) begin
			$display(
				"[PERF-%s] req=%0d bare=%0d unsupported=%0d lookup=%0d hit=%0d miss=%0d hit_fault=%0d hit_rate_x1000=%0d",
				PERF_NAME,
				perf_req_count,
				perf_bare_count,
				perf_unsupported_mode_count,
				perf_lookup_count,
				perf_hit_count,
				perf_miss_count,
				perf_hit_fault_count,
				(perf_lookup_count == 0) ?
					UInt64'(0) :
					(perf_hit_count * UInt64'(1000)) /
					perf_lookup_count
			);

			$display(
				"[PERF-%s] ptw start=%0d done=%0d fault=%0d miss_cycles=%0d mem_req=%0d mem_resp=%0d",
				PERF_NAME,
				perf_ptw_start_count,
				perf_ptw_done_count,
				perf_ptw_fault_count,
				perf_miss_cycle_count,
				perf_ptw_mem_req_count,
				perf_ptw_mem_resp_count
			);

			$display(
				"[PERF-%s] ptw_wait req=%0d rsp=%0d check=%0d pmp_deny=%0d pmp_deny_cycles=%0d other=%0d",
				PERF_NAME,
				perf_ptw_req_wait_cycle,
				perf_ptw_rsp_wait_cycle,
				perf_ptw_check_cycle,
				perf_ptw_pmp_deny_count,
				perf_ptw_pmp_deny_cycle,
				perf_ptw_other_cycle
			);

			$display(
				"[PERF-%s] leaf_l0_4k=%0d leaf_l1_2m=%0d leaf_l2_1g=%0d refill=%0d superpage_refill=%0d flush=%0d",
				PERF_NAME,
				perf_leaf_l0_count,
				perf_leaf_l1_count,
				perf_leaf_l2_count,
				perf_refill_count,
				perf_superpage_refill_count,
				perf_flush_count
			);

			$display(
				"[PERF-%s-FAST] bare=%0d unsupported=%0d hit=%0d hit_fault=%0d held=%0d",
				PERF_NAME,
				perf_fast_bare_count,
				perf_fast_unsupported_count,
				perf_fast_hit_count,
				perf_fast_hit_fault_count,
				perf_held_response_count
			);
		end
	end
`endif

	always_ff @(posedge clk or negedge rst) begin
		if (!rst) begin
			state <= Idle;
			pending_va <= '0;
			pending_priv_mode <= M;
			pending_access_type <= PMP_ACCESS_READ;
			pending_sum <= 1'b0;
			pending_mxr <= 1'b0;
			pending_satp <= '0;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
			pending_pbmte <= 1'b0;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			pending_gstage_pbmte <= 1'b0;
`endif
`endif
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			pending_hgatp <= '0;
			pending_gstage_mxr <= 1'b0;
			result_gpa_shift <= '0;
			result_fault_inst <= '0;
`endif
			ptw_started <= 1'b0;
			result_pa <= '0;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
			result_pbmt <= PBMT_PMA;
`endif
			result_fault <= 1'b0;
			result_fault_detail <= SV39_FAULT_NONE;
			result_fault_cause <= CsrCause'(0);
			result_fault_value <= '0;
			refill_pa <= '0;
			refill_leaf_pte <= '0;
			refill_leaf_level <= 2'd0;
			refill_leaf_valid <= 1'b0;
		end else if (flush) begin
			state <= Idle;
			pending_va <= '0;
			pending_priv_mode <= M;
			pending_access_type <= PMP_ACCESS_READ;
			pending_sum <= 1'b0;
			pending_mxr <= 1'b0;
			pending_satp <= '0;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
			pending_pbmte <= 1'b0;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			pending_gstage_pbmte <= 1'b0;
`endif
`endif
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			pending_hgatp <= '0;
			pending_gstage_mxr <= 1'b0;
			result_gpa_shift <= '0;
			result_fault_inst <= '0;
`endif
			ptw_started <= 1'b0;
			result_pa <= '0;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
			result_pbmt <= PBMT_PMA;
`endif
			result_fault <= 1'b0;
			result_fault_detail <= SV39_FAULT_NONE;
			result_fault_cause <= CsrCause'(0);
			result_fault_value <= '0;
			refill_pa <= '0;
			refill_leaf_pte <= '0;
			refill_leaf_level <= 2'd0;
			refill_leaf_valid <= 1'b0;
		end else begin
			unique case (state)
				Idle: begin
					if (req_valid && req_ready) begin
						pending_va <= req_va;
						pending_priv_mode <= req_priv_mode;
						pending_access_type <= req_access_type;
						pending_sum <= req_sum;
						pending_mxr <= req_mxr;
						pending_satp <= satp;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
						pending_pbmte <= pbmte;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
						pending_gstage_pbmte <= gstage_pbmte;
`endif
`endif
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
						pending_hgatp <= hgatp;
						pending_gstage_mxr <= gstage_mxr;
						result_gpa_shift <= '0;
						result_fault_inst <= '0;
`endif
						ptw_started <= 1'b0;
						result_fault_value <= req_va;
						refill_pa <= '0;
						refill_leaf_pte <= '0;
						refill_leaf_level <= 2'd0;
						refill_leaf_valid <= 1'b0;

						if (fast_rsp_valid) begin
							result_pa <= fast_rsp_pa;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
							result_pbmt <= fast_rsp_pbmt;
`endif
							result_fault <= fast_rsp_fault;
							result_fault_detail <=
								fast_rsp_fault_detail;
							result_fault_cause <=
								fast_rsp_fault_cause;

							state <=
								rsp_ready ?
									Idle :
									Response;
						end else begin
							result_pa <= '0;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
							result_pbmt <= PBMT_PMA;
`endif
							result_fault <= 1'b0;
							result_fault_detail <=
								SV39_FAULT_NONE;
							result_fault_cause <=
								CsrCause'(0);

							state <= PtwWait;
						end
					end
				end

				PtwWait: begin
					if (ptw_start) begin
						ptw_started <= 1'b1;
					end

					if (ptw_done) begin
						result_pa <= ptw_pa;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
						result_gpa_shift <= pending_gstage ? walk_gpa_shift : '0;
						result_fault_inst <= pending_gstage ? walk_fault_inst : '0;
`endif
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
						result_pbmt <= ptw_fault ? PBMT_PMA :
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
							pending_gstage ? nested_pbmt :
`endif
							Pbmt'(ptw_leaf_pte[62:61]);
`endif
						result_fault <= ptw_fault;
						result_fault_detail <=
							ptw_fault_detail;
						result_fault_cause <=
							ptw_fault_cause;
						result_fault_value <=
							ptw_fault_value;

						refill_pa <= ptw_pa;
						refill_leaf_pte <=
							ptw_leaf_pte;
						refill_leaf_level <=
							ptw_leaf_level;
						refill_leaf_valid <=
							ptw_leaf_valid &&
							!ptw_fault;

						state <=
							ptw_fault ?
								Response :
								Refill;
					end else if (
						ptw_started &&
						ptw_ready
					) begin
						/*
						 * flushなどによって、開始済みPTWが
						 * 完了通知なしでIdleへ戻った場合の回復。
						 */
						ptw_started <= 1'b0;
					end
				end

				Refill: begin
					state <= Response;
				end

				Response: begin
					if (rsp_ready) begin
						state <= Idle;
					end
				end

				default: begin
					state <= Idle;
				end
			endcase
		end
	end

endmodule : address_translation
