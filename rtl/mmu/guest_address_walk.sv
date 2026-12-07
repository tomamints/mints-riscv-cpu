import eei::*;

// A serial nested walk. The link below this module carries only system
// physical PTE requests and allows one in-flight request. No combined
// translation is cached by this initial implementation.
module guest_address_walk (
    input logic clk,
    input logic rst,
    input logic flush,
    input logic start,
    output logic ready,
    input Addr va,
    input PmpAccessType access_type,
    input PrivMode priv_mode,
    input logic sum,
    input logic vs_mxr,
    input logic hs_mxr,
    input UIntX vsatp,
    input UIntX hgatp,
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
    input logic vs_pbmte,
    input logic g_pbmte,
    output Pbmt pbmt,
`endif

    output logic done,
    output logic fault,
    output Sv39Fault fault_detail,
    output CsrCause fault_cause,
    output Addr fault_value,
    output Addr fault_gpa_shift,
    output UIntX fault_inst,
    output Addr pa,

    output logic mem_valid,
    output Addr mem_addr,
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
    output Pbmt mem_pbmt,
`endif
    input logic mem_ready,
    input logic mem_rvalid,
    input logic mem_error,
    input logic [MEMBUS_DATA_WIDTH-1:0] mem_rdata
);
    typedef enum logic [3:0] {
        Idle, StartVS, WaitVS, StartG, WaitG, VSPteReq, VSPteWait, DrainVSPte, Done
    } State;
    State state;
    Addr req_va, g_va, vs_pte_pa;
    UIntX req_vsatp, req_hgatp;
    PmpAccessType req_access;
    PrivMode req_priv;
    logic req_sum, req_vs_mxr, req_hs_mxr, g_for_pte, pte_pma_error;

    logic vs_start, vs_ready, vs_done, vs_fault, vs_mem_valid, vs_mem_ready, vs_mem_rvalid;
    Sv39Fault vs_fault_detail;
    CsrCause vs_fault_cause;
    Addr vs_pa, vs_mem_addr;
    logic g_start, g_ready, g_done, g_fault, g_mem_valid;
    Sv39Fault g_fault_detail;
    CsrCause g_fault_cause;
    Addr g_pa, g_mem_addr;

`ifdef SVCPU_EXPERIMENTAL_SVPBMT
    logic req_vs_pbmte, req_g_pbmte;
    UIntX vs_leaf_pte, g_leaf_pte;
    Pbmt vs_leaf_pbmt, g_leaf_pbmt, vs_pte_pbmt;
    assign g_leaf_pbmt = Pbmt'(g_leaf_pte[62:61]);
    // G-stage PTEs themselves live at system physical addresses. Only an
    // implicit VS PTE access uses attributes from the G-stage translation.
    assign mem_pbmt = (state == VSPteReq) ? vs_pte_pbmt : PBMT_PMA;
`endif

    wire issuing_vs_pte = state == VSPteReq;
    wire pte_is_memory = mmap_is_ram(vs_pte_pa) || mmap_is_rom(vs_pte_pa);
    wire vs_read_accepted = issuing_vs_pte && pte_is_memory && mem_ready;
    assign ready = state == Idle && vs_ready && g_ready;
    assign done = state == Done;
    assign fault_value = req_va;
    assign vs_start = state == StartVS && vs_ready && !flush;
    assign g_start = state == StartG && g_ready && !flush;

    assign mem_valid = g_mem_valid || (issuing_vs_pte && pte_is_memory);
    assign mem_addr = g_mem_valid ? g_mem_addr : vs_pte_pa;
    assign vs_mem_ready = issuing_vs_pte && (mem_ready || !pte_is_memory);
    // A redirect cannot lose or misassign an accepted physical PTE read.
    assign vs_mem_rvalid = (state == VSPteWait || state == DrainVSPte) &&
        (mem_rvalid || pte_pma_error);

    function automatic CsrCause stage_fault(input PmpAccessType kind);
        case (kind)
            PMP_ACCESS_EXEC:  return INSTRUCTION_GUEST_PAGE_FAULT;
            PMP_ACCESS_WRITE: return STORE_AMO_GUEST_PAGE_FAULT;
            default:          return LOAD_GUEST_PAGE_FAULT;
        endcase
    endfunction

    function automatic CsrCause physical_fault(input PmpAccessType kind);
        case (kind)
            PMP_ACCESS_EXEC:  return INSTRUCTION_ACCESS_FAULT;
            PMP_ACCESS_WRITE: return STORE_AMO_ACCESS_FAULT;
            default:          return LOAD_ACCESS_FAULT;
        endcase
    endfunction

    // VS PTE addresses are GPAs, so do not use the physical PMA on them.
    wire abort_vs = state == WaitG && g_done && g_fault && g_for_pte;
    sv39_ptw #(.PTE_ADDR_PHYSICAL(1'b0)) vs_walk (
        .clk(clk), .rst(rst), .flush(flush || abort_vs), .start(vs_start), .ready(vs_ready),
        .va(req_va), .access_type(req_access), .priv_mode(req_priv), .satp(req_vsatp),
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
        .pbmte(req_vs_pbmte),
        .leaf_pte(vs_leaf_pte),
`else
        .leaf_pte(),
`endif
        .sum(req_sum), .mxr(req_vs_mxr), .done(vs_done), .fault(vs_fault),
        .fault_detail(vs_fault_detail), .pa(vs_pa), .fault_cause(vs_fault_cause), .fault_value(),
        .leaf_valid(), .leaf_level(),
        .mem_valid(vs_mem_valid), .mem_addr(vs_mem_addr), .mem_ready(vs_mem_ready),
        .mem_rvalid(vs_mem_rvalid), .mem_error(mem_error || pte_pma_error), .mem_rdata(mem_rdata),
        .perf_state_req(), .perf_state_wait_resp(), .perf_state_check(), .perf_state_done()
    );

    // Even a supervisor guest needs a G-stage PTE with U=1. Implicit
    // VS page-table reads use G load permissions without MXR.
    wire g_mxr = !g_for_pte && req_hs_mxr;
    sv39_ptw #(.SV39X4(1'b1)) g_walk (
        .clk(clk), .rst(rst), .flush(flush), .start(g_start), .ready(g_ready),
        .va(g_va), .access_type(g_for_pte ? PMP_ACCESS_READ : req_access), .priv_mode(U), .satp(req_hgatp),
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
        .pbmte(req_g_pbmte),
        .leaf_pte(g_leaf_pte),
`else
        .leaf_pte(),
`endif
        .sum(1'b0), .mxr(g_mxr), .done(g_done), .fault(g_fault),
        .fault_detail(g_fault_detail), .pa(g_pa), .fault_cause(g_fault_cause), .fault_value(),
        .leaf_valid(), .leaf_level(),
        .mem_valid(g_mem_valid), .mem_addr(g_mem_addr), .mem_ready(mem_ready && g_mem_valid),
        .mem_rvalid(mem_rvalid), .mem_error(mem_error), .mem_rdata(mem_rdata),
        .perf_state_req(), .perf_state_wait_resp(), .perf_state_check(), .perf_state_done()
    );

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            state <= Idle;
            req_va <= '0;
            req_vsatp <= '0;
            req_hgatp <= '0;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
            req_vs_pbmte <= 1'b0;
            req_g_pbmte <= 1'b0;
            vs_leaf_pbmt <= PBMT_PMA;
            vs_pte_pbmt <= PBMT_PMA;
            pbmt <= PBMT_PMA;
`endif
            req_access <= PMP_ACCESS_READ;
            req_priv <= M;
            req_sum <= 1'b0;
            req_vs_mxr <= 1'b0;
            req_hs_mxr <= 1'b0;
            g_va <= '0;
            g_for_pte <= 1'b0;
            vs_pte_pa <= '0;
            pte_pma_error <= 1'b0;
            pa <= '0;
            fault <= 1'b0;
            fault_detail <= SV39_FAULT_NONE;
            fault_cause <= CsrCause'(0);
            fault_gpa_shift <= '0;
            fault_inst <= '0;
        end else if (flush) begin
            pte_pma_error <= 1'b0;
            if (((state == VSPteWait && !pte_pma_error) ||
                 state == DrainVSPte || vs_read_accepted) && !mem_rvalid)
                state <= DrainVSPte;
            else
                state <= Idle;
        end else begin
            case (state)
                Idle: if (start && ready) begin
                    req_va <= va;
                    req_vsatp <= vsatp;
                    req_hgatp <= hgatp;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
                    req_vs_pbmte <= vs_pbmte;
                    req_g_pbmte <= g_pbmte;
                    vs_leaf_pbmt <= PBMT_PMA;
                    vs_pte_pbmt <= PBMT_PMA;
                    pbmt <= PBMT_PMA;
`endif
                    req_access <= access_type;
                    req_priv <= priv_mode;
                    req_sum <= sum;
                    req_vs_mxr <= vs_mxr;
                    req_hs_mxr <= hs_mxr;
                    g_va <= va;
                    g_for_pte <= 1'b0;
                    pte_pma_error <= 1'b0;
                    pa <= '0;
                    fault <= 1'b0;
                    fault_detail <= SV39_FAULT_NONE;
                    fault_cause <= CsrCause'(0);
                    fault_gpa_shift <= '0;
                    fault_inst <= '0;
                    state <= vsatp[63:60] == 4'd8 ? StartVS : StartG;
                end
                StartVS: if (vs_start) state <= WaitVS;
                WaitVS: begin
                    if (vs_done) begin
                        if (vs_fault) begin
                            fault <= 1'b1;
                            fault_detail <= vs_fault_detail;
                            fault_cause <= vs_fault_cause;
                            state <= Done;
                        end else begin
                            g_va <= vs_pa;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
                            vs_leaf_pbmt <= Pbmt'(vs_leaf_pte[62:61]);
`endif
                            g_for_pte <= 1'b0;
                            state <= StartG;
                        end
                    end else if (vs_mem_valid) begin
                        g_va <= vs_mem_addr;
                        g_for_pte <= 1'b1;
                        state <= StartG;
                    end
                end
                StartG: if (g_start) state <= WaitG;
                WaitG: if (g_done) begin
                    if (g_fault) begin
                        fault <= 1'b1;
                        fault_detail <= g_fault_detail;
                        if (g_fault_cause == LOAD_ACCESS_FAULT || g_fault_cause == STORE_AMO_ACCESS_FAULT ||
                            g_fault_cause == INSTRUCTION_ACCESS_FAULT) begin
                            fault_cause <= physical_fault(req_access);
                        end else begin
                            fault_cause <= stage_fault(req_access);
                            fault_gpa_shift <= g_va >> 2;
                            fault_inst <= g_for_pte ? UIntX'(64'h3000) : '0;
                        end
                        // Cancel the VS walk if the translated PTE was denied.
                        state <= Done;
                    end else if (g_for_pte) begin
                        vs_pte_pa <= g_pa;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
                        vs_pte_pbmt <= g_leaf_pbmt;
`endif
                        state <= VSPteReq;
                    end else begin
                        pa <= g_pa;
`ifdef SVCPU_EXPERIMENTAL_SVPBMT
                        // An explicit access uses the VS override, if any.
                        pbmt <= vs_leaf_pbmt != PBMT_PMA ? vs_leaf_pbmt : g_leaf_pbmt;
`endif
                        state <= Done;
                    end
                end
                VSPteReq: if (vs_mem_ready) begin
                    pte_pma_error <= !pte_is_memory;
                    state <= VSPteWait;
                end
                VSPteWait: if (vs_mem_rvalid) begin
                    pte_pma_error <= 1'b0;
                    state <= WaitVS;
                end
                DrainVSPte: if (mem_rvalid) state <= Idle;
                Done: state <= Idle;
                default: state <= Idle;
            endcase
        end
    end
endmodule
