import eei::*;

module dcache_atomic_contract (
    input logic clk, rst, valid, write, is_amo, acquire, release_bit, mem_ready, mem_rvalid,
    input logic [RAM_ADDR_WIDTH-1:0] ram_beat,
    input logic upper_word, word_op,
    input UInt64 wdata, reply,
    input logic [7:0] cut_flags,
    input logic [3:0][63:0] cut_tags,
    input logic [2:0][63:0] cut_data,
    output logic invariant, saw_full_drain, saw_held_atomic, saw_reply
);
    core_data_if cpu(), mem();
    assign cpu.valid = valid;
    assign cpu.wen = write;
    assign cpu.is_amo = is_amo;
    assign cpu.aq = acquire;
    assign cpu.rl = release_bit;
    assign cpu.amoop = write ? SC : LR;
    assign cpu.addr = MMAP_RAM_BEGIN + (Addr'(ram_beat) << 3) + Addr'(word_op && upper_word ? 4 : 0);
    assign cpu.wdata = wdata;
    assign cpu.wmask = word_op ? (upper_word ? 8'hf0 : 8'h0f) : 8'hff;
    assign cpu.funct3 = word_op ? 3'b010 : 3'b011;
    assign cpu.fast_load_req = 0;
    assign cpu.fast_load_addr = 0;
    assign cpu.fast_load_funct3 = 0;
    assign cpu.fast_store_req = 0;
    assign cpu.fast_store_addr = 0;

    assign mem.ready = mem_ready;
    assign mem.rvalid = mem_rvalid;
    assign mem.rdata = reply;

    dcache #(.LINE_COUNT(512), .STORE_BUFFER_DEPTH(8), .WRITE_BACK(0), .DATA_RAM_STYLE(0), .LINE_BYTES(64)) dut (
        .clk(clk), .rst(rst), .invalidate(1'b0), .force_uncached(1'b0), .cbo_invalidate(1'b0),
        .cpu(cpu), .mem(mem), .cut_flags(cut_flags), .cut_tags(cut_tags), .cut_data(cut_data),
        .invariant(invariant), .saw_full_drain(saw_full_drain),
        .saw_held_atomic(saw_held_atomic), .saw_reply(saw_reply)
    );
endmodule
