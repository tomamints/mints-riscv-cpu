import eei::*;

module zaamo_bus_contract (
    input logic clk, rst, request, word_op,
    input AMOOp requested_op,
    input Addr requested_addr, dma_addr,
    input UIntX operand, memory_data, dma_data,
    input logic dma_valid, dma_write, memory_ready, memory_reply,
    output logic invariant, saw_protected_write
);
    core_data_if upstream();
    Membus cpu(), dma(), ram();
    wire between, active, allowed_state, hold_dma, arbiter_legal;
    wire Addr saved_addr;
    wire dma_fire = dma.valid && dma.ready && dma.wen;
    wire is_allowed = requested_op inside {ADD, SWAP, XOR, AND, OR, MIN, MAX, MINU, MAXU};
    assign upstream.valid = request && is_allowed;
    assign upstream.is_amo = 1;
    assign upstream.amoop = requested_op;
    assign upstream.addr = word_op ? {requested_addr[XLEN-1:2], 2'b0} : {requested_addr[XLEN-1:3], 3'b0};
    assign upstream.funct3 = word_op ? 3'b010 : 3'b011;
    assign upstream.wen = 1;
    assign upstream.wdata = operand;
    assign upstream.wmask = word_op ? (upstream.addr[2] ? 8'hf0 : 8'h0f) : 8'hff;
    assign upstream.aq = 0;
    assign upstream.rl = 0;
    assign upstream.fast_load_req = 0;
    assign upstream.fast_load_addr = 0;
    assign upstream.fast_load_funct3 = 0;
    assign upstream.fast_store_req = 0;
    assign upstream.fast_store_addr = 0;
    assign dma.valid = dma_valid;
    assign dma.wen = dma_write;
    assign dma.addr = {dma_addr[XLEN-1:3], 3'b0};
    assign dma.wdata = dma_data;
    assign dma.wmask = 8'hff;
    assign ram.ready = memory_ready;
    assign ram.rvalid = memory_reply;
    assign ram.rdata = memory_data;

    amounit atomic (
        .clk(clk), .rst(rst), .reservation_clear(1'b0),
        .dma_write_fire(dma_fire), .dma_write_addr(dma.addr),
        .hold_dma_zaamo_write(hold_dma), .slave(upstream), .slave_low_priority(1'b0), .master(cpu),
        .formal_between(between), .formal_active(active),
        .formal_zaamo_state(allowed_state), .formal_saved_addr(saved_addr)
    );
    // The Zaamo part of the top-level hold connection, without the SC
    // term or MMIO staging. Backpressure and responses remain symbolic.
    ram_arbiter_cpu_prio dut (
        .clk(clk), .rst(rst), .hold_dma(hold_dma && dma.wen), .cpu(cpu), .dma(dma), .out(ram),
        .formal_legal(arbiter_legal)
    );

    wire open_read = cpu.valid && cpu.ready && !cpu.wen;
    wire close_write = cpu.valid && cpu.ready && cpu.wen;
    logic saw_reset = 1'b0;
    logic open_window, blocked, completed, owns_request;
    Addr accepted_addr;
    logic [XLEN-1:3] captured_beat;
    wire is_competing = dma.valid && dma.wen && dma.addr[XLEN-1:3] == captured_beat;
    always_ff @(posedge clk or negedge rst)
        if (!rst) saw_reset <= 1'b1;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            open_window <= 0;
            blocked <= 0;
            completed <= 0;
            captured_beat <= 0;
            owns_request <= 0;
            accepted_addr <= 0;
        end else begin
            // Keep the pre-read request as part of the inductive invariant.
            // The CPU can hand a request over before RAM is ready.
            if (upstream.ready) begin
                owns_request <= upstream.valid;
                if (upstream.valid) accepted_addr <= upstream.addr;
            end
            if (open_read) begin
                open_window <= 1;
                blocked <= 0;
                captured_beat <= cpu.addr[XLEN-1:3];
            end else if (close_write) begin
                open_window <= 0;
                if (blocked) completed <= 1;
            end else if (open_window && is_competing && !dma_fire)
                blocked <= 1;
        end
    end

    assign invariant = !saw_reset || (
        allowed_state && arbiter_legal && active == owns_request &&
        saved_addr == accepted_addr && between == open_window &&
        (!open_window || (owns_request && saved_addr[XLEN-1:3] == captured_beat)) &&
        !(open_window && is_competing && dma_fire) &&
        (!close_write || (open_window && cpu.addr[XLEN-1:3] == captured_beat))
    );
    assign saw_protected_write = saw_reset && completed;
endmodule
