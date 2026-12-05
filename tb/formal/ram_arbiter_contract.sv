import eei::*;

module ram_arbiter_contract (
    input logic clk, rst, hold_dma,
    input logic cpu_valid, dma_valid, cpu_write, dma_write,
    input Addr cpu_addr, dma_addr,
    input logic [MEMBUS_DATA_WIDTH-1:0] cpu_data, dma_data, ram_data,
    input logic [MEMBUS_DATA_WIDTH/8-1:0] cpu_mask, dma_mask,
    input logic ram_ready, ram_response,
    output logic invariant, saw_both_masters
);
    Membus cpu(), dma(), ram();
    wire observed_busy, observed_owner_cpu, observed_legal;
    ram_arbiter_cpu_prio dut (
        .clk(clk), .rst(rst), .hold_dma(hold_dma), .cpu(cpu), .dma(dma), .out(ram),
        .formal_busy(observed_busy), .formal_owner_cpu(observed_owner_cpu), .formal_legal(observed_legal)
    );
    assign cpu.valid = cpu_valid;
    assign cpu.wen = cpu_write;
    assign cpu.addr = cpu_addr;
    assign cpu.wdata = cpu_data;
    assign cpu.wmask = cpu_mask;
    assign dma.valid = dma_valid;
    assign dma.wen = dma_write;
    assign dma.addr = dma_addr;
    assign dma.wdata = dma_data;
    assign dma.wmask = dma_mask;
    assign ram.ready = ram_ready;
    assign ram.rvalid = ram_response;
    assign ram.rdata = ram_data;

    logic saw_reset = 1'b0;
    logic busy, saved_cpu, seen_cpu, seen_dma;
    wire issue_cpu = !busy && cpu_valid;
    wire issue_dma = !busy && !cpu_valid && dma_valid && !hold_dma;
    wire reply_cpu = busy && ram_response && saved_cpu;
    wire reply_dma = busy && ram_response && !saved_cpu;
    always_ff @(posedge clk or negedge rst)
        if (!rst) saw_reset <= 1'b1;

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            busy <= 0;
            saved_cpu <= 1;
            seen_cpu <= 0;
            seen_dma <= 0;
        end else begin
            if (ram_ready && (issue_cpu || issue_dma)) begin
                busy <= 1;
                saved_cpu <= issue_cpu;
            end else if (busy && ram_response) busy <= 0;
            if (reply_cpu) seen_cpu <= 1;
            if (reply_dma) seen_dma <= 1;
        end
    end

    // Exactly one transaction may be in flight. Ownership is assigned at
    // the accepted request, not from later arbitration or hold changes.
    assign invariant = !saw_reset || (
        observed_legal && observed_busy == busy && observed_owner_cpu == saved_cpu &&
        ram.valid == (issue_cpu || issue_dma) &&
        cpu.ready == (issue_cpu && ram_ready) &&
        dma.ready == (issue_dma && ram_ready) &&
        (!issue_cpu || {ram.addr, ram.wen, ram.wdata, ram.wmask} ==
                      {cpu_addr, cpu_write, cpu_data, cpu_mask}) &&
        (!issue_dma || {ram.addr, ram.wen, ram.wdata, ram.wmask} ==
                      {dma_addr, dma_write, dma_data, dma_mask}) &&
        cpu.rvalid == reply_cpu && dma.rvalid == reply_dma &&
        (!reply_cpu || cpu.rdata == ram_data) && (!reply_dma || dma.rdata == ram_data)
    );
    assign saw_both_masters = saw_reset && seen_cpu && seen_dma;
endmodule
