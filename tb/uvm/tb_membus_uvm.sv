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
            run_test("membus_fence_test");
        join
    end

    initial begin
        repeat (50000) @(posedge clk);
        $fatal(1, "membus fixture did not finish within its cycle limit");
    end
endmodule
