// Carry-chain PMP compares on timing-critical checkers (board profile); the
// result is identical either way (tools/test-pmp-prefix.sh checks both).
`ifndef SVCPU_PMP_CARRY_COMPARE
`define SVCPU_PMP_CARRY_COMPARE 0
`endif
import eei::*;
import corectrl::*;

module memunit (
	input logic clk,
	input logic rst,
	input logic valid,
	input logic is_new,
	input InstCtrl ctrl,
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
	input logic vector_ram_only,
`endif
	input PrivMode priv_mode,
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
	output logic pbmt_uncached,
`endif
	input logic sstatus_sum,
	input logic sstatus_mxr,
	input logic translation_flush,
	input UIntX pmpcfg0,
	input PmpRegion [7:0] pmp_regions,
	input Addr mmap_dbg_addr,
	input Addr addr,
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
	input logic dmem_quiescent,
	output logic cbo_invalidate,
`endif
	input UIntX rs2,
	output UIntX rdata,
	output Addr paddr,
	output logic stall,
	output ExceptionInfo expt,
	output logic [2:0] debug_state,
	output logic debug_is_new,
	output logic debug_req_wen,
	output logic debug_need_translate,
	output logic debug_translation_req_valid,
	output logic debug_translation_req_ready,
	output logic debug_translation_rsp_valid,
	output logic debug_translation_mem_valid,
	output logic debug_data_mem_rvalid,
	output logic debug_membus_valid,
	output logic debug_membus_ready,
	output logic debug_membus_rvalid,
	output logic debug_fast_load_req,
	output logic debug_fast_load_valid,
	output logic debug_fast_store_req,
	output logic debug_fast_store_valid,
	core_data_if.master membus
	);

	`ifdef SVCPU_EXPERIMENTAL_CMO
	typedef enum logic[3:0] {
`else
	typedef enum logic[2:0] {
`endif
		Init,
		TranslateWait,
		AccessWaitReady,
		AccessWaitValid,
		SplitAccessWaitReady,
		SplitAccessWaitValid,
		DiscardWaitValid,
		Fault
`ifdef SVCPU_EXPERIMENTAL_CMO
		, CboZero, CboDone
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
		, CboMaintain
`endif
`endif
	} State;

	typedef enum logic[1:0] {
		MemOwnerNone,
		MemOwnerTranslation,
		MemOwnerData
	} MemOwner;

	State state;
	MemOwner mem_owner;

	logic req_wen;
`ifdef SVCPU_EXPERIMENTAL_CMO
	CboOp req_cbo_op;
	localparam int CBO_BEAT_BITS = $clog2(CACHE_BLOCK_BYTES/8);
	localparam Addr CBO_BLOCK_MASK = ~(Addr'(CACHE_BLOCK_BYTES) - Addr'(1));
	logic [CBO_BEAT_BITS-1:0] cbo_beat;
	Addr cbo_pa;
	// Treat the aligned block as one PMP access before emitting any writes.
	CboOp cbo_op;
	assign cbo_op = state == TranslateWait ? req_cbo_op : inst_cbo(ctrl);
	wire cbo_access = cbo_op != CBO_NONE;
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
	wire cbo_maint = cbo_access && cbo_op != CBO_ZERO;
	wire cbo_ram_line = mmap_decode(cbo_pa, mmap_dbg_addr) == MMAP_RAM &&
		mmap_decode(cbo_pa + ~CBO_BLOCK_MASK, mmap_dbg_addr) == MMAP_RAM;
	assign cbo_invalidate = valid && state == CboMaintain && dmem_quiescent &&
		req_cbo_op != CBO_CLEAN && cbo_ram_line;
`endif
`else
	CboOp req_cbo_op;
	assign req_cbo_op = CBO_NONE;
`endif
	Addr req_vaddr;
	Addr req_paddr;
	Addr split_pa, translation_va;
`ifdef SVCPU_EXPERIMENTAL_ZICCLSM
	logic req_crosses_page, translate_second;
	Addr req_second_pa;
	Addr second_va;
	assign second_va = {req_vaddr[XLEN-1:12], 12'b0} + Addr'(4096);
	assign translation_va = translate_second ? second_va : req_vaddr;
	assign split_pa = req_crosses_page ? req_second_pa :
		({req_paddr[XLEN-1:3], 3'b000} + Addr'(8));
`else
	wire req_crosses_page = 1'b0;
	assign translation_va = req_vaddr;
	assign split_pa = {req_paddr[XLEN-1:3], 3'b000} + Addr'(8);
`endif
	UIntX req_rs2;
	logic [MEMBUS_DATA_WIDTH-1:0] req_wdata;
	logic [(MEMBUS_DATA_WIDTH/8)-1:0] req_wmask;
	logic req_is_amo;
	AMOOp req_amoop;
		logic req_aq;
		logic req_rl;
		logic [2:0] req_funct3;
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
		logic req_hlvx;
		wire data_hlvx = state == TranslateWait ? req_hlvx : ctrl.hyper_mem == HMEM_EXEC_LOAD;
`endif
		logic [2:0] req_offset;
		logic [3:0] req_size;
		logic req_crosses_word;
		logic [MEMBUS_DATA_WIDTH-1:0] req_first_rdata;
		UIntX load_result;

		Sv39Fault fault_detail;
		CsrCause fault_cause;
		Addr fault_value;

		logic satp_sv39;
		logic need_translate;
		logic translation_req_valid;
	logic translation_req_ready;
	logic translation_rsp_valid;
	logic translation_rsp_ready;
	logic translation_fault;
	Sv39Fault translation_fault_detail;
	CsrCause translation_fault_cause;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
	Addr translation_gpa_shift, fault_gpa_shift;
	UIntX translation_fault_inst, fault_inst;
`endif
	Addr translation_pa;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	Pbmt translation_pbmt, req_pbmt, translation_mem_pbmt, bus_pbmt;
	wire translated_uncached = translation_pbmt != PBMT_PMA;
	wire saved_uncached = req_pbmt != PBMT_PMA;
`ifdef SVCPU_EXPERIMENTAL_ZICCLSM
	Pbmt req_second_pbmt;
	wire Pbmt split_pbmt = req_crosses_page ? req_second_pbmt : req_pbmt;
`else
	wire Pbmt split_pbmt = req_pbmt;
`endif
	wire translated_io = translation_pbmt == PBMT_IO;
	// The PTW has its own attributes, independent of the explicit access.
	assign bus_pbmt = translation_mem_valid ? translation_mem_pbmt :
		(state == TranslateWait && translation_rsp_valid && !translation_fault &&
		 req_cbo_op == CBO_NONE) ? translation_pbmt :
		state == SplitAccessWaitReady ? split_pbmt :
		(state == AccessWaitReady
`ifdef SVCPU_EXPERIMENTAL_CMO
		 || state == CboZero
`endif
		) ? req_pbmt : PBMT_PMA;
	assign pbmt_uncached = bus_pbmt != PBMT_PMA;
`ifndef SYNTHESIS
	always_ff @(posedge clk)
		if (rst && valid && membus.valid && membus.ready && pbmt_uncached &&
		    $test$plusargs("TRACE_SVPBMT"))
			$display("[SVPBMT-D] type=%0d beat=%h write=%0d ptw=%0d",
				bus_pbmt, membus.addr, membus.wen, translation_mem_valid);
`endif
`else
	wire translated_uncached = 1'b0, saved_uncached = 1'b0, translated_io = 1'b0;
`endif
	wire translated_bad_alignment = access_misaligned(req_funct3, req_vaddr) &&
		(!is_normal_memory(translation_pa) || translated_io);
	Addr translation_fault_value;
	logic translation_mem_valid;
	Addr translation_mem_addr;
		logic translation_mem_rvalid;
		logic data_mem_rvalid;
		PmpAccessType translation_access_type;
		logic translation_mem_fire;
		logic translated_access_can_issue;
		logic translated_fast_load_candidate;
		logic access_fast_load_candidate;
		logic translated_fast_load_complete;
		logic access_fast_load_complete;
		logic translated_store_complete;
		logic access_store_complete;
		logic translated_access_complete;
		logic access_ready_complete;
		logic data_store_complete;
		logic data_fast_load_complete;
		logic translated_data_mem_fire;
		logic first_data_mem_fire;
		logic split_data_mem_fire;
		logic data_read_mem_fire;
		logic response_will_be_outstanding;
		Addr data_pmp_addr;
		UIntX data_pmp_size;
		PmpAccessType data_pmp_access_type;
		logic data_pmp_allow;
		logic data_pma_allow;
		logic data_pma_mapped;
		logic data_pma_split_fault;
		logic data_crosses_word;
		Addr data_next_beat;
		Addr data_fault_va;
		UInt64 perf_mem_translation_wait_cycle;
		UInt64 perf_mem_access_ready_wait_cycle;
		UInt64 perf_mem_response_wait_cycle;
		UInt64 perf_mem_split_ready_wait_cycle;
		UInt64 perf_mem_split_response_wait_cycle;
		UInt64 perf_mem_discard_wait_cycle;
		UInt64 perf_mem_fault_cycle;
		UInt64 perf_mem_translation_req_ready_wait_cycle;
		UInt64 perf_mem_translation_rsp_wait_cycle;
		UInt64 perf_mem_translation_ptw_req_wait_cycle;
		UInt64 perf_mem_translation_ptw_rsp_wait_cycle;
		UInt64 perf_mem_translation_done_count;
		UInt64 perf_mem_translation_fault_count;
		UInt64 perf_mem_access_ready_load_cycle;
		UInt64 perf_mem_access_ready_store_cycle;
		UInt64 perf_mem_access_ready_amo_cycle;
		UInt64 perf_mem_access_ready_split_cycle;
		UInt64 perf_mem_access_ready_bus_wait_cycle;
		UInt64 perf_mem_response_load_cycle;
		UInt64 perf_mem_response_amo_cycle;
		UInt64 perf_mem_response_split_first_cycle;
		UInt64 perf_mem_response_bus_wait_cycle;
		UInt64 perf_mem_response_load_done_count;
		UInt64 perf_mem_response_amo_done_count;
		UInt64 perf_mem_response_split_first_done_count;
		UInt64 perf_mem_fast_load_hit_count;
		UInt64 perf_mem_fast_store_hit_count;
		UInt64 perf_mem_split_ready_load_cycle;
		UInt64 perf_mem_split_ready_store_cycle;
		UInt64 perf_mem_split_ready_bus_wait_cycle;
		UInt64 perf_mem_split_response_load_cycle;
		UInt64 perf_mem_split_response_bus_wait_cycle;
		UInt64 perf_mem_split_response_done_count;

		// end of the normal (cacheable) RAM range: eei capacity profile (legacy 16 MiB)
		localparam Addr MMAP_RAM_END = MMAP_RAM_NORMAL_END;

	function automatic logic [3:0] access_size_bytes(input logic [1:0] funct3_lo);
		unique case (funct3_lo)
			2'b00: access_size_bytes = 4'd1;
			2'b01: access_size_bytes = 4'd2;
			2'b10: access_size_bytes = 4'd4;
			2'b11: access_size_bytes = 4'd8;
			default: access_size_bytes = 4'd1;
		endcase
	endfunction

		function automatic logic [7:0] byte_mask(input logic [3:0] bytes);
			unique case (bytes)
				4'd0: byte_mask = 8'h00;
				4'd1: byte_mask = 8'h01;
				4'd2: byte_mask = 8'h03;
			4'd3: byte_mask = 8'h07;
			4'd4: byte_mask = 8'h0f;
			4'd5: byte_mask = 8'h1f;
				4'd6: byte_mask = 8'h3f;
				4'd7: byte_mask = 8'h7f;
				default: byte_mask = 8'hff;
			endcase
		endfunction

		function automatic logic access_misaligned(
			input logic [2:0] funct3,
			input Addr access_addr
		);
			unique case (funct3[1:0])
				2'b00: access_misaligned = 1'b0;
				2'b01: access_misaligned = access_addr[0] != 1'b0;
				2'b10: access_misaligned = access_addr[1:0] != 2'b00;
				2'b11: access_misaligned = access_addr[2:0] != 3'b000;
				default: access_misaligned = 1'b0;
			endcase
		endfunction

		function automatic logic amo_misaligned(
			input logic [2:0] funct3,
			input Addr access_addr
		);
			unique case (funct3)
				3'b010: amo_misaligned = access_addr[1:0] != 2'b00;
				3'b011: amo_misaligned = access_addr[2:0] != 3'b000;
				default: amo_misaligned = 1'b1;
			endcase
		endfunction

		function automatic logic amo_needs_write_permission(input AMOOp amoop);
			return amoop != LR;
		endfunction

		function automatic logic mem_access_needs_write_permission(
			input logic access_wen,
			input logic access_is_amo,
			input AMOOp access_amoop
		);
			return access_wen &&
				(!access_is_amo || amo_needs_write_permission(access_amoop));
		endfunction

		function automatic logic is_normal_memory(input Addr paddr);
			return (paddr >= MMAP_RAM_BEGIN && paddr < MMAP_RAM_END) ||
				(paddr >= MMAP_ROM_BEGIN && paddr <= MMAP_ROM_END);
		endfunction

		function automatic logic is_ram_memory(input Addr paddr);
			return paddr >= MMAP_RAM_BEGIN && paddr < MMAP_RAM_END;
		endfunction

		function automatic UIntX extract_load_data(
			input logic [127:0] data,
			input logic [2:0] offset,
			input logic [2:0] funct3
		);
		logic [127:0] shifted;
		shifted = data >> {offset, 3'b000};
		unique case (funct3[1:0])
			2'b00: extract_load_data = {{(XLEN-8){~funct3[2] & shifted[7]}}, shifted[7:0]};
			2'b01: extract_load_data = {{(XLEN-16){~funct3[2] & shifted[15]}}, shifted[15:0]};
			2'b10: extract_load_data = {{(XLEN-32){~funct3[2] & shifted[31]}}, shifted[31:0]};
			2'b11: extract_load_data = shifted[63:0];
			default: extract_load_data = '0;
		endcase
	endfunction

	function automatic logic [MEMBUS_DATA_WIDTH-1:0] split_store_second_wdata(
		input UIntX data,
		input logic [2:0] offset
	);
		logic [5:0] shift_bits;
		shift_bits = (6'd8 - {3'b000, offset}) << 3;
		split_store_second_wdata = data >> shift_bits;
		endfunction

		// Physical address corresponding to the architectural data access.
		// A translated fast-load can complete in the same cycle as the translation
		// response, before req_paddr is updated at the clock edge.  Expose the
		// just-produced PA for retire/lockstep metadata in that case.
		assign paddr =
			translated_access_complete ?
				translation_pa : req_paddr;

		logic req_needs_write_permission;
		logic current_needs_write_permission;
		assign req_needs_write_permission =
			mem_access_needs_write_permission(req_wen, req_is_amo, req_amoop);
		assign current_needs_write_permission =
			mem_access_needs_write_permission(
				inst_is_store(ctrl) || inst_cbo(ctrl) == CBO_ZERO,
				ctrl.is_amo,
				AMOOp'(ctrl.funct7[6:2]));

		assign satp_sv39 = satp[63:60] == 4'd8;
		assign need_translate = (satp_sv39
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			|| hgatp[63:60] == 4'd8
`endif
			) && (priv_mode != M);
		assign translation_req_valid = valid && state == TranslateWait;
		assign translation_rsp_ready = valid && state == TranslateWait;
		assign translation_access_type =
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
			req_hlvx ? PMP_ACCESS_EXEC_READ :
`endif
			req_needs_write_permission ? PMP_ACCESS_WRITE : PMP_ACCESS_READ;
		assign translation_mem_rvalid = membus.rvalid && mem_owner == MemOwnerTranslation;
		assign data_mem_rvalid = membus.rvalid && mem_owner == MemOwnerData;
		assign translation_mem_fire = valid && translation_mem_valid && membus.ready;
		assign translated_access_can_issue =
			valid &&
			state == TranslateWait &&
			translation_rsp_valid &&
			!translation_fault && req_cbo_op == CBO_NONE && !req_crosses_page &&
			!translated_bad_alignment &&
			data_pmp_allow && data_pma_allow;
		assign translated_fast_load_candidate =
			translated_access_can_issue && !translated_uncached &&
			!req_wen &&
			!req_is_amo &&
			!req_crosses_word;
		assign access_fast_load_candidate =
			valid &&
			state == AccessWaitReady && !saved_uncached &&
			!req_wen &&
			!req_is_amo &&
			!req_crosses_word;
		assign translated_fast_load_complete =
			translated_fast_load_candidate &&
			membus.fast_load_valid;
		assign access_fast_load_complete =
			access_fast_load_candidate &&
			membus.fast_load_valid;
		assign translated_store_complete =
			translated_access_can_issue &&
			req_wen &&
			!req_is_amo &&
			!req_crosses_word &&
			is_ram_memory(translation_pa) && !translated_uncached &&
			membus.fast_store_valid;
		assign access_store_complete =
			valid &&
			state == AccessWaitReady &&
			req_wen &&
			!req_is_amo &&
			!req_crosses_word &&
			is_ram_memory(req_paddr) && !saved_uncached &&
			membus.fast_store_valid;
		assign translated_access_complete =
			translated_fast_load_complete ||
			translated_store_complete;
		assign access_ready_complete =
			access_fast_load_complete ||
			access_store_complete;
		assign data_store_complete =
			translated_store_complete ||
			access_store_complete;
		assign data_fast_load_complete =
			translated_fast_load_complete ||
			access_fast_load_complete;
		assign translated_data_mem_fire =
			translated_access_can_issue &&
			!translated_fast_load_complete &&
			membus.ready;
		assign first_data_mem_fire =
			valid &&
			state == AccessWaitReady &&
			!access_fast_load_complete &&
			membus.ready;
		assign split_data_mem_fire = valid && state == SplitAccessWaitReady && membus.ready;
		assign data_read_mem_fire =
			(translated_data_mem_fire && (!req_wen || req_is_amo)) ||
			(first_data_mem_fire && (!req_wen || req_is_amo)) ||
			(split_data_mem_fire && !req_wen);
		assign response_will_be_outstanding =
			(mem_owner != MemOwnerNone && !membus.rvalid) ||
			translation_mem_fire ||
			data_read_mem_fire;
		assign membus.fast_load_req =
			!translation_mem_valid &&
			(translated_fast_load_candidate || access_fast_load_candidate);
		assign membus.fast_load_addr =
			translated_fast_load_candidate ? translation_pa : req_paddr;
		assign membus.fast_load_funct3 = req_funct3;
		assign membus.fast_store_req =
			!translation_mem_valid &&
			((translated_access_can_issue &&
			  req_wen &&
			  !req_is_amo &&
			  !req_crosses_word &&
			  is_ram_memory(translation_pa) && !translated_uncached) ||
			 (valid &&
			  state == AccessWaitReady &&
			  req_wen &&
			  !req_is_amo &&
			  !req_crosses_word &&
			  is_ram_memory(req_paddr) && !saved_uncached));
		assign membus.fast_store_addr =
			(translated_access_can_issue && state == TranslateWait) ?
				translation_pa : req_paddr;
		assign debug_state = 3'(state);
		assign debug_is_new = is_new;
		assign debug_req_wen = req_wen;
		assign debug_need_translate = need_translate;
		assign debug_translation_req_valid = translation_req_valid;
		assign debug_translation_req_ready = translation_req_ready;
		assign debug_translation_rsp_valid = translation_rsp_valid;
		assign debug_translation_mem_valid = translation_mem_valid;
		assign debug_data_mem_rvalid = data_mem_rvalid;
		assign debug_membus_valid = membus.valid;
		assign debug_membus_ready = membus.ready;
		assign debug_membus_rvalid = membus.rvalid;
		assign debug_fast_load_req = membus.fast_load_req;
		assign debug_fast_load_valid = membus.fast_load_valid;
		assign debug_fast_store_req = membus.fast_store_req;
		assign debug_fast_store_valid = membus.fast_store_valid;
		Addr access_pa;
		assign access_pa =
			(state == TranslateWait && translation_rsp_valid && !translation_fault) ? translation_pa : addr;
		assign data_pmp_addr =
`ifdef SVCPU_EXPERIMENTAL_CMO
			cbo_access ? (access_pa & CBO_BLOCK_MASK) :
`endif
			access_pa;
		assign data_pmp_size =
`ifdef SVCPU_EXPERIMENTAL_CMO
			cbo_access ? UIntX'(CACHE_BLOCK_BYTES) :
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICCLSM
			(state == TranslateWait && req_crosses_page) ?
				(translate_second ? UIntX'(req_size) - (UIntX'(8) - UIntX'(req_offset)) :
					UIntX'(8) - UIntX'(req_offset)) :
`endif
			(state == TranslateWait) ? UIntX'(req_size) : UIntX'(access_size_bytes(ctrl.funct3[1:0]));
		assign data_pmp_access_type =
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
			data_hlvx ? PMP_ACCESS_EXEC_READ :
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
			cbo_maint ? PMP_ACCESS_READ_OR_WRITE :
`endif
			((state == TranslateWait) ? req_needs_write_permission : current_needs_write_permission) ?
				PMP_ACCESS_WRITE : PMP_ACCESS_READ;


	// Match the interconnect's routing decode, including the debug window.
	// Only RAM/ROM accesses can be split. Check the next beat before allowing
	// any side effects. Legacy RAM remains mapped beyond its cacheable window.
	assign data_crosses_word = state == TranslateWait ? (req_crosses_word && !req_crosses_page) :
		!ctrl.is_amo && ({1'b0, addr[2:0]} + access_size_bytes(ctrl.funct3[1:0]) > 4'd8);
	assign data_next_beat = {data_pmp_addr[XLEN-1:3], 3'b000} + Addr'(8);
	assign data_pma_mapped = mmap_decode(data_pmp_addr, mmap_dbg_addr) != MMAP_UNKNOWN;
	assign data_pma_split_fault = data_pma_mapped && data_crosses_word &&
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
		(vector_ram_only ? (mmap_decode(data_next_beat, mmap_dbg_addr) != MMAP_RAM ||
			data_next_beat >= MMAP_RAM_LIMIT) :
			!(mmap_is_ram(data_next_beat) || mmap_is_rom(data_next_beat)));
`else
		!(mmap_is_ram(data_next_beat) || mmap_is_rom(data_next_beat));
`endif
	assign data_pma_allow =
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
		data_hlvx ? ((mmap_is_ram(data_pmp_addr) || mmap_is_rom(data_pmp_addr)) &&
			!data_pma_split_fault) :
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
		vector_ram_only ? (mmap_decode(data_pmp_addr, mmap_dbg_addr) == MMAP_RAM &&
			data_pmp_addr < MMAP_RAM_LIMIT && !data_pma_split_fault &&
			!(state == TranslateWait && translated_io)) :
`endif
`ifdef SVCPU_EXPERIMENTAL_CMO
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
		cbo_maint ? mmap_decode(access_pa, mmap_dbg_addr) != MMAP_UNKNOWN :
`endif
		cbo_access ? (mmap_decode(data_pmp_addr, mmap_dbg_addr) == MMAP_RAM &&
			mmap_decode(data_pmp_addr + ~CBO_BLOCK_MASK, mmap_dbg_addr) == MMAP_RAM &&
			data_pmp_addr < MMAP_RAM_LIMIT &&
			!(state == TranslateWait && translated_io) &&
			(mmap_dbg_addr & CBO_BLOCK_MASK) != data_pmp_addr) :
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICCLSM
		(state == TranslateWait && req_crosses_page) ?
			(mmap_decode(data_pmp_addr, mmap_dbg_addr) == MMAP_RAM && !translated_io) :
`endif
		(data_pma_mapped && !data_pma_split_fault);
	assign data_fault_va = state == TranslateWait ? translation_va : addr;

	pmp_checker #(
		.CARRY_COMPARE(`SVCPU_PMP_CARRY_COMPARE)
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
		, .CBO_MANAGEMENT(1'b1)
`endif
	) data_pmp_checker (
		.priv_mode(priv_mode),
		.access_start(data_pmp_addr),
		.access_size(data_pmp_size),
		.access_type(data_pmp_access_type),
		.pmpcfg0(pmpcfg0),
		.pmp_regions(pmp_regions),
		.allow(data_pmp_allow)
	);

	data_translation translation (
		.clk(clk),
		.rst(rst),
		.flush(!valid),
		.tlb_flush(translation_flush),
		.req_valid(translation_req_valid),
		.req_ready(translation_req_ready),
		.req_va(translation_va),
		.req_priv_mode(priv_mode),
		.req_access_type(translation_access_type),
		.req_sum(sstatus_sum),
		.req_mxr(sstatus_mxr),
		.satp(satp),
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
		.hgatp(hgatp),
		.gstage_mxr(gstage_mxr),
`endif
		.pmpcfg0(pmpcfg0),
		.pmp_regions(pmp_regions),
		.rsp_valid(translation_rsp_valid),
		.rsp_ready(translation_rsp_ready),
		.rsp_pa(translation_pa),
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		.pbmte(pbmte),
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
		.gstage_pbmte(gstage_pbmte),
`endif
		.rsp_pbmt(translation_pbmt),
`endif
		.rsp_fault(translation_fault),
		.rsp_fault_detail(translation_fault_detail),
		.rsp_fault_cause(translation_fault_cause),
		.rsp_fault_value(translation_fault_value),
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
		.rsp_fault_gpa_shift(translation_gpa_shift),
		.rsp_fault_inst(translation_fault_inst),
`endif
		.ptw_mem_valid(translation_mem_valid),
		.ptw_mem_addr(translation_mem_addr),
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		.ptw_mem_pbmt(translation_mem_pbmt),
`endif
		.ptw_mem_ready(membus.ready),
		.ptw_mem_rvalid(translation_mem_rvalid),
		.ptw_mem_error(1'b0),
		.ptw_mem_rdata(membus.rdata)
	);

		always_comb begin
			membus.valid  = 1'b0;
			membus.addr   = '0;
			membus.wen    = 1'b0;
			membus.wdata  = '0;
		membus.wmask  = '0;
		membus.is_amo = 1'b0;
		membus.amoop  = AMOOp'(0);
			membus.aq     = 1'b0;
			membus.rl     = 1'b0;
			membus.funct3 = 3'b011;

			if (valid && translation_mem_valid) begin
				membus.valid = 1'b1;
				membus.addr = translation_mem_addr;
`ifdef SVCPU_EXPERIMENTAL_CMO
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
			end else if (valid && state == CboMaintain) begin
				// The sideband operates only on the local cache. Do not issue
				// a regular read or write (especially for an MMIO address).
				membus.addr = cbo_pa;
`endif
			end else if (valid && state == CboZero) begin
				membus.valid = 1'b1;
				membus.addr = cbo_pa | Addr'({cbo_beat, 3'b0});
				membus.wen = 1'b1;
				membus.wmask = '1;
`endif
			end else if (translated_fast_load_candidate) begin
				if (!translated_fast_load_complete) begin
					membus.valid  = 1'b1;
					membus.addr   = translation_pa;
					membus.wen    = req_wen;
					membus.wdata  = req_wdata;
					membus.wmask  = req_wmask;
					membus.is_amo = req_is_amo;
					membus.amoop  = req_amoop;
					membus.aq     = req_aq;
					membus.rl     = req_rl;
					membus.funct3 = req_funct3;
				end
			end else if (translated_access_can_issue) begin
				if (!translated_fast_load_complete) begin
					membus.valid  = 1'b1;
					membus.addr   = translation_pa;
					membus.wen    = req_wen;
					membus.wdata  = req_wdata;
					membus.wmask  = req_wmask;
					membus.is_amo = req_is_amo;
					membus.amoop  = req_amoop;
					membus.aq     = req_aq;
					membus.rl     = req_rl;
					membus.funct3 = req_funct3;
				end
			end else if (access_fast_load_candidate) begin
				if (!access_fast_load_complete) begin
					membus.valid  = 1'b1;
					membus.addr   = req_paddr;
					membus.wen    = req_wen;
					membus.wdata  = req_wdata;
					membus.wmask  = req_wmask;
					membus.is_amo = req_is_amo;
					membus.amoop  = req_amoop;
					membus.aq     = req_aq;
					membus.rl     = req_rl;
					membus.funct3 = req_funct3;
				end
			end else if (valid && state == AccessWaitReady) begin
				if (!access_fast_load_complete) begin
					membus.valid  = 1'b1;
					membus.addr   = req_paddr;
					membus.wen    = req_wen;
					membus.wdata  = req_wdata;
					membus.wmask  = req_wmask;
					membus.is_amo = req_is_amo;
					membus.amoop  = req_amoop;
					membus.aq     = req_aq;
					membus.rl     = req_rl;
					membus.funct3 = req_funct3;
				end
			end else if (valid && state == SplitAccessWaitReady) begin
				membus.valid  = 1'b1;
				membus.addr   = split_pa;
			membus.wen    = req_wen;
			membus.wdata  = req_wen ? split_store_second_wdata(req_rs2, req_offset) : '0;
			membus.wmask  = req_wen ? byte_mask(req_size - (4'd8 - {1'b0, req_offset})) : '0;
			membus.is_amo = 1'b0;
			membus.amoop  = AMOOp'(0);
			membus.aq     = 1'b0;
			membus.rl     = 1'b0;
			membus.funct3 = req_funct3;
		end

		if (data_fast_load_complete) begin
			rdata = extract_load_data({64'b0, membus.fast_load_data}, req_offset, req_funct3);
		end else if (req_is_amo && req_amoop == SC) begin
			rdata = membus.rdata;
		end else if (req_crosses_word && state == SplitAccessWaitValid && data_mem_rvalid) begin
			rdata = extract_load_data({membus.rdata, req_first_rdata}, req_offset, req_funct3);
		end else if (req_crosses_word) begin
			rdata = load_result;
		end else begin
			rdata = extract_load_data({64'b0, membus.rdata}, req_offset, req_funct3);
		end

		case (state)
			Init:            stall = valid & (is_new && (inst_is_memop(ctrl) || inst_cbo(ctrl) != CBO_NONE));
			TranslateWait:   stall = valid & ~translated_access_complete;
			AccessWaitReady: stall = valid & ~access_ready_complete;
			AccessWaitValid: stall = valid & (~data_mem_rvalid || req_crosses_word);
			SplitAccessWaitReady: stall = valid;
			SplitAccessWaitValid: stall = valid & ~data_mem_rvalid;
			DiscardWaitValid: stall = valid;
`ifdef SVCPU_EXPERIMENTAL_CMO
			CboZero:         stall = valid;
			CboDone:         stall = 1'b0;
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
			CboMaintain:     stall = valid;
`endif
`endif
			Fault:           stall = 1'b0;
			default:         stall = 1'b0;
		endcase
	end

	always_comb begin
		expt = '0;
		if (state == Fault) begin
			expt.valid = 1'b1;
			expt.cause = fault_cause;
			expt.value = fault_value;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			expt.gpa_shift = fault_gpa_shift;
			expt.fault_inst = fault_inst;
`endif
`ifndef SYNTHESIS
			if ($test$plusargs("TRACE_SV39")) begin
				$display("[SV39] FAULT cause=%0d detail=%0d value=%h",
					fault_cause, fault_detail, fault_value);
			end
`endif
		end
	end

	always_ff @(posedge clk or negedge rst) begin
		if (!rst) begin
			state <= Init;
`ifdef SVCPU_EXPERIMENTAL_CMO
			req_cbo_op <= CBO_NONE;
			cbo_pa <= '0;
			cbo_beat <= '0;
`endif
			mem_owner <= MemOwnerNone;
			req_wen <= 1'b0;
			req_vaddr <= '0;
			req_paddr <= '0;
`ifdef SVCPU_EXPERIMENTAL_ZICCLSM
			req_crosses_page <= 1'b0;
			translate_second <= 1'b0;
			req_second_pa <= '0;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
			req_second_pbmt <= PBMT_PMA;
`endif
`endif
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
			req_pbmt <= PBMT_PMA;
`endif
			req_rs2 <= '0;
			req_wdata <= '0;
			req_wmask <= '0;
			req_is_amo <= 1'b0;
				req_amoop <= AMOOp'(0);
				req_aq <= 1'b0;
				req_rl <= 1'b0;
				req_funct3 <= '0;
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
				req_hlvx <= 1'b0;
`endif
				req_offset <= '0;
				req_size <= '0;
				req_crosses_word <= 1'b0;
				req_first_rdata <= '0;
				load_result <= '0;
			fault_detail <= SV39_FAULT_NONE;
			fault_cause <= CsrCause'(0);
			fault_value <= '0;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
			fault_gpa_shift <= '0;
			fault_inst <= '0;
`endif
			perf_mem_translation_wait_cycle <= '0;
			perf_mem_access_ready_wait_cycle <= '0;
			perf_mem_response_wait_cycle <= '0;
			perf_mem_split_ready_wait_cycle <= '0;
			perf_mem_split_response_wait_cycle <= '0;
			perf_mem_discard_wait_cycle <= '0;
			perf_mem_fault_cycle <= '0;
			perf_mem_translation_req_ready_wait_cycle <= '0;
			perf_mem_translation_rsp_wait_cycle <= '0;
			perf_mem_translation_ptw_req_wait_cycle <= '0;
			perf_mem_translation_ptw_rsp_wait_cycle <= '0;
			perf_mem_translation_done_count <= '0;
			perf_mem_translation_fault_count <= '0;
			perf_mem_access_ready_load_cycle <= '0;
			perf_mem_access_ready_store_cycle <= '0;
			perf_mem_access_ready_amo_cycle <= '0;
			perf_mem_access_ready_split_cycle <= '0;
			perf_mem_access_ready_bus_wait_cycle <= '0;
			perf_mem_response_load_cycle <= '0;
			perf_mem_response_amo_cycle <= '0;
			perf_mem_response_split_first_cycle <= '0;
			perf_mem_response_bus_wait_cycle <= '0;
			perf_mem_response_load_done_count <= '0;
			perf_mem_response_amo_done_count <= '0;
			perf_mem_response_split_first_done_count <= '0;
			perf_mem_fast_load_hit_count <= '0;
			perf_mem_fast_store_hit_count <= '0;
			perf_mem_split_ready_load_cycle <= '0;
			perf_mem_split_ready_store_cycle <= '0;
			perf_mem_split_ready_bus_wait_cycle <= '0;
			perf_mem_split_response_load_cycle <= '0;
			perf_mem_split_response_bus_wait_cycle <= '0;
			perf_mem_split_response_done_count <= '0;
		end else begin
			if (valid) begin
				if (data_fast_load_complete) begin
					perf_mem_fast_load_hit_count <= perf_mem_fast_load_hit_count + UInt64'(1);
				end
				if (data_store_complete) begin
					perf_mem_fast_store_hit_count <= perf_mem_fast_store_hit_count + UInt64'(1);
				end
				unique case (state)
					TranslateWait: begin
						perf_mem_translation_wait_cycle <= perf_mem_translation_wait_cycle + UInt64'(1);
						if (!translation_req_ready) begin
							perf_mem_translation_req_ready_wait_cycle <= perf_mem_translation_req_ready_wait_cycle + UInt64'(1);
						end
						if (!translation_rsp_valid) begin
							perf_mem_translation_rsp_wait_cycle <= perf_mem_translation_rsp_wait_cycle + UInt64'(1);
						end else if (translation_fault) begin
							perf_mem_translation_fault_count <= perf_mem_translation_fault_count + UInt64'(1);
						end else begin
							perf_mem_translation_done_count <= perf_mem_translation_done_count + UInt64'(1);
						end
					end
					AccessWaitReady: begin
						perf_mem_access_ready_wait_cycle <= perf_mem_access_ready_wait_cycle + UInt64'(1);
						if (req_is_amo) begin
							perf_mem_access_ready_amo_cycle <= perf_mem_access_ready_amo_cycle + UInt64'(1);
						end else if (req_wen) begin
							perf_mem_access_ready_store_cycle <= perf_mem_access_ready_store_cycle + UInt64'(1);
						end else begin
							perf_mem_access_ready_load_cycle <= perf_mem_access_ready_load_cycle + UInt64'(1);
						end
						if (req_crosses_word) begin
							perf_mem_access_ready_split_cycle <= perf_mem_access_ready_split_cycle + UInt64'(1);
						end
						if (!membus.ready) begin
							perf_mem_access_ready_bus_wait_cycle <= perf_mem_access_ready_bus_wait_cycle + UInt64'(1);
						end
					end
					AccessWaitValid: begin
						perf_mem_response_wait_cycle <= perf_mem_response_wait_cycle + UInt64'(1);
						if (req_crosses_word) begin
							perf_mem_response_split_first_cycle <= perf_mem_response_split_first_cycle + UInt64'(1);
						end else if (req_is_amo) begin
							perf_mem_response_amo_cycle <= perf_mem_response_amo_cycle + UInt64'(1);
						end else begin
							perf_mem_response_load_cycle <= perf_mem_response_load_cycle + UInt64'(1);
						end
						if (!data_mem_rvalid) begin
							perf_mem_response_bus_wait_cycle <= perf_mem_response_bus_wait_cycle + UInt64'(1);
						end else if (req_crosses_word) begin
							perf_mem_response_split_first_done_count <= perf_mem_response_split_first_done_count + UInt64'(1);
						end else if (req_is_amo) begin
							perf_mem_response_amo_done_count <= perf_mem_response_amo_done_count + UInt64'(1);
						end else begin
							perf_mem_response_load_done_count <= perf_mem_response_load_done_count + UInt64'(1);
						end
					end
					SplitAccessWaitReady: begin
						perf_mem_split_ready_wait_cycle <= perf_mem_split_ready_wait_cycle + UInt64'(1);
						if (req_wen) begin
							perf_mem_split_ready_store_cycle <= perf_mem_split_ready_store_cycle + UInt64'(1);
						end else begin
							perf_mem_split_ready_load_cycle <= perf_mem_split_ready_load_cycle + UInt64'(1);
						end
						if (!membus.ready) begin
							perf_mem_split_ready_bus_wait_cycle <= perf_mem_split_ready_bus_wait_cycle + UInt64'(1);
						end
					end
					SplitAccessWaitValid: begin
						perf_mem_split_response_wait_cycle <= perf_mem_split_response_wait_cycle + UInt64'(1);
						perf_mem_split_response_load_cycle <= perf_mem_split_response_load_cycle + UInt64'(1);
						if (!data_mem_rvalid) begin
							perf_mem_split_response_bus_wait_cycle <= perf_mem_split_response_bus_wait_cycle + UInt64'(1);
						end else begin
							perf_mem_split_response_done_count <= perf_mem_split_response_done_count + UInt64'(1);
						end
					end
					DiscardWaitValid: begin
						perf_mem_discard_wait_cycle <= perf_mem_discard_wait_cycle + UInt64'(1);
					end
					Fault: begin
						perf_mem_fault_cycle <= perf_mem_fault_cycle + UInt64'(1);
					end
					default: begin
					end
				endcase

				if (translation_mem_valid && !membus.ready) begin
					perf_mem_translation_ptw_req_wait_cycle <= perf_mem_translation_ptw_req_wait_cycle + UInt64'(1);
				end
				if (mem_owner == MemOwnerTranslation && !translation_mem_rvalid) begin
					perf_mem_translation_ptw_rsp_wait_cycle <= perf_mem_translation_ptw_rsp_wait_cycle + UInt64'(1);
				end
			end

			if (membus.rvalid) begin
				mem_owner <= MemOwnerNone;
			end

				if (translation_mem_fire) begin
					mem_owner <= MemOwnerTranslation;
				end else if (data_read_mem_fire) begin
					mem_owner <= MemOwnerData;
				end

				if (!valid) begin
					state <= response_will_be_outstanding ? DiscardWaitValid : Init;
				end else begin
				case (state)
					Init: begin
						if (is_new && (inst_is_memop(ctrl) || inst_cbo(ctrl) != CBO_NONE)) begin
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
							fault_gpa_shift <= '0;
							fault_inst <= '0;
`endif
							req_wen <= inst_is_store(ctrl) || inst_cbo(ctrl) == CBO_ZERO;
`ifdef SVCPU_EXPERIMENTAL_CMO
							req_cbo_op <= inst_cbo(ctrl);
`endif
							req_vaddr <= addr;
							req_paddr <= addr;
`ifdef SVCPU_EXPERIMENTAL_ZICCLSM
							req_crosses_page <= 1'b0;
							translate_second <= 1'b0;
`endif
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
							req_pbmt <= PBMT_PMA;
`endif
							req_rs2 <= rs2;
							req_wdata <= rs2 << {addr[2:0], 3'b0};
							req_is_amo <= ctrl.is_amo;
							req_amoop <= AMOOp'(ctrl.funct7[6:2]);
							req_aq <= ctrl.funct7[1];
							req_rl <= ctrl.funct7[0];
								req_funct3 <= ctrl.funct3;
`ifdef SVCPU_EXPERIMENTAL_H_VMEM
								req_hlvx <= ctrl.hyper_mem == HMEM_EXEC_LOAD;
`endif
								req_offset <= addr[2:0];
								req_size <= access_size_bytes(ctrl.funct3[1:0]);
								req_crosses_word <= !ctrl.is_amo &&
									(({1'b0, addr[2:0]} + access_size_bytes(ctrl.funct3[1:0])) > 4'd8);

								if (!ctrl.is_amo &&
									(({1'b0, addr[2:0]} + access_size_bytes(ctrl.funct3[1:0])) > 4'd8)) begin
									req_wmask <= byte_mask(4'd8 - {1'b0, addr[2:0]}) << addr[2:0];
								end else begin
									req_wmask <= byte_mask(access_size_bytes(ctrl.funct3[1:0])) << addr[2:0];
								end

`ifdef SVCPU_EXPERIMENTAL_CMO
								if (inst_cbo(ctrl) != CBO_NONE) begin
									if (need_translate) state <= TranslateWait;
									else if (!data_pmp_allow || !data_pma_allow) begin
										fault_detail <= SV39_FAULT_NONE;
										fault_cause <= STORE_AMO_ACCESS_FAULT;
										fault_value <= addr;
										state <= Fault;
									end else begin
										cbo_pa <= data_pmp_addr;
										cbo_beat <= '0;
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
										state <= cbo_maint ? CboMaintain : CboZero;
`else
										state <= CboZero;
`endif
									end
								end else
`endif
`ifdef SVCPU_EXPERIMENTAL_VECTOR_LDST
`ifndef SVCPU_EXPERIMENTAL_RVA23_DISCOVERY
								// The smaller vector profiles retain aligned-only elements.
								// Discovery handles ordinary RAM elements through the
								// same checked split path as scalar Zicclsm accesses.
								if (vector_ram_only && access_misaligned(ctrl.funct3, addr)) begin
									fault_detail <= SV39_FAULT_NONE;
									fault_cause <= ctrl.is_load ? LOAD_ADDRESS_MISALIGNED : STORE_AMO_ADDRESS_MISALIGNED;
									fault_value <= addr;
									state <= Fault;
								end else
`endif
`endif
								if (ctrl.is_amo && amo_misaligned(ctrl.funct3, addr)) begin
									fault_detail <= SV39_FAULT_NONE;
									fault_cause <= current_needs_write_permission ?
										STORE_AMO_ADDRESS_MISALIGNED : LOAD_ADDRESS_MISALIGNED;
									fault_value <= addr;
									state <= Fault;
								// For an unmapped scalar target prefer access fault to alignment.
								end else if (!need_translate && data_pma_allow &&
										access_misaligned(ctrl.funct3, addr) && !is_normal_memory(addr)) begin
									fault_detail <= SV39_FAULT_NONE;
									fault_cause <= ctrl.is_load ? LOAD_ADDRESS_MISALIGNED : STORE_AMO_ADDRESS_MISALIGNED;
									fault_value <= addr;
									state <= Fault;
								end else if (!need_translate && (!data_pmp_allow || !data_pma_allow)) begin
									fault_detail <= SV39_FAULT_NONE;
									fault_cause <= current_needs_write_permission ? STORE_AMO_ACCESS_FAULT : LOAD_ACCESS_FAULT;
									fault_value <= data_pmp_allow && data_pma_split_fault ?
										{data_fault_va[XLEN-1:3], 3'b000} + Addr'(8) : data_fault_va;
									state <= Fault;
								end else if (need_translate) begin
`ifdef SVCPU_EXPERIMENTAL_ZICCLSM
									// Neither data beat issues before both pages have passed checks.
									req_crosses_page <= ({1'b0, addr[11:0]} +
										{9'b0, access_size_bytes(ctrl.funct3[1:0])}) > 13'd4096;
									state <= TranslateWait;
`else
									// Misaligned RAM/ROM accesses within one page are supported.
									// Cross-page accesses trap to avoid a second translation and
									// partial-store side effects.
									if (({1'b0, addr[11:0]} + {9'b0, access_size_bytes(ctrl.funct3[1:0])}) > 13'd4096) begin
										fault_detail <= SV39_FAULT_NONE;
										fault_cause <= ctrl.is_load ? LOAD_ADDRESS_MISALIGNED : STORE_AMO_ADDRESS_MISALIGNED;
										fault_value <= addr;
										state <= Fault;
								end else begin
									state <= TranslateWait;
								end
`endif
							end else begin
								state <= AccessWaitReady;
							end
						end
					end

					TranslateWait: begin
						if (translation_rsp_valid) begin
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
`ifdef SVCPU_EXPERIMENTAL_ZICCLSM
							if (req_crosses_page && translate_second) req_second_pbmt <= translation_pbmt;
							else
`endif
								req_pbmt <= translation_pbmt;
`endif
							if (translation_fault) begin
								fault_detail <= translation_fault_detail;
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
									// CBO management may translate as a read, but reports the
									// corresponding store exception without losing the fault class.
									if (cbo_maint) begin
										unique case (translation_fault_cause)
											LOAD_PAGE_FAULT, STORE_AMO_PAGE_FAULT:
												fault_cause <= STORE_AMO_PAGE_FAULT;
											LOAD_GUEST_PAGE_FAULT, STORE_AMO_GUEST_PAGE_FAULT:
												fault_cause <= STORE_AMO_GUEST_PAGE_FAULT;
											default: fault_cause <= STORE_AMO_ACCESS_FAULT;
										endcase
									end else begin
										fault_cause <= translation_fault_cause;
									end
`else
									fault_cause <= translation_fault_cause;
`endif
									fault_value <= translation_fault_value;
`ifdef SVCPU_EXPERIMENTAL_H_G_SV39X4
									fault_gpa_shift <= translation_gpa_shift;
									fault_inst <= translation_fault_inst;
`endif
									state <= Fault;
`ifdef SVCPU_EXPERIMENTAL_CMO
								end else if (req_cbo_op != CBO_NONE) begin
									if (!data_pmp_allow || !data_pma_allow) begin
										fault_detail <= SV39_FAULT_NONE;
										fault_cause <= STORE_AMO_ACCESS_FAULT;
										fault_value <= req_vaddr;
										state <= Fault;
									end else begin
										cbo_pa <= data_pmp_addr;
										cbo_beat <= '0;
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
										state <= cbo_maint ? CboMaintain : CboZero;
`else
										state <= CboZero;
`endif
									end
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICCLSM
								end else if (req_crosses_page) begin
									if (!data_pmp_allow || !data_pma_allow) begin
										fault_detail <= SV39_FAULT_NONE;
										fault_cause <= req_wen ? STORE_AMO_ACCESS_FAULT : LOAD_ACCESS_FAULT;
										fault_value <= translation_va;
										state <= Fault;
									end else if (!translate_second) begin
										req_paddr <= translation_pa;
										translate_second <= 1'b1;
									end else begin
										req_second_pa <= translation_pa;
										state <= AccessWaitReady;
									end
`endif
								end else if (data_pma_allow && translated_bad_alignment) begin
									fault_detail <= SV39_FAULT_NONE;
									// A non-idempotent access cannot be emulated as split accesses.
									fault_cause <= translated_io ?
										(req_needs_write_permission ? STORE_AMO_ACCESS_FAULT : LOAD_ACCESS_FAULT) :
										(req_wen ? STORE_AMO_ADDRESS_MISALIGNED : LOAD_ADDRESS_MISALIGNED);
									fault_value <= req_vaddr;
									state <= Fault;
								end else if (!data_pmp_allow || !data_pma_allow) begin
									fault_detail <= SV39_FAULT_NONE;
									fault_cause <= req_needs_write_permission ? STORE_AMO_ACCESS_FAULT : LOAD_ACCESS_FAULT;
									fault_value <= data_pmp_allow && data_pma_split_fault ?
										{data_fault_va[XLEN-1:3], 3'b000} + Addr'(8) : data_fault_va;
									state <= Fault;
								end else begin
									req_paddr <= translation_pa;
									if (translated_access_complete) begin
										state <= Init;
									end else if (translated_data_mem_fire) begin
										if (req_wen && !req_is_amo) begin
											state <= req_crosses_word ? SplitAccessWaitReady : Init;
										end else begin
											state <= AccessWaitValid;
										end
									end else begin
										state <= AccessWaitReady;
									end
							end
						end
					end

`ifdef SVCPU_EXPERIMENTAL_CMO
					CboZero: begin
						if (membus.ready) begin
							if (&cbo_beat) state <= CboDone;
							else cbo_beat <= cbo_beat + 1'b1;
						end
					end
`endif
`ifdef SVCPU_EXPERIMENTAL_CMO
					CboDone: state <= Init;
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
					CboMaintain: if (dmem_quiescent) state <= CboDone;
`endif
`endif
					AccessWaitReady: begin
						if (access_ready_complete) begin
							state <= Init;
						end else if (membus.ready) begin
							if (req_wen && !req_is_amo) begin
								state <= req_crosses_word ? SplitAccessWaitReady : Init;
							end else begin
								state <= AccessWaitValid;
							end
						end
					end

					AccessWaitValid: begin
						if (data_mem_rvalid) begin
							if (req_crosses_word) begin
								req_first_rdata <= membus.rdata;
`ifndef SYNTHESIS
								if ($test$plusargs("TRACE_MEMUNIT")) begin
									$display("[MEMU] split first addr=%h data=%h offset=%0d size=%0d",
										req_paddr, membus.rdata, req_offset, req_size);
								end
`endif
								state <= SplitAccessWaitReady;
							end else begin
								state <= Init;
							end
						end
					end

					SplitAccessWaitReady: begin
						if (membus.ready) begin
							state <= req_wen ? Init : SplitAccessWaitValid;
						end
					end

					SplitAccessWaitValid: begin
						if (data_mem_rvalid) begin
							load_result <= extract_load_data({membus.rdata, req_first_rdata}, req_offset, req_funct3);
`ifndef SYNTHESIS
							if ($test$plusargs("TRACE_MEMUNIT")) begin
								$display("[MEMU] split second addr=%h data=%h result=%h funct3=%b",
									split_pa,
									membus.rdata,
									extract_load_data({membus.rdata, req_first_rdata}, req_offset, req_funct3),
									req_funct3);
							end
`endif
							state <= Init;
						end
					end

					DiscardWaitValid: begin
						if (membus.rvalid || mem_owner == MemOwnerNone) begin
							state <= Init;
						end
					end

					Fault: begin
						state <= Init;
					end

					default: state <= Init;
				endcase
			end
		end
	end

`ifndef SYNTHESIS
	final begin
		if ($test$plusargs("PERF_SUMMARY")) begin
			$display("[PERF-MEMU-STALL] translation=%0d access_ready=%0d response=%0d split_ready=%0d split_response=%0d discard=%0d fault=%0d",
				perf_mem_translation_wait_cycle,
				perf_mem_access_ready_wait_cycle,
				perf_mem_response_wait_cycle,
				perf_mem_split_ready_wait_cycle,
				perf_mem_split_response_wait_cycle,
				perf_mem_discard_wait_cycle,
				perf_mem_fault_cycle);
			$display("[PERF-MEMU-TRANS] req_ready_wait=%0d rsp_wait=%0d ptw_req_wait=%0d ptw_rsp_wait=%0d done=%0d fault=%0d",
				perf_mem_translation_req_ready_wait_cycle,
				perf_mem_translation_rsp_wait_cycle,
				perf_mem_translation_ptw_req_wait_cycle,
				perf_mem_translation_ptw_rsp_wait_cycle,
				perf_mem_translation_done_count,
				perf_mem_translation_fault_count);
			$display("[PERF-MEMU-ACCESS] ready_load=%0d ready_store=%0d ready_amo=%0d ready_split=%0d ready_bus_wait=%0d response_load=%0d response_amo=%0d response_split_first=%0d response_bus_wait=%0d",
				perf_mem_access_ready_load_cycle,
				perf_mem_access_ready_store_cycle,
				perf_mem_access_ready_amo_cycle,
				perf_mem_access_ready_split_cycle,
				perf_mem_access_ready_bus_wait_cycle,
				perf_mem_response_load_cycle,
				perf_mem_response_amo_cycle,
				perf_mem_response_split_first_cycle,
				perf_mem_response_bus_wait_cycle);
			$display("[PERF-MEMU-FIXED] translation_done=%0d access_accept=%0d response_done=%0d split_accept=%0d split_response_done=%0d",
				perf_mem_translation_done_count,
				perf_mem_access_ready_wait_cycle - perf_mem_access_ready_bus_wait_cycle,
				perf_mem_response_wait_cycle - perf_mem_response_bus_wait_cycle,
				perf_mem_split_ready_wait_cycle - perf_mem_split_ready_bus_wait_cycle,
				perf_mem_split_response_wait_cycle - perf_mem_split_response_bus_wait_cycle);
			$display("[PERF-MEMU-RSPDONE] load=%0d amo=%0d split_first=%0d split_second=%0d",
				perf_mem_response_load_done_count,
				perf_mem_response_amo_done_count,
				perf_mem_response_split_first_done_count,
				perf_mem_split_response_done_count);
			$display("[PERF-MEMU-FAST] hit_load=%0d hit_store=%0d",
				perf_mem_fast_load_hit_count,
				perf_mem_fast_store_hit_count);
			$display("[PERF-MEMU-SPLIT] ready_load=%0d ready_store=%0d ready_bus_wait=%0d response_load=%0d response_bus_wait=%0d",
				perf_mem_split_ready_load_cycle,
				perf_mem_split_ready_store_cycle,
				perf_mem_split_ready_bus_wait_cycle,
				perf_mem_split_response_load_cycle,
				perf_mem_split_response_bus_wait_cycle);
		end
	end
`endif
endmodule : memunit
