// Passive observation of an accepted request or a response at a clock edge.
package membus_observation_pkg;
    typedef struct packed {
        logic accepted;
        logic response;
        logic write;
        logic [63:0] addr;
        logic [63:0] wdata;
        logic [7:0] mask;
        logic [63:0] rdata;
    } bus_sample_t;

    typedef struct packed {
        bus_sample_t cpu;
        bus_sample_t ram;
    } path_sample_t;
endpackage

interface membus_tap(input logic clk, rst_n);
    membus_observation_pkg::path_sample_t sample;
endinterface

// Measurements come from the bus, not from stimulus or a shadow state machine.
module membus_probe(Membus.all_input bus, output membus_observation_pkg::bus_sample_t sample);
    assign sample = '{accepted: bus.valid && bus.ready, response: bus.rvalid,
                      write: bus.wen, addr: bus.addr, wdata: bus.wdata,
                      mask: bus.wmask, rdata: bus.rdata};
endmodule
