import eei::*;

module lrsc_reservation_contract (
    input logic clk, rst, request, is_sc, word_op, reservation_clear,
    input Addr requested_addr, dma_addr,
    input UIntX operand, memory_data,
    input logic dma_write_fire, memory_ready, memory_reply,
    output logic invariant, saw_preserve_and_clear
);
    core_data_if upstream();
    Membus memory();
    wire reservation, idle;
    wire Addr reserved_addr;

    assign upstream.valid = request;
    assign upstream.is_amo = 1;
    assign upstream.amoop = is_sc ? SC : LR;
    assign upstream.addr = word_op ? {requested_addr[XLEN-1:2], 2'b0} : {requested_addr[XLEN-1:3], 3'b0};
    assign upstream.funct3 = word_op ? 3'b010 : 3'b011;
    assign upstream.wen = is_sc;
    assign upstream.wdata = operand;
    assign upstream.wmask = word_op ? (upstream.addr[2] ? 8'hf0 : 8'h0f) : 8'hff;
    assign upstream.aq = 0;
    assign upstream.rl = 0;
    assign upstream.fast_load_req = 0;
    assign upstream.fast_load_addr = 0;
    assign upstream.fast_load_funct3 = 0;
    assign upstream.fast_store_req = 0;
    assign upstream.fast_store_addr = 0;
    assign memory.ready = memory_ready;
    assign memory.rvalid = memory_reply;
    assign memory.rdata = memory_data;
    amounit dut (
        .clk(clk), .rst(rst), .reservation_clear(reservation_clear),
        .dma_write_fire(dma_write_fire), .dma_write_addr(dma_addr),
        .reservation_valid(reservation), .slave(upstream), .slave_low_priority(1'b0),
        .master(memory), .idle(idle), .formal_reserved_addr(reserved_addr)
    );

    wire same_beat = dma_addr[XLEN-1:3] == reserved_addr[XLEN-1:3];
    // Flipping the low beat bit selects one immediate neighbor without
    // wrapping at the end of the address space.
    wire paired_neighbor = dma_addr[XLEN-1:3] == (reserved_addr[XLEN-1:3] ^ 61'd1);
    wire cancel = reservation_clear || (dma_write_fire && same_beat);
    logic saw_reset = 1'b0;
    logic must_clear, must_keep, keep_from_neighbor, clear_from_overlap, preserved, cleared;
    always_ff @(posedge clk or negedge rst)
        if (!rst) saw_reset <= 1'b1;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            must_clear <= 0;
            must_keep <= 0;
            keep_from_neighbor <= 0;
            clear_from_overlap <= 0;
            preserved <= 0;
            cleared <= 0;
        end else begin
            must_clear <= cancel;
            must_keep <= reservation && idle && !request && !cancel;
            keep_from_neighbor <= reservation && idle && !request && !cancel && dma_write_fire && paired_neighbor;
            clear_from_overlap <= reservation && dma_write_fire && same_beat;
            if (keep_from_neighbor && reservation) preserved <= 1;
            if (preserved && clear_from_overlap && !reservation) cleared <= 1;
        end
    end
    assign invariant = !saw_reset || ((!must_clear || !reservation) && (!must_keep || reservation));
    assign saw_preserve_and_clear = saw_reset && preserved && cleared;
endmodule
