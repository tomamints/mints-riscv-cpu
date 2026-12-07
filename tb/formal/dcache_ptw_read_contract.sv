import eei::*;

// The earlier requester may enqueue physical RAM stores. A page-table
// request is an aligned read, possibly ordered by its effective PBMT.
module dcache_ptw_read_contract (
    input logic clk, rst, valid, write, force_uncached, mem_ready, mem_rvalid,
    input logic [RAM_ADDR_WIDTH-1:0] ram_beat,
    input UInt64 wdata, reply,
    input logic [7:0] cut_flags,
    input logic [3:0][63:0] cut_tags,
    input logic [2:0][63:0] cut_data,
    output logic invariant, saw_drain, saw_hit, saw_miss, saw_uncached
);
    core_data_if cpu(), mem();
    assign cpu.valid = valid;
    assign cpu.wen = write;
    assign cpu.is_amo = 0;
    assign cpu.aq = 0;
    assign cpu.rl = 0;
    assign cpu.amoop = AMOOp'(0);
    assign cpu.addr = MMAP_RAM_BEGIN + (Addr'(ram_beat) << 3);
    assign cpu.wdata = wdata;
    assign cpu.wmask = write ? 8'hff : 8'h0;
    assign cpu.funct3 = 3'b011;
    assign cpu.fast_load_req = 0;
    assign cpu.fast_load_addr = 0;
    assign cpu.fast_load_funct3 = 0;
    assign cpu.fast_store_req = 0;
    assign cpu.fast_store_addr = 0;
    assign mem.ready = mem_ready;
    assign mem.rvalid = mem_rvalid;
    assign mem.rdata = reply;

    dcache #(.LINE_COUNT(512), .STORE_BUFFER_DEPTH(8), .WRITE_BACK(0), .DATA_RAM_STYLE(0), .LINE_BYTES(64)) dut (
        .clk(clk), .rst(rst), .invalidate(1'b0), .force_uncached(force_uncached), .cbo_invalidate(1'b0),
        .cpu(cpu), .mem(mem), .cut_flags(cut_flags), .cut_tags(cut_tags), .cut_data(cut_data),
        .invariant(invariant), .saw_drain(saw_drain), .saw_hit(saw_hit),
        .saw_miss(saw_miss), .saw_uncached(saw_uncached)
    );
endmodule
