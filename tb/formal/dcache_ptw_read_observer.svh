    // Check a live transition at every in-scope binary state. A refill has
    // at most eight beats. A held read that cannot hit drains at most eight
    // stores once idle. Downstream request/reply waits are separate cuts.
    wire scope = rst && !invalidate && !flush_active;
    wire present = scope && state == Idle && !rsp_valid_q && cpu.valid && !cpu.wen && !cpu.is_amo &&
                   cpu.addr[2:0] == 0 && cpu_ram_access &&
                   store_buffer_count <= STORE_BUFFER_COUNT_WIDTH'(STORE_BUFFER_DEPTH);
    wire hit = present && cpu_cacheable && cache_hit &&
               (store_buffer_count == 0 || !cpu_store_buffer_overlap);
    wire drain = present && !hit && store_buffer_count != 0;
    wire miss = present && !hit && !drain && cpu_cacheable;
    wire bypass = present && !hit && !drain && !cpu_cacheable;

    wire fill_req = scope && state == LoadFillReq;
    wire fill_wait = scope && state == LoadFillWait;
    wire bypass_req = scope && state == BypassReq && !saved_wen;
    wire bypass_wait = scope && state == BypassWait && !saved_wen;
    wire response = scope && state == Response;
    wire last_word = fill_count == FILL_COUNT_WIDTH'(WORDS_PER_LINE - 1);
    wire critical = fill_next_word == fill_response_word;

    logic step, dequeue, retain_count, record_fill, advance_fill, check_saved, expect_data, prior_hit;
    State expected_state;
    logic [STORE_BUFFER_COUNT_WIDTH-1:0] expected_count;
    logic [STORE_BUFFER_INDEX_WIDTH-1:0] expected_head;
    logic [FILL_COUNT_WIDTH-1:0] expected_fill_count;
    logic [WORD_OFFSET_WIDTH-1:0] expected_word, expected_critical;
    Addr expected_address, expected_line;
    UInt64 expected_data_value;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            step <= 0;
            prior_hit <= 0;
            dequeue <= 0;
            retain_count <= 0;
            record_fill <= 0;
            advance_fill <= 0;
            check_saved <= 0;
            expect_data <= 0;
            expected_state <= Idle;
            expected_count <= 0;
            expected_head <= 0;
            expected_fill_count <= 0;
            expected_word <= 0;
            expected_critical <= 0;
            expected_address <= 0;
            expected_line <= 0;
            expected_data_value <= 0;
        end else begin
            prior_hit <= hit;
            step <= hit || drain || miss || bypass || fill_req || fill_wait ||
                    bypass_req || bypass_wait || response;
            dequeue <= drain;
            retain_count <= drain || miss || bypass || fill_req || fill_wait || bypass_req || bypass_wait;
            expected_count <= store_buffer_count - STORE_BUFFER_COUNT_WIDTH'(drain && mem.ready);
            expected_head <= store_buffer_head + STORE_BUFFER_INDEX_WIDTH'(drain && mem.ready);
            record_fill <= miss;
            advance_fill <= fill_req || (fill_wait && (!mem.rvalid || !last_word));
            expected_fill_count <= miss ? '0 :
                fill_count + FILL_COUNT_WIDTH'(fill_wait && mem.rvalid && !last_word);
            expected_word <= miss ? cpu_word_offset :
                fill_next_word + WORD_OFFSET_WIDTH'(fill_wait && mem.rvalid && !last_word);
            expected_critical <= miss ? cpu_word_offset : fill_response_word;
            expected_line <= miss ? cpu_line_addr : fill_line_addr;
            check_saved <= bypass || bypass_req;
            expected_address <= bypass ? cpu.addr : saved_addr;
            expect_data <= hit || (fill_wait && critical && mem.rvalid) || (bypass_wait && mem.rvalid);
            expected_data_value <= hit ? data_rd_hit_word : mem.rdata;
            if (hit) expected_state <= Response;
            else if (drain || response) expected_state <= Idle;
            else if (miss) expected_state <= LoadFillReq;
            else if (bypass || bypass_req) expected_state <= mem.ready ? BypassWait : BypassReq;
            else if (bypass_wait) expected_state <= mem.rvalid ? Response : BypassWait;
            else if (fill_req) expected_state <= mem.ready ? LoadFillWait : LoadFillReq;
            else if (fill_wait) expected_state <= !mem.rvalid ? LoadFillWait : last_word ? Idle : LoadFillReq;
        end
    end

    assign invariant =
        (!hit || (cpu.ready && !mem.valid)) &&
        (!drain || (!cpu.ready && mem.valid && mem.wen && !mem.is_amo && !mem_low_priority &&
                    mem.addr == store_buffer_addr[store_buffer_head])) &&
        (!miss || (cpu.ready && !mem.valid)) &&
        (!bypass || (cpu.ready && mem.valid && !mem.wen && !mem.is_amo && !mem_low_priority &&
                     mem.addr == cpu.addr)) &&
        (!fill_req || (!cpu.ready && mem.valid && !mem.wen && !mem.is_amo && !mem_low_priority &&
                       mem.addr == fill_line_addr + (Addr'(fill_next_word) << 3))) &&
        (!(fill_wait || bypass_wait) || (!cpu.ready && !mem.valid)) &&
        (!bypass_req || (!cpu.ready && mem.valid && !mem.wen && !mem_low_priority && mem.addr == saved_addr)) &&
        (!step || (state == expected_state && cpu.rvalid == expect_data &&
                   (!expect_data || cpu.rdata == expected_data_value))) &&
        (!retain_count || store_buffer_count == expected_count) &&
        (!dequeue || store_buffer_head == expected_head) &&
        (!check_saved || (saved_addr == expected_address && !saved_wen)) &&
        (!(record_fill || advance_fill) ||
            (fill_line_addr == expected_line && fill_count == expected_fill_count &&
             fill_next_word == expected_word && fill_response_word == expected_critical));

    assign saw_drain = drain && mem.ready;
    assign saw_hit = scope && prior_hit && state == Response && cpu.rvalid;
    assign saw_miss = fill_req && mem.ready;
    assign saw_uncached = scope && state == Response && cpu.rvalid && saved_force_uncached && !saved_is_amo;
