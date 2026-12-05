import eei::*;

module lrsc_progress_contract (
    input logic clk, word_op, high_word,
    input logic [RAM_ADDR_WIDTH-1:0] target_beat, fetch_beat, dma_beat,
    input logic fetch_offer, dma_offer, dma_write, allow_ready, allow_reply,
    input logic [1:0] intervening_cycles,
    input UIntX operand, ram_read_data,
    output logic bad, saw_contended_word, saw_contended_doubleword
);
    logic rst = 1'b0;
    always_ff @(posedge clk) rst <= 1'b1;

    // Start one LR/SC pair after reset. The address, data and width are
    // symbolic but stable within the pair, and no other CPU data operation
    // or reservation-clearing event is supplied. Fetch and DMA remain live.
    typedef enum logic [2:0] {Start, IssueLR, WaitLR, Gap, IssueSC, WaitSC, Done} Stage;
    Stage stage;
    Addr target;
    UIntX write_data;
    logic use_word;
    logic [1:0] gap_left;
    logic [6:0] elapsed;
    core_data_if requester();
    Membus instruction(), dma(), ram();
    assign requester.valid = stage == IssueLR || stage == IssueSC;
    assign requester.is_amo = 1'b1;
    assign requester.amoop = stage == IssueSC ? SC : LR;
    assign requester.addr = target;
    assign requester.funct3 = use_word ? 3'b010 : 3'b011;
    assign requester.wen = stage == IssueSC;
    assign requester.wdata = write_data;
    wire [7:0] target_mask = use_word ? (target[2] ? 8'hf0 : 8'h0f) : 8'hff;
    assign requester.wmask = target_mask;
    assign requester.aq = stage == IssueLR;
    assign requester.rl = stage == IssueSC;
    assign requester.fast_load_req = 1'b0;
    assign requester.fast_load_addr = 0;
    assign requester.fast_load_funct3 = 0;
    assign requester.fast_store_req = 1'b0;
    assign requester.fast_store_addr = 0;

    function automatic Addr beat_offset(input logic [RAM_ADDR_WIDTH-1:0] beat);
        return Addr'(beat) << 3;
    endfunction
    wire Addr target_offset = target - MMAP_RAM_BEGIN;

    assign instruction.valid = fetch_offer;
    assign instruction.addr = MMAP_RAM_BEGIN + beat_offset(fetch_beat);
    assign instruction.wen = 1'b0;
    assign instruction.wdata = 0;
    assign instruction.wmask = 0;

    // Same-beat DMA reads are legal. DMA writes can be to any other beat in
    // the configured RAM window, including its immediate neighbors.
    assign dma.valid = dma_offer && (!dma_write || beat_offset(dma_beat) != (target_offset & ~Addr'(7)));
    assign dma.addr = beat_offset(dma_beat);
    assign dma.wen = dma_write;
    assign dma.wdata = operand;
    assign dma.wmask = 8'hff;

    wire cpu_ram_fire, data_mmio_fire, reservation, sc_handoff;
    lrsc_progress_path path (
        .clk(clk), .rst(rst), .upstream(requester), .i_membus(instruction),
        .dma_ram_membus(dma), .arb_ram_membus(ram),
        .reservation(reservation), .cpu_ram_fire(cpu_ram_fire),
        .data_mmio_fire(data_mmio_fire), .sc_handoff(sc_handoff)
    );

    // Protocol model: at most one outstanding. While a request is offered
    // continuously, RAM must accept within four clocks. An accepted
    // request gets a response on one of the following four clocks.
    logic outstanding;
    logic [1:0] ready_wait, reply_wait;
    assign ram.ready = !outstanding && (allow_ready || &ready_wait);
    assign ram.rvalid = outstanding && (allow_reply || &reply_wait);
    assign ram.rdata = ram_read_data;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            outstanding <= 0;
            ready_wait <= 0;
            reply_wait <= 0;
        end else begin
            if (!outstanding && ram.valid && ram.ready) outstanding <= 1;
            else if (ram.rvalid) outstanding <= 0;
            ready_wait <= !outstanding && ram.valid && !ram.ready ? ready_wait + 1'b1 : 2'b00;
            reply_wait <= outstanding && !ram.rvalid ? reply_wait + 1'b1 : 2'b00;
        end
    end

    logic saw_reset = 1'b0;
    always_ff @(posedge clk or negedge rst)
        if (!rst) saw_reset <= 1'b1;

    logic [1:0] data_requests, writes;
    logic saw_dma, saw_fetch, saw_wait, saw_reservation, good_sc;
    wire lr_accept = stage == IssueLR && requester.ready;
    wire sc_accept = stage == IssueSC && requester.ready;
    wire dma_grant = dma.valid && dma.ready;
    wire cpu_write = cpu_ram_fire && ram.wen;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            stage <= Start;
            target <= 0;
            write_data <= 0;
            use_word <= 0;
            gap_left <= 0;
            elapsed <= 0;
            data_requests <= 0;
            writes <= 0;
            saw_dma <= 0;
            saw_fetch <= 0;
            saw_wait <= 0;
            saw_reservation <= 0;
            good_sc <= 0;
        end else begin
            if (elapsed != 127) elapsed <= elapsed + 1'b1;
            if (data_mmio_fire && data_requests != 3) data_requests <= data_requests + 1'b1;
            if (cpu_write && writes != 3) writes <= writes + 1'b1;
            if (stage != Start && stage != Done) begin
                if (dma_grant && dma.wen) saw_dma <= 1;
                if (instruction.valid && instruction.ready) saw_fetch <= 1;
                if ((ram.valid && !ram.ready) || (outstanding && !ram.rvalid)) saw_wait <= 1;
            end
            case (stage)
                Start: begin
                    target <= MMAP_RAM_BEGIN + beat_offset(target_beat) + (word_op && high_word ? Addr'(4) : Addr'(0));
                    use_word <= word_op;
                    write_data <= operand;
                    gap_left <= intervening_cycles;
                    stage <= IssueLR;
                end
                IssueLR: if (lr_accept) stage <= WaitLR;
                WaitLR: if (requester.rvalid) begin
                    saw_reservation <= reservation;
                    stage <= Gap;
                end
                Gap: if (gap_left == 0) stage <= IssueSC;
                     else gap_left <= gap_left - 1'b1;
                IssueSC: if (sc_accept) stage <= WaitSC;
                WaitSC: if (requester.rvalid) begin
                    good_sc <= requester.rdata == 0;
                    stage <= Done;
                end
                default: ;
            endcase
        end
    end

    // A successful SC is not sufficient if no write actually reached RAM.
    // Count the actual handoffs and check the one committed RAM request.
    assign bad = saw_reset && !(
        (elapsed < 56 || stage == Done) &&
        (data_requests <= 2 && writes <= 1) &&
        !(sc_handoff && dma_grant) &&
        (!cpu_write || (stage == WaitSC && ram.addr == target_offset &&
                         ram.wmask == target_mask && ram.wdata == write_data)) &&
        (stage != Done || (good_sc && saw_reservation && !reservation &&
                          data_requests == 2 && writes == 1))
    );
    wire contended = stage == Done && saw_dma && saw_fetch && saw_wait && good_sc && writes == 1;
    assign saw_contended_word = saw_reset && contended && use_word && target[2];
    assign saw_contended_doubleword = saw_reset && contended && !use_word;
endmodule
