import eei::*;

module dcache #(
	parameter int unsigned LINE_COUNT = 128,
	parameter int unsigned STORE_BUFFER_DEPTH = 4,
	parameter bit WRITE_BACK = 1'b0,
	// 0: data array as before (combinational reads, fast_load enabled).
	// 1: data in synchronous byte-enable RAM banks (ram_1r1w_be64, one per word
	//    of a line); fast_load disabled (fast_load_valid=0, fast_load_data=0),
	//    so loads take the normal request path. Requires WRITE_BACK=0.
	parameter int unsigned DATA_RAM_STYLE = 0,
	parameter int unsigned LINE_BYTES = eei::CACHE_BLOCK_BYTES
) (
	input logic clk,
	input logic rst,
	input logic invalidate,
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	input logic force_uncached,
`endif
`ifdef SVCPU_EXPERIMENTAL_ZICBOM
	// The core issues this only when posted stores and outstanding fills drain.
	input logic cbo_invalidate,
`endif
	output logic flush_busy,
	output logic mem_low_priority,
	output logic [2:0] debug_state,
	output logic [7:0] debug_store_buffer_count,
	output logic debug_store_buffer_issue_valid,
	output logic debug_store_buffer_issue_fire,
	output logic debug_store_buffer_empty,
	output logic debug_cpu_cacheable,
	output logic debug_cache_hit,
	output logic debug_cpu_store_buffer_overlap,
	output logic debug_cacheable_load_can_bypass_store_buffer,
	output logic debug_rsp_valid,
	output logic debug_flush_active,
	core_data_if.slave cpu,
	core_data_if.master mem
);

	localparam int unsigned INDEX_WIDTH = LINE_COUNT <= 1 ? 1 : $clog2(LINE_COUNT);
	localparam int unsigned LINE_OFFSET_WIDTH = $clog2(LINE_BYTES);
	localparam int unsigned WORDS_PER_LINE = LINE_BYTES / 8;
	localparam int unsigned WORD_OFFSET_WIDTH = $clog2(WORDS_PER_LINE);
	localparam int unsigned FILL_COUNT_WIDTH = $clog2(WORDS_PER_LINE + 1);
	localparam int unsigned STORE_BUFFER_INDEX_WIDTH =
		STORE_BUFFER_DEPTH <= 1 ? 1 : $clog2(STORE_BUFFER_DEPTH);
	localparam int unsigned STORE_BUFFER_COUNT_WIDTH = $clog2(STORE_BUFFER_DEPTH + 1);
	// end of the normal (cacheable) RAM range: eei capacity profile (legacy 16 MiB)
	localparam Addr MMAP_RAM_END = MMAP_RAM_NORMAL_END;
	// Only lines inside [MMAP_RAM_BEGIN, MMAP_RAM_END) are ever allocated, and
	// every tag compare is gated by the same range test. The range is a
	// power-of-two span aligned to its size, so all address bits at and above
	// RAM_SPAN_WIDTH are the constant RAM_TAG_HIGH there and need not be stored.
	localparam int unsigned RAM_SPAN_WIDTH = $clog2(MMAP_RAM_END - MMAP_RAM_BEGIN);
	localparam int unsigned TAG_WIDTH = RAM_SPAN_WIDTH - LINE_OFFSET_WIDTH - INDEX_WIDTH;
	localparam logic [XLEN-RAM_SPAN_WIDTH-1:0] RAM_TAG_HIGH = MMAP_RAM_BEGIN[XLEN-1:RAM_SPAN_WIDTH];

	typedef enum logic [2:0] {
		Idle,
		LoadFillReq,
		LoadFillWait,
		BypassReq,
		BypassWait,
		WritebackReq,
		FlushScan,
		Response
	} State;

	State state;

	logic [LINE_COUNT-1:0] valid;
	logic [LINE_COUNT-1:0] dirty;
	logic [TAG_WIDTH-1:0] tags [LINE_COUNT];
	// Data storage is implemented in the g_data_* generate blocks below. The rest
	// of the module talks to it only through these request/response signals.
	logic data_rd_hit_req;                  // accepted load hit (Idle)
	logic data_wr_store_req;                // accepted store hit (Idle)
	logic data_wr_fill_req;                 // last fill beat with allocate && !invalidate
	UInt64 data_rd_hit_word;                // STYLE 0: data[cpu_index][cpu_word_offset]
	UInt64 data_fast_load_word;             // STYLE 0: fast_load read; STYLE 1: constant 0
	UInt64 data_writeback_word;             // STYLE 0: writeback read; STYLE 1: constant 0
	UInt64 data_bank_rdata [WORDS_PER_LINE];// STYLE 1: bank read data (valid after the read edge)
	logic rsp_from_bank_q;                  // STYLE 1: current response comes from a bank
	logic [WORD_OFFSET_WIDTH-1:0] rsp_word_q;

	Addr saved_addr;
	UInt64 saved_wdata;
	logic [(MEMBUS_DATA_WIDTH/8)-1:0] saved_wmask;
	logic saved_wen;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
	logic saved_force_uncached;
	wire bypass_store_postable = !force_uncached;
	wire saved_bypass_store_postable = !saved_force_uncached;
`else
	wire bypass_store_postable = 1'b1;
	wire saved_bypass_store_postable = 1'b1;
`endif
	logic saved_is_amo;
	logic saved_aq;
	logic saved_rl;
	AMOOp saved_amoop;
	logic [2:0] saved_funct3;

	Addr fill_line_addr;
	logic [INDEX_WIDTH-1:0] fill_index;
	logic [TAG_WIDTH-1:0] fill_tag;
	logic [WORD_OFFSET_WIDTH-1:0] fill_next_word;
	logic [WORD_OFFSET_WIDTH-1:0] fill_response_word;
	logic [FILL_COUNT_WIDTH-1:0] fill_count;
	logic [WORDS_PER_LINE-1:0] fill_word_valid;
	UInt64 fill_data [WORDS_PER_LINE];
	logic rsp_valid_q;
	UInt64 rsp_data_q;
	Addr writeback_line_addr;
	logic [INDEX_WIDTH-1:0] writeback_index;
	logic [WORD_OFFSET_WIDTH-1:0] writeback_word;
	logic writeback_resume_bypass;
	logic writeback_resume_flush;
	logic flush_active;
	logic [INDEX_WIDTH-1:0] flush_index;

	Addr store_buffer_addr [STORE_BUFFER_DEPTH];
	UInt64 store_buffer_wdata [STORE_BUFFER_DEPTH];
	logic [(MEMBUS_DATA_WIDTH/8)-1:0] store_buffer_wmask [STORE_BUFFER_DEPTH];
	logic [2:0] store_buffer_funct3 [STORE_BUFFER_DEPTH];
	logic [STORE_BUFFER_INDEX_WIDTH-1:0] store_buffer_head;
	logic [STORE_BUFFER_INDEX_WIDTH-1:0] store_buffer_tail;
	logic [STORE_BUFFER_COUNT_WIDTH-1:0] store_buffer_count;
	logic store_buffer_issue_valid;
	logic store_buffer_issue_fire;
	logic cpu_request_fire;
	logic cpu_store_fire;
	logic store_buffer_full;
	logic store_buffer_full_after_issue;
	logic store_buffer_empty;
	logic [STORE_BUFFER_INDEX_WIDTH-1:0] store_buffer_tail_prev;
	logic cacheable_store_can_enqueue_without_drain;
	logic cacheable_load_can_bypass_store_buffer;
	logic cacheable_store_ready_now;
	logic cpu_store_buffer_overlap;
	logic [(MEMBUS_DATA_WIDTH/8)-1:0] cpu_load_mask;
	logic store_buffer_tail_same_word;
	logic store_buffer_tail_mask_disjoint;
	logic store_buffer_any_same_word;
	logic store_buffer_any_same_line;
	logic store_buffer_combine_match;
	logic [STORE_BUFFER_INDEX_WIDTH-1:0] store_buffer_combine_index;
	logic store_buffer_drain_urgent;
	logic cacheable_store_can_accept_without_drain;
	logic fill_allocate;

	logic [INDEX_WIDTH-1:0] cpu_index;
	logic [TAG_WIDTH-1:0] cpu_tag;
	logic [WORD_OFFSET_WIDTH-1:0] cpu_word_offset;
	Addr cpu_line_addr;
	logic cpu_ram_access;
	logic cpu_cacheable;
	logic cache_hit;
	logic dirty_victim_hit;
	Addr cpu_victim_line_addr;
	logic [INDEX_WIDTH-1:0] fast_load_index;
	logic [TAG_WIDTH-1:0] fast_load_tag;
	// Read only by the DATA_RAM_STYLE 0 fast-load data path (g_data_regs);
	// unused when DATA_RAM_STYLE 1 disables fast_load.
	/* verilator lint_off UNUSEDSIGNAL */
	logic [WORD_OFFSET_WIDTH-1:0] fast_load_word_offset;
	/* verilator lint_on UNUSEDSIGNAL */
	logic fast_load_cacheable;
	logic [(MEMBUS_DATA_WIDTH/8)-1:0] fast_load_mask;
	logic fast_load_store_buffer_overlap;
	logic fast_load_hit;
	logic [INDEX_WIDTH-1:0] fast_store_index;
	logic [TAG_WIDTH-1:0] fast_store_tag;
	logic fast_store_cacheable;
	logic fast_store_hit;
	logic fast_store_accept;
	logic fast_store_can_accept_now;
	logic fast_store_combine_match;

	UInt64 perf_req_count;
	UInt64 perf_load_req_count;
	UInt64 perf_store_req_count;
	UInt64 perf_cacheable_req_count;
	UInt64 perf_hit_count;
	UInt64 perf_miss_count;
	UInt64 perf_load_hit_count;
	UInt64 perf_load_miss_count;
	UInt64 perf_store_hit_count;
	UInt64 perf_store_miss_count;
	UInt64 perf_uncached_count;
	UInt64 perf_bypass_count;
	UInt64 perf_write_through_count;
	UInt64 perf_store_buffer_enq_count;
	UInt64 perf_store_buffer_drain_count;
	UInt64 perf_store_buffer_full_stall_count;
	UInt64 perf_store_buffer_load_bypass_count;
	UInt64 perf_store_buffer_load_wait_count;
	UInt64 perf_mem_req_count;
	UInt64 perf_mem_resp_count;
	UInt64 perf_flush_count;
	UInt64 perf_load_miss_stall_cycle;
	UInt64 perf_uncached_stall_cycle;
	UInt64 perf_cpu_wait_busy_cycle;
	UInt64 perf_cpu_wait_rsp_pending_cycle;
	UInt64 perf_cpu_wait_store_full_cycle;
	UInt64 perf_cpu_wait_load_overlap_cycle;
	UInt64 perf_cpu_wait_load_store_empty_cycle;
	UInt64 perf_cpu_wait_uncached_store_empty_cycle;
	UInt64 perf_cpu_wait_other_cycle;
	UInt64 perf_load_fill_req_wait_cycle;
	UInt64 perf_load_fill_rsp_wait_cycle;
	UInt64 perf_bypass_req_wait_cycle;
	UInt64 perf_bypass_rsp_wait_cycle;
	UInt64 perf_store_drain_req_wait_cycle;
	UInt64 perf_store_drain_active_cycle;
	UInt64 perf_store_drain_urgent_active_cycle;
	UInt64 perf_store_drain_urgent_wait_cycle;
	UInt64 perf_store_drain_low_active_cycle;
	UInt64 perf_store_drain_low_wait_cycle;
	UInt64 perf_store_buffer_occ_empty_cycle;
	UInt64 perf_store_buffer_occ_one_cycle;
	UInt64 perf_store_buffer_occ_two_cycle;
	UInt64 perf_store_buffer_occ_almost_full_cycle;
	UInt64 perf_store_buffer_occ_full_cycle;
	UInt64 perf_store_combine_candidate_count;
	UInt64 perf_store_combine_tail_word_count;
	UInt64 perf_store_combine_tail_disjoint_count;
	UInt64 perf_store_combine_any_word_count;
	UInt64 perf_store_combine_any_line_count;
	UInt64 perf_store_combine_merge_count;
	UInt64 perf_response_cache_hit_load_count;
	UInt64 perf_response_fill_critical_count;
	UInt64 perf_response_bypass_load_count;
	UInt64 perf_response_bypass_amo_count;
	UInt64 perf_fast_load_hit_count;
	UInt64 perf_write_back_store_hit_count;
	UInt64 perf_write_back_evict_count;
	UInt64 perf_write_back_word_count;
	UInt64 perf_write_back_req_wait_cycle;
	UInt64 perf_wb_flush_clean_count;
	UInt64 perf_wb_flush_dirty_count;
	UInt64 perf_wb_flush_scan_cycle;
	UInt64 perf_wb_flush_dirty_line_count;
	UInt64 perf_wb_flush_word_count;
	UInt64 perf_wb_flush_req_wait_cycle;

	function automatic logic dirty_any();
		dirty_any = 1'b0;
		for (int unsigned i = 0; i < LINE_COUNT; i++) begin
			if (valid[i] && dirty[i]) begin
				dirty_any = 1'b1;
			end
		end
	endfunction

	function automatic logic is_ram(input Addr paddr);
		return paddr >= MMAP_RAM_BEGIN && paddr < MMAP_RAM_END;
	endfunction

	function automatic UInt64 merge_word(
		input UInt64 old_data,
		input UInt64 new_data,
		input logic [(MEMBUS_DATA_WIDTH/8)-1:0] wmask
	);
		logic [MEMBUS_DATA_WIDTH-1:0] expanded;
		for (int i = 0; i < MEMBUS_DATA_WIDTH; i++) begin
			expanded[i] = wmask[i / 8];
		end
		return (new_data & expanded) | (old_data & ~expanded);
	endfunction

	function automatic logic [(MEMBUS_DATA_WIDTH/8)-1:0] access_byte_mask(
		input logic [2:0] funct3,
		input logic [2:0] offset
	);
		logic [3:0] size;
		logic [3:0] available;
		logic [3:0] bytes;
		logic [(MEMBUS_DATA_WIDTH/8)-1:0] base_mask;

		size = 4'(1 << funct3[1:0]);
		available = 4'd8 - {1'b0, offset};
		bytes = (size < available) ? size : available;
		base_mask = '0;
		for (int unsigned i = 0; i < MEMBUS_DATA_WIDTH / 8; i++) begin
			if (i < bytes) begin
				base_mask[i] = 1'b1;
			end
		end
		return base_mask << offset;
	endfunction

	function automatic logic store_buffer_overlaps(
		input Addr addr,
		input logic [(MEMBUS_DATA_WIDTH/8)-1:0] mask
	);
		logic [STORE_BUFFER_INDEX_WIDTH-1:0] idx;

		store_buffer_overlaps = 1'b0;
		for (int unsigned i = 0; i < STORE_BUFFER_DEPTH; i++) begin
			idx = store_buffer_head + STORE_BUFFER_INDEX_WIDTH'(i);
			if (i < store_buffer_count &&
				store_buffer_addr[idx][XLEN-1:3] == addr[XLEN-1:3] &&
				(store_buffer_wmask[idx] & mask) != '0) begin
				store_buffer_overlaps = 1'b1;
			end
		end
	endfunction

	function automatic logic store_buffer_has_same_word(input Addr addr);
		logic [STORE_BUFFER_INDEX_WIDTH-1:0] idx;

		store_buffer_has_same_word = 1'b0;
		for (int unsigned i = 0; i < STORE_BUFFER_DEPTH; i++) begin
			idx = store_buffer_head + STORE_BUFFER_INDEX_WIDTH'(i);
			if (i < store_buffer_count &&
				store_buffer_addr[idx][XLEN-1:3] == addr[XLEN-1:3]) begin
				store_buffer_has_same_word = 1'b1;
			end
		end
	endfunction

	function automatic logic store_buffer_has_same_line(input Addr addr);
		logic [STORE_BUFFER_INDEX_WIDTH-1:0] idx;

		store_buffer_has_same_line = 1'b0;
		for (int unsigned i = 0; i < STORE_BUFFER_DEPTH; i++) begin
			idx = store_buffer_head + STORE_BUFFER_INDEX_WIDTH'(i);
			if (i < store_buffer_count &&
				store_buffer_addr[idx][XLEN-1:LINE_OFFSET_WIDTH] ==
					addr[XLEN-1:LINE_OFFSET_WIDTH]) begin
				store_buffer_has_same_line = 1'b1;
			end
		end
	endfunction

	assign cpu_line_addr = {cpu.addr[XLEN-1:LINE_OFFSET_WIDTH], {LINE_OFFSET_WIDTH{1'b0}}};
	assign cpu_index = cpu.addr[LINE_OFFSET_WIDTH +: INDEX_WIDTH];
	assign cpu_tag = cpu.addr[RAM_SPAN_WIDTH-1 -: TAG_WIDTH];
	assign cpu_word_offset = cpu.addr[3 +: WORD_OFFSET_WIDTH];
	assign cpu_ram_access = is_ram(cpu.addr);
	assign cpu_cacheable = cpu_ram_access && !cpu.is_amo
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
		&& !force_uncached
`endif
		;
	assign cache_hit = cpu_cacheable && valid[cpu_index] && tags[cpu_index] == cpu_tag;
	assign dirty_victim_hit = WRITE_BACK && valid[cpu_index] && dirty[cpu_index];
	assign cpu_victim_line_addr = Addr'({RAM_TAG_HIGH, tags[cpu_index], cpu_index, {LINE_OFFSET_WIDTH{1'b0}}});
	assign store_buffer_tail_prev = store_buffer_tail - STORE_BUFFER_INDEX_WIDTH'(1);
	assign fast_load_index = cpu.fast_load_addr[LINE_OFFSET_WIDTH +: INDEX_WIDTH];
	assign fast_load_tag = cpu.fast_load_addr[RAM_SPAN_WIDTH-1 -: TAG_WIDTH];
	assign fast_load_word_offset = cpu.fast_load_addr[3 +: WORD_OFFSET_WIDTH];
	assign fast_load_cacheable = is_ram(cpu.fast_load_addr);
	assign fast_load_mask = access_byte_mask(cpu.fast_load_funct3, cpu.fast_load_addr[2:0]);
	assign fast_load_store_buffer_overlap = store_buffer_overlaps(cpu.fast_load_addr, fast_load_mask);
	assign fast_load_hit =
		cpu.fast_load_req &&
		state == Idle &&
		!flush_active &&
		!invalidate &&
		!rsp_valid_q &&
		fast_load_cacheable &&
		valid[fast_load_index] &&
		tags[fast_load_index] == fast_load_tag &&
		!fast_load_store_buffer_overlap;
	assign fast_store_index = cpu.fast_store_addr[LINE_OFFSET_WIDTH +: INDEX_WIDTH];
	assign fast_store_tag = cpu.fast_store_addr[RAM_SPAN_WIDTH-1 -: TAG_WIDTH];
	assign fast_store_cacheable = is_ram(cpu.fast_store_addr);
	assign fast_store_hit =
		fast_store_cacheable &&
		valid[fast_store_index] &&
		tags[fast_store_index] == fast_store_tag;
	// Fast-store completion is a contract: the normal CPU store request must
	// also be accepted in this cycle so the cache/store-buffer side effect
	// happens.  Keep this conservative; do not rely on space created by a
	// simultaneous drain.
	assign fast_store_can_accept_now =
		state == Idle &&
		!flush_active &&
		!invalidate &&
		!rsp_valid_q &&
		fast_store_hit &&
		((WRITE_BACK && fast_store_hit) ||
		 fast_store_combine_match ||
		 !store_buffer_full);
	assign fast_store_accept =
		cpu.fast_store_req &&
		fast_store_can_accept_now;
	assign store_buffer_full = store_buffer_count == STORE_BUFFER_COUNT_WIDTH'(STORE_BUFFER_DEPTH);
	assign cpu_load_mask = access_byte_mask(cpu.funct3, cpu.addr[2:0]);
	assign cpu_store_buffer_overlap = store_buffer_overlaps(cpu.addr, cpu_load_mask);
	assign store_buffer_tail_same_word =
		store_buffer_count != '0 &&
		store_buffer_addr[store_buffer_tail_prev][XLEN-1:3] == cpu.addr[XLEN-1:3];
	assign store_buffer_tail_mask_disjoint =
		store_buffer_tail_same_word &&
		(store_buffer_wmask[store_buffer_tail_prev] & cpu.wmask) == '0;
	assign store_buffer_any_same_word = store_buffer_has_same_word(cpu.addr);
	assign store_buffer_any_same_line = store_buffer_has_same_line(cpu.addr);

	always_comb begin
		store_buffer_combine_match = 1'b0;
		store_buffer_combine_index = '0;
		for (int unsigned i = 0; i < STORE_BUFFER_DEPTH; i++) begin
			logic [STORE_BUFFER_COUNT_WIDTH-1:0] offset;
			logic [STORE_BUFFER_INDEX_WIDTH-1:0] idx;

			offset = store_buffer_count - STORE_BUFFER_COUNT_WIDTH'(1) - STORE_BUFFER_COUNT_WIDTH'(i);
			idx = store_buffer_head + STORE_BUFFER_INDEX_WIDTH'(offset);

			if (cpu.valid &&
				cpu_cacheable &&
				cpu.wen &&
				!(WRITE_BACK && cache_hit) &&
				i < store_buffer_count &&
				store_buffer_addr[idx][XLEN-1:3] == cpu.addr[XLEN-1:3] &&
				idx != store_buffer_head &&
				!store_buffer_combine_match) begin
				store_buffer_combine_match = 1'b1;
				store_buffer_combine_index = idx;
			end
		end
	end

	always_comb begin
		fast_store_combine_match = 1'b0;
		for (int unsigned i = 0; i < STORE_BUFFER_DEPTH; i++) begin
			logic [STORE_BUFFER_COUNT_WIDTH-1:0] offset;
			logic [STORE_BUFFER_INDEX_WIDTH-1:0] idx;

			offset = store_buffer_count - STORE_BUFFER_COUNT_WIDTH'(1) - STORE_BUFFER_COUNT_WIDTH'(i);
			idx = store_buffer_head + STORE_BUFFER_INDEX_WIDTH'(offset);

			if (cpu.fast_store_req &&
				i < store_buffer_count &&
				store_buffer_addr[idx][XLEN-1:3] == cpu.fast_store_addr[XLEN-1:3] &&
				idx != store_buffer_head &&
				!fast_store_combine_match) begin
				fast_store_combine_match = 1'b1;
			end
		end
	end

	// Whether the current CPU store can be handled without scheduling a
	// store-buffer drain ahead of it.
	assign cacheable_store_can_accept_without_drain =
		cpu.valid &&
		cpu_cacheable &&
		cpu.wen &&
		((WRITE_BACK && cache_hit) || store_buffer_combine_match || !store_buffer_full);
	assign cacheable_store_can_enqueue_without_drain =
		cpu.valid &&
		cpu_cacheable &&
		cpu.wen &&
		!(WRITE_BACK && cache_hit) &&
		(store_buffer_combine_match || !store_buffer_full);
	assign cacheable_load_can_bypass_store_buffer =
		cpu.valid &&
		cpu_cacheable &&
		!cpu.wen &&
		cache_hit &&
		!cpu_store_buffer_overlap;
	assign store_buffer_issue_valid =
		state == Idle &&
		!invalidate &&
		store_buffer_count != '0 &&
		(flush_active ||
		 (!cacheable_store_can_accept_without_drain &&
		  !cacheable_load_can_bypass_store_buffer));
	assign store_buffer_issue_fire = store_buffer_issue_valid && mem.ready;
	assign store_buffer_full_after_issue =
		store_buffer_full &&
		!store_buffer_issue_fire;
	// Whether cpu.ready can accept this store now.  This includes the
	// drain+enqueue case where a full buffer frees one entry in the same cycle.
	assign cacheable_store_ready_now =
		(WRITE_BACK && cache_hit) ||
		store_buffer_combine_match ||
		!store_buffer_full_after_issue;
	assign store_buffer_empty = store_buffer_count == '0;
	assign store_buffer_drain_urgent =
		store_buffer_count >= STORE_BUFFER_COUNT_WIDTH'(STORE_BUFFER_DEPTH - 1) ||
		(cpu.valid && !(cpu_cacheable && cpu.wen));
	assign debug_state = state;
	assign debug_store_buffer_count = 8'(store_buffer_count);
	assign debug_store_buffer_issue_valid = store_buffer_issue_valid;
	assign debug_store_buffer_issue_fire = store_buffer_issue_fire;
	assign debug_store_buffer_empty = store_buffer_empty;
	assign debug_cpu_cacheable = cpu_cacheable;
	assign debug_cache_hit = cache_hit;
	assign debug_cpu_store_buffer_overlap = cpu_store_buffer_overlap;
	assign debug_cacheable_load_can_bypass_store_buffer = cacheable_load_can_bypass_store_buffer;
	assign debug_rsp_valid = rsp_valid_q;
	assign debug_flush_active = flush_active;

	assign cpu.ready =
		!invalidate && state == Idle &&
		!flush_active &&
		!rsp_valid_q &&
		((cpu_cacheable && cpu.wen) ? cacheable_store_ready_now :
			(cacheable_load_can_bypass_store_buffer || store_buffer_empty));
	assign cpu_request_fire = cpu.valid && cpu.ready;
	assign cpu_store_fire = cpu_request_fire && cpu_cacheable && cpu.wen;
	assign flush_busy = WRITE_BACK && flush_active;

	// ------------------------------------------------------------------
	// Data storage requests. These reproduce exactly the conditions under which
	// the original always_ff read/wrote the data array:
	//   load hit  : Idle, not flushing, accepted cacheable load, cache_hit
	//   store hit : Idle, not flushing, accepted cacheable store, cache_hit
	//   fill      : LoadFillWait, last beat, fill_allocate && !invalidate
	// cpu_request_fire implies !invalidate (cpu.ready). All three are gated by
	// rst so no bank access happens during reset.
	// ------------------------------------------------------------------
	assign data_rd_hit_req =
		rst && state == Idle && !flush_active && cpu_request_fire &&
		cpu_cacheable && !cpu.wen && cache_hit;
	assign data_wr_store_req =
		rst && state == Idle && !flush_active && cpu_request_fire &&
		cpu_cacheable && cpu.wen && cache_hit;
	assign data_wr_fill_req =
		rst && state == LoadFillWait && mem.rvalid &&
		fill_count == FILL_COUNT_WIDTH'(WORDS_PER_LINE - 1) &&
		fill_allocate && !invalidate;

	genvar data_w;
	generate
	if (DATA_RAM_STYLE == 0) begin : g_data_regs
		// Original storage: combinational reads, read-modify-write store merge.
		UInt64 data [LINE_COUNT][WORDS_PER_LINE];

		always_ff @(posedge clk) begin
			if (data_wr_store_req) begin
				data[cpu_index][cpu_word_offset] <= merge_word(
					data[cpu_index][cpu_word_offset],
					cpu.wdata,
					cpu.wmask);
			end
			if (data_wr_fill_req) begin
				for (int unsigned i = 0; i < WORDS_PER_LINE; i++) begin
					data[fill_index][i] <= (WORD_OFFSET_WIDTH'(i) == fill_next_word) ? mem.rdata : fill_data[i];
				end
			end
		end

		assign data_rd_hit_word    = data[cpu_index][cpu_word_offset];
		assign data_fast_load_word = data[fast_load_index][fast_load_word_offset];
		assign data_writeback_word = data[writeback_index][writeback_word];
		for (data_w = 0; data_w < WORDS_PER_LINE; data_w = data_w + 1) begin : g_no_bank
			assign data_bank_rdata[data_w] = '0;
		end
	end else begin : g_data_banks
		// One synchronous 1R1W byte-enable bank per word of a line. The old array
		// does not exist in this branch (no duplicate storage).
		for (data_w = 0; data_w < WORDS_PER_LINE; data_w = data_w + 1) begin : g_bank
			logic        bank_we;
			logic [7:0]  bank_wbe;
			UInt64       bank_wdata;
			logic [INDEX_WIDTH-1:0] bank_waddr;

			assign bank_we =
				data_wr_fill_req ||
				(data_wr_store_req && cpu_word_offset == WORD_OFFSET_WIDTH'(data_w));
			assign bank_wbe   = data_wr_fill_req ? 8'hFF : cpu.wmask;
			assign bank_waddr = data_wr_fill_req ? fill_index : cpu_index;
			assign bank_wdata = data_wr_fill_req ?
				((WORD_OFFSET_WIDTH'(data_w) == fill_next_word) ? mem.rdata : fill_data[data_w]) :
				cpu.wdata;

			ram_1r1w_be64 #(
				.DEPTH(LINE_COUNT),
				.STYLE(2)
			) u_bank (
				.clk  (clk),
				.we   (bank_we),
				.waddr(bank_waddr),
				.wbe  (bank_wbe),
				.wdata(bank_wdata),
				.re   (data_rd_hit_req),
				.raddr(cpu_index),
				.rdata(data_bank_rdata[data_w])
			);
		end
		assign data_rd_hit_word    = '0;
		assign data_fast_load_word = '0;   // fast_load disabled
		assign data_writeback_word = '0;   // WRITE_BACK=1 is unsupported with banks

		// Unsupported configuration must also stop synthesis, not only simulation:
		// an undefined module is instantiated only in that configuration.
		if (WRITE_BACK) begin : g_unsupported_write_back
`ifndef VERILATOR
			dcache_unsupported_write_back_with_data_ram_style_1 u_unsupported ();
`endif
		end
	end
	endgenerate

	// synthesis translate_off
	always @(posedge clk) begin
		if (rst) begin
			if (data_wr_store_req && data_wr_fill_req)
				$fatal(1, "[DCACHE] store-hit write and fill write in the same cycle");
			if (data_rd_hit_req && (data_wr_store_req || data_wr_fill_req))
				$fatal(1, "[DCACHE] data read and data write in the same cycle (must be exclusive)");
		end
	end
	// synthesis translate_on

`ifndef SYNTHESIS
	always_ff @(posedge clk) begin
		if (rst && cpu.fast_store_req && cpu.fast_store_valid) begin
			assert (cpu_store_fire)
				else $error(
					"[DCACHE] fast store accepted without normal request handshake: addr=%h full=%b combine=%b",
					cpu.fast_store_addr,
					store_buffer_full,
					store_buffer_combine_match
				);
		end
	end
`endif

	always_comb begin
		cpu.rvalid = rsp_valid_q;
		cpu.rdata = (DATA_RAM_STYLE != 0 && rsp_from_bank_q) ? data_bank_rdata[rsp_word_q] : rsp_data_q;
		// STYLE 1: fast_load is disabled and its data is a constant, so no
		// combinational path from the data storage to the CPU remains.
		cpu.fast_load_valid = (DATA_RAM_STYLE == 0) && fast_load_hit;
		cpu.fast_load_data = data_fast_load_word;
		cpu.fast_store_valid = fast_store_accept;

		mem.valid = 1'b0;
		mem.addr = '0;
		mem.wen = 1'b0;
		mem.wdata = '0;
		mem.wmask = '0;
		mem.is_amo = 1'b0;
		mem.aq = 1'b0;
		mem.rl = 1'b0;
		mem.amoop = AMOOp'(0);
		mem.funct3 = 3'b011;
		mem.fast_load_req = 1'b0;
		mem.fast_load_addr = '0;
		mem.fast_load_funct3 = 3'b011;
		mem.fast_store_req = 1'b0;
		mem.fast_store_addr = '0;
		mem_low_priority = 1'b0;

		unique case (state)
			Idle: begin
				if (store_buffer_issue_valid) begin
					mem.valid = 1'b1;
					mem.addr = store_buffer_addr[store_buffer_head];
					mem.wen = 1'b1;
					mem.wdata = store_buffer_wdata[store_buffer_head];
					mem.wmask = store_buffer_wmask[store_buffer_head];
					mem.funct3 = store_buffer_funct3[store_buffer_head];
					mem_low_priority = !store_buffer_drain_urgent;
				end else if (cpu_request_fire) begin
					if (cpu.is_amo || !cpu_cacheable) begin
						mem.valid = 1'b1;
						mem.addr = cpu.addr;
						mem.wen = cpu.wen;
						mem.wdata = cpu.wdata;
						mem.wmask = cpu.wmask;
						mem.is_amo = cpu.is_amo;
						mem.aq = cpu.aq;
						mem.rl = cpu.rl;
						mem.amoop = cpu.amoop;
						mem.funct3 = cpu.funct3;
					end
				end
			end

			LoadFillReq: begin
				mem.valid = 1'b1;
				mem.addr = fill_line_addr + (Addr'(fill_next_word) << 3);
				mem.wen = 1'b0;
				mem.funct3 = 3'b011;
			end

			BypassReq: begin
				mem.valid = 1'b1;
				mem.addr = saved_addr;
				mem.wen = saved_wen;
				mem.wdata = saved_wdata;
				mem.wmask = saved_wmask;
				mem.is_amo = saved_is_amo;
				mem.aq = saved_aq;
				mem.rl = saved_rl;
				mem.amoop = saved_amoop;
				mem.funct3 = saved_funct3;
			end

			BypassWait: begin
			end

			WritebackReq: begin
				mem.valid = 1'b1;
				mem.addr = writeback_line_addr + (Addr'(writeback_word) << 3);
				mem.wen = 1'b1;
				mem.wdata = data_writeback_word;
				mem.wmask = '1;
				mem.funct3 = 3'b011;
			end

			FlushScan: begin
			end

			LoadFillWait: begin
			end

			Response: begin
			end

			default: begin
			end
		endcase
	end

	initial begin
		if (LINE_BYTES != 32 && LINE_BYTES != 64) $fatal(1, "DCACHE LINE_BYTES must be 32 or 64");
		if (LINE_COUNT < 2 || (LINE_COUNT & (LINE_COUNT - 1)) != 0) begin
			$fatal(1, "DCACHE LINE_COUNT must be a power of two and at least 2");
		end
		if (STORE_BUFFER_DEPTH < 2 || (STORE_BUFFER_DEPTH & (STORE_BUFFER_DEPTH - 1)) != 0) begin
			$fatal(1, "DCACHE STORE_BUFFER_DEPTH must be a power of two and at least 2");
		end
		if ((MMAP_RAM_END - MMAP_RAM_BEGIN) != (Addr'(1) << RAM_SPAN_WIDTH) ||
		    (MMAP_RAM_BEGIN & ((Addr'(1) << RAM_SPAN_WIDTH) - Addr'(1))) != '0 ||
		    RAM_SPAN_WIDTH <= LINE_OFFSET_WIDTH + INDEX_WIDTH) begin
			$fatal(1, "DCACHE cacheable RAM range must be a size-aligned power of two larger than the cache index span");
		end
		if (DATA_RAM_STYLE > 1) begin
			$fatal(1, "DCACHE DATA_RAM_STYLE must be 0 or 1");
		end
		if (WRITE_BACK && DATA_RAM_STYLE != 0) begin
			$fatal(1, "DCACHE WRITE_BACK=1 with DATA_RAM_STYLE=1 is unsupported (writeback/flush read data combinationally)");
		end
	end

	always_ff @(posedge clk or negedge rst) begin
		if (!rst) begin
			state <= Idle;
			saved_addr <= '0;
			saved_wdata <= '0;
			saved_wmask <= '0;
			saved_wen <= 1'b0;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
			saved_force_uncached <= 1'b0;
`endif
			saved_is_amo <= 1'b0;
			saved_aq <= 1'b0;
			saved_rl <= 1'b0;
			saved_amoop <= AMOOp'(0);
			saved_funct3 <= '0;
			fill_line_addr <= '0;
			fill_index <= '0;
			fill_tag <= '0;
			fill_next_word <= '0;
			fill_response_word <= '0;
			fill_count <= '0;
			fill_word_valid <= '0;
			rsp_valid_q <= 1'b0;
			rsp_data_q <= '0;
			rsp_from_bank_q <= 1'b0;
			rsp_word_q <= '0;
			writeback_line_addr <= '0;
			writeback_index <= '0;
			writeback_word <= '0;
			writeback_resume_bypass <= 1'b0;
			writeback_resume_flush <= 1'b0;
			flush_active <= 1'b0;
			flush_index <= '0;
			store_buffer_head <= '0;
			store_buffer_tail <= '0;
			store_buffer_count <= '0;
			fill_allocate <= 1'b0;
			perf_req_count <= '0;
			perf_load_req_count <= '0;
			perf_store_req_count <= '0;
			perf_cacheable_req_count <= '0;
			perf_hit_count <= '0;
			perf_miss_count <= '0;
			perf_load_hit_count <= '0;
			perf_load_miss_count <= '0;
			perf_store_hit_count <= '0;
			perf_store_miss_count <= '0;
			perf_uncached_count <= '0;
			perf_bypass_count <= '0;
			perf_write_through_count <= '0;
			perf_store_buffer_enq_count <= '0;
			perf_store_buffer_drain_count <= '0;
			perf_store_buffer_full_stall_count <= '0;
			perf_store_buffer_load_bypass_count <= '0;
			perf_store_buffer_load_wait_count <= '0;
			perf_mem_req_count <= '0;
			perf_mem_resp_count <= '0;
			perf_flush_count <= '0;
			perf_load_miss_stall_cycle <= '0;
			perf_uncached_stall_cycle <= '0;
			perf_cpu_wait_busy_cycle <= '0;
			perf_cpu_wait_rsp_pending_cycle <= '0;
			perf_cpu_wait_store_full_cycle <= '0;
			perf_cpu_wait_load_overlap_cycle <= '0;
			perf_cpu_wait_load_store_empty_cycle <= '0;
			perf_cpu_wait_uncached_store_empty_cycle <= '0;
			perf_cpu_wait_other_cycle <= '0;
			perf_load_fill_req_wait_cycle <= '0;
			perf_load_fill_rsp_wait_cycle <= '0;
			perf_bypass_req_wait_cycle <= '0;
			perf_bypass_rsp_wait_cycle <= '0;
			perf_store_drain_req_wait_cycle <= '0;
			perf_store_drain_active_cycle <= '0;
			perf_store_drain_urgent_active_cycle <= '0;
			perf_store_drain_urgent_wait_cycle <= '0;
			perf_store_drain_low_active_cycle <= '0;
			perf_store_drain_low_wait_cycle <= '0;
			perf_store_buffer_occ_empty_cycle <= '0;
			perf_store_buffer_occ_one_cycle <= '0;
			perf_store_buffer_occ_two_cycle <= '0;
			perf_store_buffer_occ_almost_full_cycle <= '0;
			perf_store_buffer_occ_full_cycle <= '0;
			perf_store_combine_candidate_count <= '0;
			perf_store_combine_tail_word_count <= '0;
			perf_store_combine_tail_disjoint_count <= '0;
			perf_store_combine_any_word_count <= '0;
			perf_store_combine_any_line_count <= '0;
			perf_store_combine_merge_count <= '0;
			perf_response_cache_hit_load_count <= '0;
			perf_response_fill_critical_count <= '0;
			perf_response_bypass_load_count <= '0;
			perf_response_bypass_amo_count <= '0;
			perf_fast_load_hit_count <= '0;
			perf_write_back_store_hit_count <= '0;
			perf_write_back_evict_count <= '0;
			perf_write_back_word_count <= '0;
			perf_write_back_req_wait_cycle <= '0;
			perf_wb_flush_clean_count <= '0;
			perf_wb_flush_dirty_count <= '0;
			perf_wb_flush_scan_cycle <= '0;
			perf_wb_flush_dirty_line_count <= '0;
			perf_wb_flush_word_count <= '0;
			perf_wb_flush_req_wait_cycle <= '0;
			for (int unsigned i = 0; i < LINE_COUNT; i++) begin
				valid[i] <= 1'b0;
				dirty[i] <= 1'b0;
			end
		end else begin
			logic [STORE_BUFFER_COUNT_WIDTH-1:0] store_buffer_count_next;

			store_buffer_count_next = store_buffer_count;
			rsp_valid_q <= 1'b0;
			// Every response source other than the load-hit path below leaves this 0,
			// so a stale bank selection can never be used.
			rsp_from_bank_q <= 1'b0;

			if (store_buffer_count == '0) begin
				perf_store_buffer_occ_empty_cycle <= perf_store_buffer_occ_empty_cycle + UInt64'(1);
			end else if (store_buffer_count == STORE_BUFFER_COUNT_WIDTH'(STORE_BUFFER_DEPTH)) begin
				perf_store_buffer_occ_full_cycle <= perf_store_buffer_occ_full_cycle + UInt64'(1);
			end else if (store_buffer_count == STORE_BUFFER_COUNT_WIDTH'(1)) begin
				perf_store_buffer_occ_one_cycle <= perf_store_buffer_occ_one_cycle + UInt64'(1);
			end else if (store_buffer_count == STORE_BUFFER_COUNT_WIDTH'(2)) begin
				perf_store_buffer_occ_two_cycle <= perf_store_buffer_occ_two_cycle + UInt64'(1);
			end else begin
				perf_store_buffer_occ_almost_full_cycle <= perf_store_buffer_occ_almost_full_cycle + UInt64'(1);
			end

			if (state == LoadFillReq || state == LoadFillWait) begin
				perf_load_miss_stall_cycle <= perf_load_miss_stall_cycle + UInt64'(1);
			end
			if (state == BypassReq || state == BypassWait) begin
				perf_uncached_stall_cycle <= perf_uncached_stall_cycle + UInt64'(1);
			end
			if (state == LoadFillReq && !mem.ready) begin
				perf_load_fill_req_wait_cycle <= perf_load_fill_req_wait_cycle + UInt64'(1);
			end
			if (state == LoadFillWait && !mem.rvalid) begin
				perf_load_fill_rsp_wait_cycle <= perf_load_fill_rsp_wait_cycle + UInt64'(1);
			end
			if (state == BypassReq && !mem.ready) begin
				perf_bypass_req_wait_cycle <= perf_bypass_req_wait_cycle + UInt64'(1);
			end
			if (state == BypassWait && !mem.rvalid) begin
				perf_bypass_rsp_wait_cycle <= perf_bypass_rsp_wait_cycle + UInt64'(1);
			end
			if (state == WritebackReq && !mem.ready) begin
				perf_write_back_req_wait_cycle <= perf_write_back_req_wait_cycle + UInt64'(1);
				if (writeback_resume_flush) begin
					perf_wb_flush_req_wait_cycle <= perf_wb_flush_req_wait_cycle + UInt64'(1);
				end
			end
			if (state == FlushScan) begin
				perf_wb_flush_scan_cycle <= perf_wb_flush_scan_cycle + UInt64'(1);
			end
			if (store_buffer_issue_valid) begin
				perf_store_drain_active_cycle <= perf_store_drain_active_cycle + UInt64'(1);
				if (store_buffer_drain_urgent) begin
					perf_store_drain_urgent_active_cycle <= perf_store_drain_urgent_active_cycle + UInt64'(1);
				end else begin
					perf_store_drain_low_active_cycle <= perf_store_drain_low_active_cycle + UInt64'(1);
				end
				if (!mem.ready) begin
					perf_store_drain_req_wait_cycle <= perf_store_drain_req_wait_cycle + UInt64'(1);
					if (store_buffer_drain_urgent) begin
						perf_store_drain_urgent_wait_cycle <= perf_store_drain_urgent_wait_cycle + UInt64'(1);
					end else begin
						perf_store_drain_low_wait_cycle <= perf_store_drain_low_wait_cycle + UInt64'(1);
					end
				end
			end
			if (cpu.valid && !cpu.ready) begin
				if (state != Idle) begin
					perf_cpu_wait_busy_cycle <= perf_cpu_wait_busy_cycle + UInt64'(1);
				end else if (rsp_valid_q) begin
					perf_cpu_wait_rsp_pending_cycle <= perf_cpu_wait_rsp_pending_cycle + UInt64'(1);
				end else if (cpu_cacheable && cpu.wen && !cacheable_store_ready_now) begin
					perf_cpu_wait_store_full_cycle <= perf_cpu_wait_store_full_cycle + UInt64'(1);
				end else if (cpu_cacheable && !cpu.wen && store_buffer_count != '0 && cpu_store_buffer_overlap) begin
					perf_cpu_wait_load_overlap_cycle <= perf_cpu_wait_load_overlap_cycle + UInt64'(1);
				end else if (cpu_cacheable && !cpu.wen && store_buffer_count != '0) begin
					perf_cpu_wait_load_store_empty_cycle <= perf_cpu_wait_load_store_empty_cycle + UInt64'(1);
				end else if ((!cpu_cacheable || cpu.is_amo) && store_buffer_count != '0) begin
					perf_cpu_wait_uncached_store_empty_cycle <= perf_cpu_wait_uncached_store_empty_cycle + UInt64'(1);
				end else begin
					perf_cpu_wait_other_cycle <= perf_cpu_wait_other_cycle + UInt64'(1);
				end
			end

			if (store_buffer_issue_fire) begin
				store_buffer_head <= store_buffer_head + STORE_BUFFER_INDEX_WIDTH'(1);
				store_buffer_count_next = store_buffer_count_next - STORE_BUFFER_COUNT_WIDTH'(1);
				perf_mem_req_count <= perf_mem_req_count + UInt64'(1);
				perf_store_buffer_drain_count <= perf_store_buffer_drain_count + UInt64'(1);
			end

			if (state == Idle && cpu.valid && cpu_cacheable && cpu.wen && !cacheable_store_ready_now) begin
				perf_store_buffer_full_stall_count <= perf_store_buffer_full_stall_count + UInt64'(1);
			end
			if (state == Idle && cpu.valid && cpu_cacheable && !cpu.wen && store_buffer_count != '0) begin
				if (cacheable_load_can_bypass_store_buffer) begin
					perf_store_buffer_load_bypass_count <= perf_store_buffer_load_bypass_count + UInt64'(1);
				end else begin
					perf_store_buffer_load_wait_count <= perf_store_buffer_load_wait_count + UInt64'(1);
				end
			end
			if (cpu.fast_load_req && cpu.fast_load_valid) begin
				perf_req_count <= perf_req_count + UInt64'(1);
				perf_load_req_count <= perf_load_req_count + UInt64'(1);
				perf_cacheable_req_count <= perf_cacheable_req_count + UInt64'(1);
				perf_hit_count <= perf_hit_count + UInt64'(1);
				perf_load_hit_count <= perf_load_hit_count + UInt64'(1);
				perf_response_cache_hit_load_count <=
					perf_response_cache_hit_load_count + UInt64'(1);
				perf_fast_load_hit_count <= perf_fast_load_hit_count + UInt64'(1);
			end

`ifdef SVCPU_EXPERIMENTAL_ZICBOM
			if (cbo_invalidate && cache_hit) valid[cpu_index] <= 1'b0;
`endif
			if (invalidate && !flush_active) begin
				fill_word_valid <= '0;
				fill_allocate <= 1'b0;
				perf_flush_count <= perf_flush_count + UInt64'(1);
				if (WRITE_BACK) begin
					if (dirty_any() || store_buffer_count_next != '0) begin
						flush_active <= 1'b1;
						flush_index <= '0;
						writeback_resume_bypass <= 1'b0;
						writeback_resume_flush <= 1'b0;
						perf_wb_flush_dirty_count <= perf_wb_flush_dirty_count + UInt64'(1);
						if (state != WritebackReq && state != BypassReq && state != BypassWait) begin
							state <= Idle;
						end
					end else begin
						perf_wb_flush_clean_count <= perf_wb_flush_clean_count + UInt64'(1);
					end
				end else begin
					for (int unsigned i = 0; i < LINE_COUNT; i++) begin
						valid[i] <= 1'b0;
						dirty[i] <= 1'b0;
					end
				end
			end

			// Complete outstanding write-through transactions even when an
			// invalidation coincides with a request or response handshake.
			if (!invalidate || (!WRITE_BACK && state != Idle)) begin
			unique case (state)
				Idle: begin
					if (flush_active) begin
						if (store_buffer_count_next == '0) begin
							state <= FlushScan;
						end
					end else if (cpu_request_fire) begin
						perf_req_count <= perf_req_count + UInt64'(1);
						if (cpu.wen) begin
							perf_store_req_count <= perf_store_req_count + UInt64'(1);
						end else begin
							perf_load_req_count <= perf_load_req_count + UInt64'(1);
						end

						saved_addr <= cpu.addr;
						saved_wdata <= cpu.wdata;
						saved_wmask <= cpu.wmask;
						saved_wen <= cpu.wen;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
						saved_force_uncached <= force_uncached;
`endif
						saved_is_amo <= cpu.is_amo;
						saved_aq <= cpu.aq;
						saved_rl <= cpu.rl;
						saved_amoop <= cpu.amoop;
						saved_funct3 <= cpu.funct3;

						if (cpu.is_amo &&
							cpu_ram_access &&
							valid[cpu_index] &&
							tags[cpu_index] == cpu_tag &&
							!(WRITE_BACK && dirty[cpu_index])) begin
							valid[cpu_index] <= 1'b0;
							dirty[cpu_index] <= 1'b0;
						end

						if (cpu_cacheable) begin
							perf_cacheable_req_count <= perf_cacheable_req_count + UInt64'(1);
						end else begin
							perf_uncached_count <= perf_uncached_count + UInt64'(1);
						end

						if (WRITE_BACK &&
							cpu.is_amo &&
							cpu_ram_access &&
							valid[cpu_index] &&
							tags[cpu_index] == cpu_tag &&
							dirty[cpu_index]) begin
							perf_bypass_count <= perf_bypass_count + UInt64'(1);
							writeback_line_addr <= cpu_victim_line_addr;
							writeback_index <= cpu_index;
							writeback_word <= '0;
							writeback_resume_bypass <= 1'b1;
							perf_write_back_evict_count <= perf_write_back_evict_count + UInt64'(1);
							state <= WritebackReq;
						end else if (cpu_cacheable && !cpu.wen && cache_hit) begin
							// STYLE 0: registered from the array. STYLE 1: the bank read
							// issued at this edge (data_rd_hit_req) supplies the data.
							rsp_data_q <= data_rd_hit_word;
							rsp_from_bank_q <= (DATA_RAM_STYLE != 0);
							rsp_word_q <= cpu_word_offset;
							rsp_valid_q <= 1'b1;
							perf_hit_count <= perf_hit_count + UInt64'(1);
							perf_load_hit_count <= perf_load_hit_count + UInt64'(1);
							perf_response_cache_hit_load_count <=
								perf_response_cache_hit_load_count + UInt64'(1);
							state <= Response;
						end else if (cpu_cacheable && !cpu.wen) begin
							perf_miss_count <= perf_miss_count + UInt64'(1);
							perf_load_miss_count <= perf_load_miss_count + UInt64'(1);
							fill_line_addr <= cpu_line_addr;
							fill_index <= cpu_index;
							fill_tag <= cpu_tag;
							fill_next_word <= cpu_word_offset;
							fill_response_word <= cpu_word_offset;
							fill_count <= '0;
							fill_word_valid <= '0;
							fill_allocate <= 1'b1;
							if (dirty_victim_hit) begin
								writeback_line_addr <= cpu_victim_line_addr;
								writeback_index <= cpu_index;
								writeback_word <= '0;
								writeback_resume_bypass <= 1'b0;
								perf_write_back_evict_count <= perf_write_back_evict_count + UInt64'(1);
								state <= WritebackReq;
							end else begin
								state <= LoadFillReq;
							end
						end else if (cpu_cacheable && cpu.wen) begin
							perf_store_combine_candidate_count <=
								perf_store_combine_candidate_count + UInt64'(1);
							if (store_buffer_tail_same_word) begin
								perf_store_combine_tail_word_count <=
									perf_store_combine_tail_word_count + UInt64'(1);
								if (store_buffer_tail_mask_disjoint) begin
									perf_store_combine_tail_disjoint_count <=
										perf_store_combine_tail_disjoint_count + UInt64'(1);
								end
							end
							if (store_buffer_any_same_word) begin
								perf_store_combine_any_word_count <=
									perf_store_combine_any_word_count + UInt64'(1);
							end
							if (store_buffer_any_same_line) begin
								perf_store_combine_any_line_count <=
									perf_store_combine_any_line_count + UInt64'(1);
							end
							if (cache_hit) begin
								perf_hit_count <= perf_hit_count + UInt64'(1);
								perf_store_hit_count <= perf_store_hit_count + UInt64'(1);
								// data write: data_wr_store_req (g_data_* blocks)
								if (WRITE_BACK) begin
									dirty[cpu_index] <= 1'b1;
									perf_write_back_store_hit_count <=
										perf_write_back_store_hit_count + UInt64'(1);
								end
							end else begin
								perf_miss_count <= perf_miss_count + UInt64'(1);
								perf_store_miss_count <= perf_store_miss_count + UInt64'(1);
							end
							if (!(WRITE_BACK && cache_hit)) begin
								perf_write_through_count <= perf_write_through_count + UInt64'(1);
								if (store_buffer_combine_match) begin
									store_buffer_wdata[store_buffer_combine_index] <= merge_word(
										store_buffer_wdata[store_buffer_combine_index],
										cpu.wdata,
										cpu.wmask);
									store_buffer_wmask[store_buffer_combine_index] <=
										store_buffer_wmask[store_buffer_combine_index] | cpu.wmask;
									perf_store_combine_merge_count <=
										perf_store_combine_merge_count + UInt64'(1);
								end else begin
									store_buffer_addr[store_buffer_tail] <= cpu.addr;
									store_buffer_wdata[store_buffer_tail] <= cpu.wdata;
									store_buffer_wmask[store_buffer_tail] <= cpu.wmask;
									store_buffer_funct3[store_buffer_tail] <= cpu.funct3;
									store_buffer_tail <= store_buffer_tail + STORE_BUFFER_INDEX_WIDTH'(1);
									store_buffer_count_next =
										store_buffer_count_next + STORE_BUFFER_COUNT_WIDTH'(1);
									perf_store_buffer_enq_count <=
										perf_store_buffer_enq_count + UInt64'(1);
								end
							end
							state <= Idle;
						end else begin
							perf_bypass_count <= perf_bypass_count + UInt64'(1);
							if (mem.ready) begin
								perf_mem_req_count <= perf_mem_req_count + UInt64'(1);
								// Wait for the PBMT bypass write response before
								// allowing a younger access, even a cache hit.
								state <= (cpu.wen && !cpu.is_amo && bypass_store_postable) ? Idle : BypassWait;
							end else begin
								state <= BypassReq;
							end
						end
					end
				end

				LoadFillReq: begin
					if (mem.ready) begin
						perf_mem_req_count <= perf_mem_req_count + UInt64'(1);
						state <= LoadFillWait;
					end
				end

				LoadFillWait: begin
					if (mem.rvalid) begin
						perf_mem_resp_count <= perf_mem_resp_count + UInt64'(1);
						fill_data[fill_next_word] <= mem.rdata;
						fill_word_valid[fill_next_word] <= 1'b1;
						if (fill_next_word == fill_response_word) begin
							rsp_data_q <= mem.rdata;
							rsp_valid_q <= 1'b1;
							perf_response_fill_critical_count <=
								perf_response_fill_critical_count + UInt64'(1);
						end

						if (fill_count == FILL_COUNT_WIDTH'(WORDS_PER_LINE - 1)) begin
							if (fill_allocate && !invalidate) begin
								valid[fill_index] <= 1'b1;
								dirty[fill_index] <= 1'b0;
								tags[fill_index] <= fill_tag;
								// data write: data_wr_fill_req (g_data_* blocks)
							end
							fill_allocate <= 1'b0;
							state <= Idle;
						end else begin
							fill_next_word <= fill_next_word + WORD_OFFSET_WIDTH'(1);
							fill_count <= fill_count + FILL_COUNT_WIDTH'(1);
							state <= LoadFillReq;
						end
					end
				end

				WritebackReq: begin
					if (mem.ready) begin
							perf_mem_req_count <= perf_mem_req_count + UInt64'(1);
							perf_write_back_word_count <= perf_write_back_word_count + UInt64'(1);
							if (writeback_resume_flush) begin
								perf_wb_flush_word_count <= perf_wb_flush_word_count + UInt64'(1);
							end
							if (writeback_word == WORD_OFFSET_WIDTH'(WORDS_PER_LINE - 1)) begin
							dirty[writeback_index] <= 1'b0;
							if (writeback_resume_flush) begin
								valid[writeback_index] <= 1'b0;
								writeback_resume_flush <= 1'b0;
								if (writeback_index == INDEX_WIDTH'(LINE_COUNT - 1)) begin
									flush_active <= 1'b0;
									state <= Idle;
								end else begin
									flush_index <= writeback_index + INDEX_WIDTH'(1);
									state <= FlushScan;
								end
							end else if (writeback_resume_bypass) begin
								valid[writeback_index] <= 1'b0;
								writeback_resume_bypass <= 1'b0;
								state <= BypassReq;
							end else begin
								state <= LoadFillReq;
							end
						end else begin
							writeback_word <= writeback_word + WORD_OFFSET_WIDTH'(1);
						end
					end
				end

				FlushScan: begin
					if (!flush_active) begin
						state <= Idle;
					end else if (flush_index == INDEX_WIDTH'(LINE_COUNT - 1)) begin
						if (valid[flush_index] && dirty[flush_index]) begin
							writeback_line_addr <=
								Addr'({RAM_TAG_HIGH, tags[flush_index], flush_index, {LINE_OFFSET_WIDTH{1'b0}}});
							writeback_index <= flush_index;
							writeback_word <= '0;
							writeback_resume_bypass <= 1'b0;
							writeback_resume_flush <= 1'b1;
							perf_write_back_evict_count <= perf_write_back_evict_count + UInt64'(1);
							perf_wb_flush_dirty_line_count <= perf_wb_flush_dirty_line_count + UInt64'(1);
							state <= WritebackReq;
						end else begin
							valid[flush_index] <= 1'b0;
							dirty[flush_index] <= 1'b0;
							flush_active <= 1'b0;
							state <= Idle;
						end
					end else if (valid[flush_index] && dirty[flush_index]) begin
						writeback_line_addr <=
							Addr'({RAM_TAG_HIGH, tags[flush_index], flush_index, {LINE_OFFSET_WIDTH{1'b0}}});
						writeback_index <= flush_index;
						writeback_word <= '0;
						writeback_resume_bypass <= 1'b0;
						writeback_resume_flush <= 1'b1;
						perf_write_back_evict_count <= perf_write_back_evict_count + UInt64'(1);
						perf_wb_flush_dirty_line_count <= perf_wb_flush_dirty_line_count + UInt64'(1);
						state <= WritebackReq;
					end else begin
						valid[flush_index] <= 1'b0;
						dirty[flush_index] <= 1'b0;
						flush_index <= flush_index + INDEX_WIDTH'(1);
					end
				end

				BypassReq: begin
					if (mem.ready) begin
						perf_mem_req_count <= perf_mem_req_count + UInt64'(1);
						state <= (saved_wen && !saved_is_amo && saved_bypass_store_postable) ? Idle : BypassWait;
					end
				end

				BypassWait: begin
					if (mem.rvalid) begin
						perf_mem_resp_count <= perf_mem_resp_count + UInt64'(1);
						if (!saved_wen || saved_is_amo) begin
							rsp_data_q <= mem.rdata;
							rsp_valid_q <= 1'b1;
							if (saved_is_amo) begin
								perf_response_bypass_amo_count <=
									perf_response_bypass_amo_count + UInt64'(1);
							end else begin
								perf_response_bypass_load_count <=
									perf_response_bypass_load_count + UInt64'(1);
							end
							state <= Response;
						end else begin
							state <= Idle;
						end
					end
				end

				Response: begin
					state <= Idle;
				end

				default: state <= Idle;
			endcase
			end

			store_buffer_count <= store_buffer_count_next;
		end
	end

`ifndef SYNTHESIS
	final begin
		if ($test$plusargs("PERF_SUMMARY")) begin
			$display("[PERF-DCACHE] req=%0d load=%0d store=%0d cacheable=%0d hit=%0d miss=%0d uncached=%0d bypass=%0d hit_rate_x1000=%0d flush=%0d",
				perf_req_count,
				perf_load_req_count,
				perf_store_req_count,
				perf_cacheable_req_count,
				perf_hit_count,
				perf_miss_count,
				perf_uncached_count,
				perf_bypass_count,
				(perf_cacheable_req_count == 0) ? UInt64'(0) : (perf_hit_count * UInt64'(1000)) / perf_cacheable_req_count,
				perf_flush_count);
			$display("[PERF-DCACHE] mem_req=%0d mem_resp=%0d write_through=%0d lines=%0d line_bytes=%0d",
				perf_mem_req_count,
				perf_mem_resp_count,
				perf_write_through_count,
				LINE_COUNT,
				LINE_BYTES);
			$display("[PERF-DCACHE-WB] enabled=%0d store_hit=%0d evict=%0d words=%0d req_wait=%0d",
				WRITE_BACK,
				perf_write_back_store_hit_count,
				perf_write_back_evict_count,
				perf_write_back_word_count,
				perf_write_back_req_wait_cycle);
			$display("[PERF-DCACHE-WB-FLUSH] clean=%0d dirty=%0d scan=%0d dirty_lines=%0d words=%0d req_wait=%0d",
				perf_wb_flush_clean_count,
				perf_wb_flush_dirty_count,
				perf_wb_flush_scan_cycle,
				perf_wb_flush_dirty_line_count,
				perf_wb_flush_word_count,
				perf_wb_flush_req_wait_cycle);
			$display("[PERF-DCACHE-MIX] load_hit=%0d load_miss=%0d store_hit=%0d store_miss=%0d",
				perf_load_hit_count,
				perf_load_miss_count,
				perf_store_hit_count,
				perf_store_miss_count);
			$display("[PERF-STOREBUF] enq=%0d drain=%0d full_stall=%0d depth=%0d pending=%0d outstanding=%0d",
				perf_store_buffer_enq_count,
				perf_store_buffer_drain_count,
				perf_store_buffer_full_stall_count,
				STORE_BUFFER_DEPTH,
				store_buffer_count,
				1'b0);
			$display("[PERF-STOREBUF-OCC] empty=%0d one=%0d two=%0d almost_full=%0d full=%0d",
				perf_store_buffer_occ_empty_cycle,
				perf_store_buffer_occ_one_cycle,
				perf_store_buffer_occ_two_cycle,
				perf_store_buffer_occ_almost_full_cycle,
				perf_store_buffer_occ_full_cycle);
			$display("[PERF-STOREBUF-DRAIN] urgent_active=%0d urgent_wait=%0d low_active=%0d low_wait=%0d",
				perf_store_drain_urgent_active_cycle,
				perf_store_drain_urgent_wait_cycle,
				perf_store_drain_low_active_cycle,
				perf_store_drain_low_wait_cycle);
			$display("[PERF-STOREBUF-COMBINE] candidate=%0d tail_word=%0d tail_disjoint=%0d any_word=%0d any_line=%0d merged=%0d",
				perf_store_combine_candidate_count,
				perf_store_combine_tail_word_count,
				perf_store_combine_tail_disjoint_count,
				perf_store_combine_any_word_count,
				perf_store_combine_any_line_count,
				perf_store_combine_merge_count);
			$display("[PERF-STOREBUF-LOAD] bypass=%0d wait=%0d",
				perf_store_buffer_load_bypass_count,
				perf_store_buffer_load_wait_count);
			$display("[PERF-DSTALL] load_miss=%0d uncached=%0d storebuf_full=%0d storebuf_dep=%0d",
				perf_load_miss_stall_cycle,
				perf_uncached_stall_cycle,
				perf_store_buffer_full_stall_count,
				perf_store_buffer_load_wait_count);
			$display("[PERF-DCACHE-CPUWAIT] busy=%0d rsp_pending=%0d store_full=%0d load_overlap=%0d load_store_empty=%0d uncached_store_empty=%0d other=%0d",
				perf_cpu_wait_busy_cycle,
				perf_cpu_wait_rsp_pending_cycle,
				perf_cpu_wait_store_full_cycle,
				perf_cpu_wait_load_overlap_cycle,
				perf_cpu_wait_load_store_empty_cycle,
				perf_cpu_wait_uncached_store_empty_cycle,
				perf_cpu_wait_other_cycle);
			$display("[PERF-DCACHE-MEMWAIT] fill_req=%0d fill_rsp=%0d bypass_req=%0d bypass_rsp=%0d drain_active=%0d drain_req_wait=%0d",
				perf_load_fill_req_wait_cycle,
				perf_load_fill_rsp_wait_cycle,
				perf_bypass_req_wait_cycle,
				perf_bypass_rsp_wait_cycle,
				perf_store_drain_active_cycle,
				perf_store_drain_req_wait_cycle);
			$display("[PERF-DCACHE-RSP] hit_load=%0d fill_critical=%0d bypass_load=%0d bypass_amo=%0d",
				perf_response_cache_hit_load_count,
				perf_response_fill_critical_count,
				perf_response_bypass_load_count,
				perf_response_bypass_amo_count);
			$display("[PERF-DCACHE-FAST] hit_load=%0d",
				perf_fast_load_hit_count);
		end
	end
`endif

endmodule : dcache
