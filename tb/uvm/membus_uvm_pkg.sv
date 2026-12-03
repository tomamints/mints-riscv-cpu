package membus_uvm_pkg;
    import uvm_pkg::*;
    import membus_observation_pkg::*;
    `include "uvm_macros.svh"

    // The monitor can be reused wherever CPU- and RAM-side samples are
    // available. The scoreboard below describes the one-outstanding shim.
    class membus_monitor extends uvm_monitor;
        `uvm_component_utils(membus_monitor)
        virtual membus_tap tap;
        uvm_analysis_port #(path_sample_t) samples;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            samples = new("samples", this);
        endfunction

        function void build_phase(uvm_phase phase);
            if (!uvm_config_db#(virtual membus_tap)::get(this, "", "tap", tap))
                `uvm_fatal("TAP_CONFIG", "No Membus tap")
        endfunction

        task run_phase(uvm_phase phase);
            bit drop, flip;
            drop = $test$plusargs("UVM_DROP_RESPONSE");
            flip = $test$plusargs("UVM_FLIP_READ_DATA");
            forever begin
                path_sample_t observed;
                @(posedge tap.clk);
                if (!tap.rst_n)
                    continue;
                observed = tap.sample;
                // Negative controls corrupt only the observation channel.
                // Neither flag changes any signal feeding the DUT.
                if (observed.cpu.response && drop) begin
                    observed.cpu.response = 0;
                    drop = 0;
                    `uvm_info("MEMBUS_CONTROL", "One observed CPU response omitted", UVM_NONE)
                end else if (observed.cpu.response && flip) begin
                    observed.cpu.rdata[0] ^= 1'b1;
                    flip = 0;
                    `uvm_info("MEMBUS_CONTROL", "One observed CPU read bit flipped", UVM_NONE)
                end
                samples.write(observed);
            end
        endtask
    endclass

    class membus_scoreboard extends uvm_scoreboard;
        `uvm_component_utils(membus_scoreboard)
        uvm_analysis_imp #(path_sample_t, membus_scoreboard) sink;

        local bus_sample_t req;
        local bit pending, issued, ram_done;
        local logic [63:0] ram_data, tohost;
        // Only a watchdog for the tested schedules, not an RTL contract
        // for every RAM backend.
        localparam int unsigned RESPONSE_LIMIT = 512;
        local int unsigned cycle, start_cycle;
        int unsigned read_count, write_count, accepted_count, ram_count, response_count;
        int unsigned same_cycle_count, min_latency = '1, max_latency;
        bit done;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            sink = new("sink", this);
        endfunction

        function void build_phase(uvm_phase phase);
            // Address on this tap is a byte offset from the start of RAM.
            if (!$value$plusargs("TOHOST_OFFSET=%h", tohost))
                `uvm_fatal("MEMBUS_CONFIG", "Missing +TOHOST_OFFSET")
        endfunction

        function void write(path_sample_t sample);
            ++cycle;
            // First retire the old transaction. A shim response can
            // coincide with the acceptance of the next request.
            if (sample.ram.response) begin
                if (!pending || !issued || ram_done)
                    `uvm_fatal("RAM_RESPONSE_ORDER", $sformatf("Unexpected RAM response at cycle %0d", cycle))
                ram_done = 1;
                ram_data = sample.ram.rdata;
                ++ram_count;
            end
            if (sample.cpu.response) begin
                int unsigned latency;
                if (!pending || !ram_done)
                    `uvm_fatal("CPU_RESPONSE_ORDER", $sformatf("CPU response without a completed RAM transfer at cycle %0d", cycle))
                if (!req.write && sample.cpu.rdata !== ram_data)
                    `uvm_fatal("CPU_READ_DATA", $sformatf("cycle=%0d addr=%h RAM=%h CPU=%h",
                               cycle, req.addr, ram_data, sample.cpu.rdata))
                latency = cycle - start_cycle;
                if (latency < 2)
                    `uvm_fatal("CPU_RESPONSE_LATENCY", $sformatf("Response at cycle %0d for acceptance at %0d", cycle, start_cycle))
                if (latency < min_latency) min_latency = latency;
                if (latency > max_latency) max_latency = latency;
                ++response_count;
                if (req.write) ++write_count;
                else ++read_count;
                if (sample.cpu.accepted) ++same_cycle_count;
                pending = 0;
                issued = 0;
                ram_done = 0;
                // Read the directed ELF's completion value after the
                // actual write reaches RAM, not at instruction issue.
                if (req.write && req.addr == tohost) begin
                    if (req.mask[3:0] != 4'hf || req.wdata[31:0] != 32'd1) begin
                        `uvm_fatal("ELF_STATUS", $sformatf("ELF reported tohost=%h mask=%h", req.wdata, req.mask))
                        return;
                    end
                    done = 1;
                end
            end
            if (pending && cycle - start_cycle >= RESPONSE_LIMIT)
                `uvm_fatal("CPU_RESPONSE_TIMEOUT", $sformatf("No CPU response within %0d cycles (addr=%h RAM complete=%0b)",
                           RESPONSE_LIMIT, req.addr, ram_done))
            if (sample.cpu.accepted) begin
                if (pending) begin
                    if (ram_done)
                        `uvm_fatal("CPU_MISSING_RESPONSE", $sformatf("New request at cycle %0d but previous RAM completion was not returned (addr=%h)", cycle, req.addr))
                    else
                        `uvm_fatal("CPU_ACCEPT_ORDER", $sformatf("Accepted a second outstanding request at cycle %0d, addr=%h", cycle, req.addr))
                end
                req = sample.cpu;
                start_cycle = cycle;
                pending = 1;
                ++accepted_count;
            end
            if (sample.ram.accepted) begin
                if (!pending || issued)
                    `uvm_fatal("RAM_ACCEPT_ORDER", $sformatf("Unmatched or duplicate RAM acceptance at cycle %0d", cycle))
                if (sample.ram.addr !== req.addr || sample.ram.write !== req.write ||
                    (req.write && (sample.ram.mask !== req.mask || sample.ram.wdata !== req.wdata)))
                    `uvm_fatal("RAM_PAYLOAD", $sformatf("Accepted CPU and RAM requests differ at cycle %0d (CPU addr=%h, RAM addr=%h)",
                               cycle, req.addr, sample.ram.addr))
                issued = 1;
            end
        endfunction

        function void check_phase(uvm_phase phase);
            uvm_report_server server = uvm_report_server::get_server();
            if (server.get_severity_count(UVM_ERROR) != 0 || server.get_severity_count(UVM_FATAL) != 0)
                return;
            if (!done || read_count == 0 || write_count == 0 ||
                ram_count != response_count || accepted_count != response_count + int'(pending)) begin
                `uvm_fatal("MEMBUS_ACCOUNTING", "Incomplete transaction check or missing ELF completion")
                return;
            end
            `uvm_info("MEMBUS_CHECK", $sformatf("checked=%0d reads=%0d writes=%0d same_cycle=%0d latency=%0d..%0d final_pending=%0b",
                      response_count, read_count, write_count, same_cycle_count, min_latency, max_latency, pending), UVM_NONE)
            // Preserve the as-is trace checker's existing pass marker.
            $display("test success!");
            $display("UVM-MEMBUS-PASS");
        endfunction
    endclass

    class membus_trace_test extends uvm_test;
        `uvm_component_utils(membus_trace_test)
        membus_monitor mon;
        membus_scoreboard chk;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            mon = membus_monitor::type_id::create("mon", this);
            chk = membus_scoreboard::type_id::create("chk", this);
        endfunction

        function void connect_phase(uvm_phase phase);
            mon.samples.connect(chk.sink);
        endfunction

        task run_phase(uvm_phase phase);
            phase.raise_objection(this);
            wait (chk.done);
            phase.drop_objection(this);
        endtask
    endclass
endpackage
