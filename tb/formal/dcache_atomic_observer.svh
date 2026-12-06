    // Scoped to the write-through discovery D-cache with no cache flush,
    // reset or fast-path request during the transaction. The service that
    // drives mem.ready/rvalid is checked separately from this component.
    wire observe_common = rst && !invalidate && !flush_active && !rsp_valid_q;
    wire observe_idle = observe_common && state == Idle && cpu.valid && cpu.is_amo &&
                        store_buffer_count <= STORE_BUFFER_COUNT_WIDTH'(STORE_BUFFER_DEPTH);
    wire observe_drain = observe_idle && store_buffer_count != 0;
    wire observe_accept = observe_idle && store_buffer_count == 0;
    wire observe_issue = observe_common && state == BypassReq && saved_is_amo && store_buffer_count == 0;
    wire observe_wait = observe_common && state == BypassWait && saved_is_amo && store_buffer_count == 0;

    typedef struct packed {
        Addr address;
        UInt64 data;
        logic [7:0] mask;
        logic write, atomic, acquire, release_bit;
        AMOOp op;
        logic [2:0] funct;
    } RequestObservation;
    wire RequestObservation cpu_request = {cpu.addr, cpu.wdata, cpu.wmask,
        cpu.wen, cpu.is_amo, cpu.aq, cpu.rl, cpu.amoop, cpu.funct3};
    wire RequestObservation mem_request = {mem.addr, mem.wdata, mem.wmask,
        mem.wen, mem.is_amo, mem.aq, mem.rl, mem.amoop, mem.funct3};
    wire RequestObservation saved_request = {saved_addr, saved_wdata, saved_wmask,
        saved_wen, saved_is_amo, saved_aq, saved_rl, saved_amoop, saved_funct3};

    logic check_step, check_saved, expected_response;
    State expected_state;
    logic [STORE_BUFFER_COUNT_WIDTH-1:0] expected_count;
    logic [STORE_BUFFER_INDEX_WIDTH-1:0] expected_head;
    RequestObservation expected_request;
    UInt64 expected_data;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            check_step <= 0;
            check_saved <= 0;
            expected_response <= 0;
            expected_state <= Idle;
            expected_count <= 0;
            expected_head <= 0;
            expected_request <= '0;
            expected_data <= '0;
        end else begin
            check_step <= observe_idle || observe_issue || observe_wait;
            check_saved <= observe_accept || observe_issue;
            expected_response <= observe_wait && mem.rvalid;
            expected_data <= mem.rdata;
            expected_request <= observe_accept ? cpu_request : saved_request;
            expected_count <= store_buffer_count - STORE_BUFFER_COUNT_WIDTH'(observe_drain && mem.ready);
            expected_head <= store_buffer_head + STORE_BUFFER_INDEX_WIDTH'(observe_drain && mem.ready);
            if (observe_drain) expected_state <= Idle;
            else if (observe_accept || observe_issue) expected_state <= mem.ready ? BypassWait : BypassReq;
            else if (observe_wait) expected_state <= mem.rvalid ? Response : BypassWait;
        end
    end

    assign invariant = (!observe_drain || (!cpu.ready && mem.valid && mem.wen && !mem.is_amo && !mem_low_priority &&
                            mem.addr == store_buffer_addr[store_buffer_head] &&
                            mem.wmask == store_buffer_wmask[store_buffer_head] &&
                            mem.wdata == store_buffer_wdata[store_buffer_head])) &&
                       (!observe_accept || (cpu.ready && mem.valid && mem_request == cpu_request)) &&
                       (!observe_issue || (!cpu.ready && mem.valid && mem_request == saved_request)) &&
                       (!observe_wait || (!cpu.ready && !mem.valid)) &&
                       (!check_step || (state == expected_state && store_buffer_count == expected_count &&
                            store_buffer_head == expected_head && cpu.rvalid == expected_response &&
                            (!check_saved || saved_request == expected_request) &&
                            (!expected_response || cpu.rdata == expected_data)));

    assign saw_full_drain = observe_drain && store_buffer_count == STORE_BUFFER_COUNT_WIDTH'(STORE_BUFFER_DEPTH) &&
                            mem.valid && mem.ready;
    assign saw_held_atomic = observe_issue && mem.valid && !mem.ready;
    assign saw_reply = rst && state == Response && saved_is_amo && cpu.rvalid;
