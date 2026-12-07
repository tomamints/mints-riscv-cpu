    // Walk phases are disjoint. Reserve a separate rank range for each
    // remaining VS level, and a final range for the explicit G walk.
    wire [6:0] vs_stage_base = (7'(vs_level) + 7'd1) << 4;
    wire [4:0] lower_vs_reads = (5'(vs_level) << 2) + 5'd3;
    wire [4:0] g_reads = (g_req || g_wait || g_check) ? 5'(g_level) + 5'(g_req) : 5'd0;
    wire g_active = g_req || g_wait || g_check || g_done;
    always_comb begin
        observed_work = 0;
        observed_reads_left = 0;
        observed_legal = vs_legal && g_legal;
        case (state)
            Idle, Done: observed_legal = observed_legal && vs_ready && g_ready;
            StartVS: begin
                observed_legal = observed_legal && vs_ready && g_ready;
                observed_work = 64;
                observed_reads_left = 15;
            end
            WaitVS: begin
                observed_legal = observed_legal && g_ready && (vs_req || vs_check || vs_done);
                observed_work = vs_done ? 7'd12 : vs_stage_base + (vs_check ? 7'd0 : 7'd15);
                observed_reads_left = vs_done ? 5'd3 : lower_vs_reads + (vs_req ? 5'd4 : 5'd0);
            end
            StartG: begin
                observed_legal = observed_legal && g_ready && (g_for_pte ? vs_req : vs_ready);
                observed_work = g_for_pte ? vs_stage_base + 7'd14 : 7'd11;
                observed_reads_left = g_for_pte ? lower_vs_reads + 5'd4 : 5'd3;
            end
            WaitG: begin
                observed_legal = observed_legal && g_active && (g_for_pte ? vs_req : vs_ready) &&
                                 g_latched_mxr == (req_hs_mxr && !g_for_pte);
                observed_work = (g_for_pte ? vs_stage_base + 7'd3 : 7'd1) + 7'(g_work);
                observed_reads_left = (g_for_pte ? lower_vs_reads + 5'd1 : 5'd0) + g_reads;
            end
            VSPteReq: begin
                observed_legal = observed_legal && g_ready && vs_req;
                observed_work = vs_stage_base + 7'd2;
                observed_reads_left = lower_vs_reads + 5'd1;
            end
            VSPteWait: begin
                observed_legal = observed_legal && g_ready && vs_wait;
                observed_work = vs_stage_base + 7'd1;
                observed_reads_left = lower_vs_reads;
            end
            default: observed_legal = 0;
        endcase
    end
    assign observed_wait = (state == WaitG && g_wait) || (state == VSPteWait && !pte_pma_error);

    // Cover both uses of the G-stage child with the host control asserted.
    assign observed_implicit_mxr = state == WaitG && g_for_pte && req_hs_mxr && !g_latched_mxr;
    assign observed_explicit_mxr = state == WaitG && !g_for_pte && req_hs_mxr && g_latched_mxr;
