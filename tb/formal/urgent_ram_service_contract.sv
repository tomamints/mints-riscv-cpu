import eei::*;

module urgent_ram_service_contract (
    input logic clk, start, fetch_offer, dma_offer, dma_write,
    input logic write_request, raise_priority_with_fence, hold_dma_write,
    input logic allow_ready, allow_reply,
    input logic [RAM_ADDR_WIDTH-1:0] data_beat, fetch_beat, dma_beat,
    input UIntX write_data, response_data,
    input logic [7:0] write_mask,
    output logic bad, saw_queued_fetch_and_dma, saw_data_write
);
    logic rst = 1'b0;
    always_ff @(posedge clk) rst <= 1'b1;

    Membus instruction(), data(), dma(), ram();
    typedef enum logic [1:0] {Idle, Offer, Await, Done} Stage;
    Stage stage;
    logic [4:0] elapsed;
    Addr offset;
    logic write_q, fence_q;
    UIntX payload;
    logic [7:0] mask;
    logic cpu_ram_accept;
    wire d_accept = data.valid && data.ready;
    wire i_accept = instruction.valid && instruction.ready;
    wire dma_accept = dma.valid && dma.ready;
    wire ram_accept = ram.valid && ram.ready;

    assign instruction.valid = fetch_offer;
    assign instruction.addr = MMAP_RAM_BEGIN + (Addr'(fetch_beat) << 3);
    assign instruction.wen = 0;
    assign instruction.wdata = '0;
    assign instruction.wmask = '0;
    assign dma.valid = dma_offer;
    assign dma.addr = Addr'(dma_beat) << 3;
    assign dma.wen = dma_write;
    assign dma.wdata = write_data;
    assign dma.wmask = write_mask;
    assign data.valid = stage == Offer;
    assign data.addr = MMAP_RAM_BEGIN + offset;
    assign data.wen = write_q;
    assign data.wdata = payload;
    assign data.wmask = mask;

    urgent_ram_service_path path (
        .clk(clk), .rst(rst), .d_membus_low_priority(fence_q), .fence_drain(fence_q),
        .amou_master_is_sc(1'b0), .amou_hold_dma_zaamo_write(hold_dma_write),
        .i_membus(instruction), .d_membus(data), .dma_ram_membus(dma),
        .arb_ram_membus(ram), .cpu_ram_accept(cpu_ram_accept)
    );

    // Abstract one-outstanding RAM. Ready arrives within four clocks
    // of a held offer on an idle RAM. Each reply follows in 1..4 clocks.
    logic busy;
    logic [1:0] ready_age, reply_age;
    assign ram.ready = !busy && (allow_ready || &ready_age);
    assign ram.rvalid = busy && (allow_reply || &reply_age);
    assign ram.rdata = response_data;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            busy <= 0;
            ready_age <= 0;
            reply_age <= 0;
        end else begin
            if (ram_accept) busy <= 1;
            else if (ram.rvalid) busy <= 0;
            ready_age <= ram.valid && !busy && !ram.ready ? ready_age + 1'b1 : 2'b0;
            reply_age <= busy && !ram.rvalid ? reply_age + 1'b1 : 2'b0;
        end
    end

    // This observer tracks only handshakes, not any internal FSM or tag.
    logic fetch_pending, fetched_before_d, dma_during_d, d_sent, wrote;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            stage <= Idle;
            elapsed <= 0;
            offset <= '0;
            write_q <= 0;
            fence_q <= 0;
            payload <= '0;
            mask <= '0;
            fetch_pending <= 0;
            fetched_before_d <= 0;
            dma_during_d <= 0;
            d_sent <= 0;
            wrote <= 0;
        end else begin
            if (i_accept) fetch_pending <= 1;
            else if (instruction.rvalid) fetch_pending <= 0;
            if ((stage == Offer || stage == Await) && elapsed != 31) elapsed <= elapsed + 1'b1;
            case (stage)
                Idle: if (start) begin
                    offset <= Addr'(data_beat) << 3;
                    write_q <= write_request;
                    fence_q <= raise_priority_with_fence;
                    payload <= write_data;
                    mask <= write_mask;
                    fetched_before_d <= fetch_pending || i_accept;
                    stage <= Offer;
                end
                Offer: if (d_accept) stage <= Await;
                Await: begin
                    if (cpu_ram_accept) begin
                        d_sent <= 1;
                        wrote <= ram.wen;
                    end
                    if (data.rvalid) stage <= Done;
                end
                default: ;
            endcase
            if ((stage == Offer || stage == Await || (stage == Idle && start)) && dma_accept)
                dma_during_d <= 1;
        end
    end

    // An older fetch can hold the single MMIO slot. No new fetch may
    // claim it before the urgent request. At most one RAM request and
    // exactly its response belong to the urgent request while it owns it.
    // Budget permits a DMA reply before the older fetch, and another
    // DMA grant in the cycle the empty MMIO slot captures the data offer.
    assign bad = rst && !(
        ((stage != Offer && stage != Await) || elapsed < 28) &&
        (stage != Offer || !i_accept) &&
        (stage != Await || !i_accept) &&
        (stage != Await || !cpu_ram_accept ||
            (!d_sent && ram_accept && !dma_accept && ram.addr == offset &&
             ram.wen == write_q && (!write_q || (ram.wdata == payload && ram.wmask == mask)))) &&
        (!data.rvalid || (stage == Await && d_sent && ram.rvalid &&
                         !instruction.rvalid && !dma.rvalid && data.rdata == response_data)) &&
        (stage != Done || (d_sent && wrote == write_q))
    );
    assign saw_queued_fetch_and_dma = rst && stage == Done && !write_q && fetched_before_d && dma_during_d;
    assign saw_data_write = rst && stage == Done && wrote && fence_q;
endmodule
