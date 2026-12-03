module tb_membus_uvm;
    timeunit 1ns;
    timeprecision 1ps;

    import uvm_pkg::*;
    import membus_uvm_pkg::*;

    bit clk = 0;
    bit rst_n = 0;
    always #5ns clk = ~clk;

    // The riscv-tests completion word lives in RAM for this harness.
    // Place the generic debug window outside the test's address map.
    core_top dut(.clk(clk), .rst(rst_n), .MMAP_DBG_ADDR(64'hffff_ffff_ffff_fff0), .led());
    membus_tap tap(clk, rst_n);
    membus_probe cpu_probe(dut.arb_ram_membus, tap.sample.cpu);
    membus_probe ram_probe(dut.shim_ram_membus, tap.sample.ram);

    initial begin
        uvm_config_db#(virtual membus_tap)::set(null, "uvm_test_top.mon", "tap", tap);
        fork
            begin
                repeat (4) @(negedge clk);
                rst_n = 1;
            end
            run_test("membus_trace_test");
        join
    end

    bit trace_sc_dma;
    initial trace_sc_dma = $test$plusargs("UVM_TRACE_SC_DMA");
    always @(posedge clk) begin
        if (trace_sc_dma && rst_n && dut.amou_master_is_sc && dut.d_membus.ready &&
            dut.dma_ram_membus.valid && dut.arb_ram_membus.ready && dut.ram_arb.astate == 2'd0) begin
            if (dut.dma_ram_membus.ready)
                $fatal(1, "DMA accepted while CPU queued SC");
            $display("UVM_SC_DMA_INTERLOCK");
        end
    end

    initial begin
        repeat (50000) @(posedge clk);
        $fatal(1, "membus fixture did not finish within its cycle limit");
    end
endmodule
