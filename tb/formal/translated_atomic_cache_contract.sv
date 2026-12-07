import eei::*;
import corectrl::*;

// Follow a single successful translation through the real MemUnit and
// write-through D-cache. The page walker is a protocol stub issuing one
// held PTE read. The real walker is checked by guest-walk-progress.
module translated_atomic_cache_contract (
    input logic clk, store_conditional, ordered_pte, allow_accept, allow_reply,
    input logic [RAM_ADDR_WIDTH-2:0] target_word,
    input UIntX payload, reply,
    input logic [7:0] cache_metadata,
    input logic [3:0][63:0] cache_tags,
    input logic [2:0][63:0] cache_data,
    output logic bad, saw_cached_lr, saw_ordered_sc
);
    logic rst = 0;
    always_ff @(posedge clk) rst <= 1;
    typedef enum logic [3:0] {
        Start, Enter, LookUp, PteOffer, PteWait, Translate, AtomicOffer, AtomicWait, Done
    } Phase;
    Phase phase;
    logic sc, ordered, blocked, atomic_bus_seen;
    logic [6:0] elapsed;
    Addr target;
    UIntX saved_payload, response_data;
    wire Addr pte = MMAP_RAM_BEGIN + 8;
    wire Addr va = Addr'(64'h40002000);
    wire live = phase != Start && phase != Done;
    logic trans_req, trans_rsp, pte_accept, pte_reply, explicit_reply, stall, uncached, priority_low;
    UIntX pte_data, result;
    ExceptionInfo exception_info;

    InstCtrl control;
    always_comb begin
        control = '0;
        control.is_amo = 1;
        control.is_load = !sc;
        control.funct3 = 3'b011;
        control.funct7 = {sc ? SC : LR, 2'b11};
    end
    PmpRegion [7:0] regions;
    always_comb begin
        regions = '0;
        regions[0].valid = 1;
        regions[0].all = 1;
    end
    core_data_if cache_port(), atomic_port();
    memunit memory_pipeline (
        .clk(clk), .rst(rst), .valid(live), .is_new(phase == Enter), .ctrl(control),
        .priv_mode(S), .satp(64'h8000000000080000), .hgatp('0), .gstage_mxr(1'b0),
        .pbmte(1'b1), .gstage_pbmte(1'b0), .pbmt_uncached(uncached),
        .sstatus_sum(1'b0), .sstatus_mxr(1'b0), .translation_flush(1'b0),
        .pmpcfg0(64'h1f), .pmp_regions(regions), .mmap_dbg_addr(64'h40000000),
        .addr(va), .rs2(saved_payload), .dmem_quiescent(1'b1), .rdata(result),
        .stall(stall), .expt(exception_info), .debug_data_mem_rvalid(explicit_reply), .membus(cache_port),
        .test_req_ready(phase == LookUp), .test_rsp_valid(phase == Translate), .test_pa(target),
        .test_ptw_offer(phase == PteOffer), .test_ptw_pa(pte), .test_ptw_pbmt(ordered ? PBMT_NC : PBMT_PMA),
        .test_req_valid(trans_req), .test_rsp_ready(trans_rsp), .test_ptw_ready(pte_accept),
        .test_ptw_rvalid(pte_reply), .test_ptw_rdata(pte_data)
    );
    dcache #(.LINE_COUNT(512), .STORE_BUFFER_DEPTH(8), .WRITE_BACK(0), .DATA_RAM_STYLE(0), .LINE_BYTES(64)) cache (
        .clk(clk), .rst(rst), .invalidate(1'b0), .force_uncached(uncached), .cbo_invalidate(1'b0),
        .mem_low_priority(priority_low), .cpu(cache_port), .mem(atomic_port),
        .cut_flags(cache_metadata), .cut_tags(cache_tags), .cut_data(cache_data)
    );

    // Service boundary checked independently by the RAM transport
    // proofs. This endpoint returns one reply per accepted beat.
    logic pending;
    logic [1:0] accept_age, reply_age;
    wire cache_accept = cache_port.valid && cache_port.ready;
    wire endpoint_accept = atomic_port.valid && atomic_port.ready;
    assign atomic_port.ready = !pending && (allow_accept || &accept_age);
    assign atomic_port.rvalid = pending && (allow_reply || &reply_age);
    assign atomic_port.rdata = reply;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            pending <= 0;
            accept_age <= 0;
            reply_age <= 0;
        end else begin
            if (endpoint_accept) pending <= 1;
            else if (atomic_port.rvalid) pending <= 0;
            accept_age <= atomic_port.valid && !atomic_port.ready && !pending ? accept_age + 1'b1 : 0;
            reply_age <= pending && !atomic_port.rvalid ? reply_age + 1'b1 : 0;
        end
    end

    logic current_endpoint_is_atomic;
    logic saw_pte_beat, saw_pte_read;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            phase <= Start;
            elapsed <= 0;
            target <= 0;
            sc <= 0;
            ordered <= 0;
            blocked <= 0;
            saved_payload <= 0;
            response_data <= 0;
            current_endpoint_is_atomic <= 0;
            atomic_bus_seen <= 0;
            saw_pte_beat <= 0;
            saw_pte_read <= 0;
        end else begin
            if (live && elapsed != 127) elapsed <= elapsed + 1'b1;
            if ((cache_port.valid && !cache_port.ready) ||
                (atomic_port.valid && !atomic_port.ready)) blocked <= 1;
            if (endpoint_accept) begin
                current_endpoint_is_atomic <= atomic_port.is_amo;
                if (atomic_port.is_amo) atomic_bus_seen <= 1;
                else saw_pte_beat <= 1;
            end
            if (atomic_port.rvalid && current_endpoint_is_atomic) response_data <= reply;
            case (phase)
                Start: begin
                    target <= MMAP_RAM_BEGIN + (Addr'({1'b1, target_word}) << 3);
                    sc <= store_conditional;
                    ordered <= ordered_pte;
                    saved_payload <= payload;
                    phase <= Enter;
                end
                Enter: phase <= LookUp;
                LookUp: if (trans_req) phase <= PteOffer;
                PteOffer: if (pte_accept) phase <= PteWait;
                PteWait: if (pte_reply) begin
                    saw_pte_read <= 1;
                    phase <= Translate;
                end
                Translate: if (trans_rsp) phase <= cache_accept ? AtomicWait : AtomicOffer;
                AtomicOffer: if (cache_accept) phase <= AtomicWait;
                AtomicWait: if (explicit_reply) phase <= Done;
                default: ;
            endcase
        end
    end

    assign bad = rst && !(
        (!live || (!exception_info.valid && elapsed < 92)) &&
        (!(live && !explicit_reply) || stall) &&
        (phase != PteOffer || (cache_port.valid && cache_port.addr == pte && !cache_port.wen &&
                              !cache_port.is_amo && uncached == ordered &&
                              !cache_port.fast_load_req && !cache_port.fast_store_req)) &&
        (!pte_reply || (phase == PteWait && cache_port.rvalid && pte_data == cache_port.rdata && !explicit_reply)) &&
        (!explicit_reply || (phase == AtomicWait && atomic_bus_seen && cache_port.rvalid &&
                             !pte_reply && !stall && result == response_data)) &&
        (!endpoint_accept || (atomic_port.is_amo ?
            (!atomic_bus_seen && saw_pte_read && atomic_port.addr == target &&
             !priority_low && atomic_port.wen == sc && atomic_port.amoop == (sc ? SC : LR) &&
             atomic_port.aq && atomic_port.rl && atomic_port.funct3 == 3'b011 &&
             (!sc || (atomic_port.wdata == saved_payload && atomic_port.wmask == 8'hff))) :
            (!atomic_port.wen && !priority_low &&
             (ordered ? atomic_port.addr == pte : atomic_port.addr[63:6] == pte[63:6])))) &&
        (phase != Done || (saw_pte_read && atomic_bus_seen))
    );
    assign saw_cached_lr = rst && phase == Done && !ordered && !sc && saw_pte_beat && blocked;
    assign saw_ordered_sc = rst && phase == Done && ordered && sc && saw_pte_beat && blocked;
endmodule
