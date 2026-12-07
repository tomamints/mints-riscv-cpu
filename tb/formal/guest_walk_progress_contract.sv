import eei::*;

module guest_walk_progress_contract (
    input logic clk, start, vs_enabled, allow_ready, allow_response, mem_error,
    input logic vs_pbmte, g_pbmte, sum, vs_mxr, hs_mxr, user_mode,
    input logic [43:0] vs_ppn,
    input logic [41:0] g_root,
    input Addr va,
    input PmpAccessType access_type,
    input UIntX memory_pte,
    output logic invariant, saw_wait, saw_success, saw_fault, saw_implicit_mxr, saw_explicit_mxr
);
    logic rst = 0;
    always_ff @(posedge clk) rst <= 1;

    logic ready, done, fault, mem_valid, waiting, legal;
    logic outstanding;
    logic [6:0] work_left;
    logic [4:0] reads_left;
    Addr mem_addr;
    wire mem_ready = allow_ready && !outstanding;
    wire mem_rvalid = allow_response && outstanding;
    wire UIntX vsatp = {vs_enabled ? 4'd8 : 4'd0, 16'd0, vs_ppn};
    wire UIntX hgatp = {4'd8, 16'd0, g_root, 2'd0};

    guest_address_walk walker (
        .clk(clk), .rst(rst), .flush(1'b0), .start(start), .ready(ready),
        .va(va), .access_type(access_type), .priv_mode(user_mode ? U : S),
        .sum(sum), .vs_mxr(vs_mxr), .hs_mxr(hs_mxr), .vsatp(vsatp), .hgatp(hgatp),
        .vs_pbmte(vs_pbmte), .g_pbmte(g_pbmte), .done(done), .fault(fault),
        .mem_valid(mem_valid), .mem_addr(mem_addr), .mem_ready(mem_ready),
        .mem_rvalid(mem_rvalid), .mem_error(mem_error), .mem_rdata(memory_pte),
        .observed_legal(legal), .observed_wait(waiting), .observed_work(work_left),
        .observed_reads_left(reads_left), .observed_implicit_mxr(saw_implicit_mxr),
        .observed_explicit_mxr(saw_explicit_mxr)
    );

    logic seen_hold, pending_progress, paused, nested;
    logic [6:0] previous_work;
    logic [4:0] requests;
    Addr held_addr;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            outstanding <= 0;
            seen_hold <= 0;
            pending_progress <= 0;
            paused <= 0;
            previous_work <= 0;
            held_addr <= 0;
            requests <= 0;
            nested <= 0;
        end else begin
            if (mem_valid && mem_ready) outstanding <= 1;
            else if (mem_rvalid) outstanding <= 0;
            seen_hold <= mem_valid && !mem_ready;
            held_addr <= mem_addr;
            pending_progress <= work_left != 0;
            previous_work <= work_left;
            paused <= (mem_valid && !mem_ready) || (waiting && !mem_rvalid);
            if (start && ready) begin
                requests <= 0;
                nested <= vs_enabled;
            end else if (mem_valid && mem_ready && requests != 31) requests <= requests + 1'b1;
        end
    end

    // Unbounded stalling is allowed only at the observed memory boundary.
    // Any other step decreases a finite rank. A physical request held under
    // backpressure cannot disappear or change its address.
    assign invariant = !rst || (legal && work_left <= 64 && waiting == outstanding &&
        (6'(requests) + 6'(reads_left) <= 6'd15) &&
        ((work_left == 0) == (ready || done)) && !(waiting && mem_valid) &&
        (!seen_hold || (mem_valid && mem_addr == held_addr)) &&
        (!pending_progress || (!ready && (paused ? work_left == previous_work : work_left < previous_work))));

    assign saw_wait = rst && seen_hold && mem_valid && mem_ready;
    assign saw_success = rst && done && !fault && nested && requests >= 3;
    assign saw_fault = rst && done && fault && nested && requests != 0;
endmodule
