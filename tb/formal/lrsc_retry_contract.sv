import eei::*;

// Follow a fresh LR after one actual DMA write invalidates an earlier
// reservation. Exercise the same bus with no overlap as a control.
module lrsc_retry_contract (
    input logic clk, inject_overlap, word_op, high_word,
    input logic [RAM_ADDR_WIDTH-1:0] target_beat, fetch_beat, dma_beat,
    input logic fetch_offer, dma_offer, dma_write, allow_ready, allow_reply,
    input logic [1:0] intervening_cycles,
    input UIntX initial_data, interference_data, operand,
    output logic bad, saw_retry, saw_first_try
);
    logic rst = 1'b0;
    always_ff @(posedge clk) rst <= 1'b1;

    typedef enum logic [3:0] {Start, OfferLR, WaitLR, WaitDMA, Gap, OfferSC, WaitSC, Done} Phase;
    Phase phase, last_phase;
    logic [4:0] phase_age;
    logic overlap, word_width, retried;
    logic [1:0] gap_left, gap_setting;
    Addr target;
    UIntX sc_data, dma_data, current_value, read_snapshot;
    wire [7:0] target_mask = word_width ? (target[2] ? 8'hf0 : 8'h0f) : 8'hff;
    wire Addr target_beat_offset = (target - MMAP_RAM_BEGIN) & ~Addr'(7);

    core_data_if requester();
    Membus instruction(), dma(), ram();
    assign requester.valid = phase == OfferLR || phase == OfferSC;
    assign requester.is_amo = 1'b1;
    assign requester.amoop = phase == OfferSC ? SC : LR;
    assign requester.addr = target;
    assign requester.funct3 = word_width ? 3'b010 : 3'b011;
    assign requester.wen = phase == OfferSC;
    assign requester.wdata = sc_data;
    assign requester.wmask = target_mask;
    assign requester.aq = phase == OfferLR;
    assign requester.rl = phase == OfferSC;
    assign requester.fast_load_req = 1'b0;
    assign requester.fast_load_addr = 0;
    assign requester.fast_load_funct3 = 0;
    assign requester.fast_store_req = 1'b0;
    assign requester.fast_store_addr = 0;

    function automatic Addr beat_offset(input logic [RAM_ADDR_WIDTH-1:0] beat);
        return Addr'(beat) << 3;
    endfunction

    // Allow existing fetch work to drain but pause new fetch offers while
    // the single deliberate write is pending. This is a fixture fairness
    // window for DMA, not a claim about arbitration of continuous fetches.
    assign instruction.valid = fetch_offer && phase != WaitDMA;
    assign instruction.addr = MMAP_RAM_BEGIN + beat_offset(fetch_beat);
    assign instruction.wen = 1'b0;
    assign instruction.wdata = 0;
    assign instruction.wmask = 0;
    assign dma.valid = phase == WaitDMA ||
                        (dma_offer && (!dma_write || beat_offset(dma_beat) != target_beat_offset));
    assign dma.addr = phase == WaitDMA ? target_beat_offset : beat_offset(dma_beat);
    assign dma.wen = phase == WaitDMA || dma_write;
    assign dma.wdata = phase == WaitDMA ? dma_data : operand;
    assign dma.wmask = 8'hff;

    wire cpu_ram_fire, data_mmio_fire, reservation, sc_handoff;
    lrsc_progress_path path (
        .clk(clk), .rst(rst), .upstream(requester), .i_membus(instruction),
        .dma_ram_membus(dma), .arb_ram_membus(ram), .reservation(reservation),
        .cpu_ram_fire(cpu_ram_fire), .data_mmio_fire(data_mmio_fire), .sc_handoff(sc_handoff)
    );

    logic outstanding;
    logic [1:0] ready_wait, reply_wait;
    wire accept_beat = ram.valid && ram.ready;
    wire dma_grant = dma.valid && dma.ready;
    wire overlapped = dma_grant && dma.wen && dma.addr == target_beat_offset;
    wire cpu_write = cpu_ram_fire && ram.wen;
    wire expect_failure = overlap && !retried;
    wire UIntX expected_before_sc = overlap ? dma_data : initial_sample;
    UIntX initial_sample;
    logic [2:0] cpu_requests;
    logic [1:0] cpu_writes, overlap_writes;
    logic saw_fetch, saw_wait, saw_background_dma;

    // Only the target beat has modeled storage. Other data is irrelevant
    // to the I/D owner and reservation decisions. Keep actual RAM handoff
    // address, mask and data in the target-byte updates.
    assign ram.ready = !outstanding && (allow_ready || &ready_wait);
    assign ram.rvalid = outstanding && (allow_reply || &reply_wait);
    assign ram.rdata = read_snapshot;
    function automatic UIntX merge_bytes(input UIntX old_data, new_data, input logic [7:0] mask);
        UIntX result;
        for (int lane = 0; lane < 8; lane++)
            result[8*lane +: 8] = mask[lane] ? new_data[8*lane +: 8] : old_data[8*lane +: 8];
        return result;
    endfunction

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            outstanding <= 0;
            ready_wait <= 0;
            reply_wait <= 0;
            current_value <= 0;
            read_snapshot <= 0;
        end else begin
            if (accept_beat) begin
                outstanding <= 1;
                read_snapshot <= ram.addr[63:3] == target_beat_offset[63:3] ? current_value : operand;
            end else if (ram.rvalid) outstanding <= 0;
            ready_wait <= !outstanding && ram.valid && !ram.ready ? ready_wait + 1'b1 : 0;
            reply_wait <= outstanding && !ram.rvalid ? reply_wait + 1'b1 : 0;
            if (phase == Start) current_value <= initial_data;
            else if (accept_beat && ram.wen && ram.addr[63:3] == target_beat_offset[63:3])
                current_value <= merge_bytes(current_value, ram.wdata, ram.wmask);
        end
    end

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            phase <= Start;
            last_phase <= Start;
            phase_age <= 0;
            target <= 0;
            overlap <= 0;
            word_width <= 0;
            retried <= 0;
            gap_left <= 0;
            gap_setting <= 0;
            sc_data <= 0;
            dma_data <= 0;
            initial_sample <= 0;
            cpu_requests <= 0;
            cpu_writes <= 0;
            overlap_writes <= 0;
            saw_fetch <= 0;
            saw_wait <= 0;
            saw_background_dma <= 0;
        end else begin
            last_phase <= phase;
            if (phase != last_phase) phase_age <= 0;
            else if (!(&phase_age)) phase_age <= phase_age + 1'b1;
            if (data_mmio_fire && !(&cpu_requests)) cpu_requests <= cpu_requests + 1'b1;
            if (cpu_write && !(&cpu_writes)) cpu_writes <= cpu_writes + 1'b1;
            if (overlapped && !(&overlap_writes)) overlap_writes <= overlap_writes + 1'b1;
            if (phase != Start && phase != Done) begin
                if (instruction.valid && instruction.ready) saw_fetch <= 1;
                if (dma_grant && !overlapped) saw_background_dma <= 1;
                if ((ram.valid && !ram.ready) || (outstanding && !ram.rvalid)) saw_wait <= 1;
            end
            case (phase)
                Start: begin
                    overlap <= inject_overlap;
                    word_width <= word_op;
                    target <= MMAP_RAM_BEGIN + beat_offset(target_beat) + (word_op && high_word ? Addr'(4) : Addr'(0));
                    sc_data <= operand;
                    dma_data <= interference_data;
                    initial_sample <= initial_data;
                    gap_setting <= intervening_cycles;
                    phase <= OfferLR;
                end
                OfferLR: if (requester.ready) phase <= WaitLR;
                WaitLR: if (requester.rvalid) begin
                    gap_left <= gap_setting;
                    phase <= expect_failure ? WaitDMA : Gap;
                end
                WaitDMA: if (dma_grant) phase <= Gap;
                Gap: if (gap_left == 0) phase <= OfferSC;
                     else gap_left <= gap_left - 1'b1;
                OfferSC: if (requester.ready) phase <= WaitSC;
                WaitSC: if (requester.rvalid) begin
                    if (expect_failure) begin
                        retried <= 1;
                        phase <= OfferLR;
                    end else phase <= Done;
                end
                default: ;
            endcase
        end
    end

    assign bad = rst && !(
        (phase == Done || phase_age < 29) &&
        (cpu_requests <= (overlap ? 3 : 2) && cpu_writes <= 1 && overlap_writes <= (overlap ? 1 : 0)) &&
        !(sc_handoff && dma_grant) &&
        (!overlapped || (phase == WaitDMA && reservation && ram.addr == target_beat_offset &&
                         ram.wen && ram.wmask == 8'hff && ram.wdata == dma_data)) &&
        (!(phase == WaitLR && requester.rvalid) ||
            (reservation && requester.rdata == (retried ? dma_data : initial_sample))) &&
        (!cpu_write || (!expect_failure && phase == WaitSC &&
                         ram.addr == target - MMAP_RAM_BEGIN && ram.wmask == target_mask && ram.wdata == sc_data)) &&
        (!(phase == WaitSC && requester.rvalid) ||
            (!reservation && (expect_failure ? requester.rdata != 0 && cpu_writes == 0
                                             : requester.rdata == 0 && cpu_writes == 1))) &&
        (phase != Done || (!reservation && retried == overlap &&
                          cpu_requests == (overlap ? 3 : 2) && overlap_writes == (overlap ? 1 : 0) &&
                          cpu_writes == 1 &&
                          current_value == merge_bytes(expected_before_sc, sc_data, target_mask)))
    );
    assign saw_retry = rst && phase == Done && retried && word_width && target[2] &&
                       saw_fetch && saw_wait && saw_background_dma;
    assign saw_first_try = rst && phase == Done && !overlap && !word_width &&
                           saw_fetch && saw_wait && saw_background_dma;
endmodule
