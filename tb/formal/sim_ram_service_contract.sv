import eei::*;

module sim_ram_service_contract (
    input logic clk, offer, write_request,
    input logic [RAM_ADDR_WIDTH-1:0] address,
    input UIntX write_data, array_data,
    input logic [7:0] write_mask,
    output logic invariant, saw_read, saw_write
);
    logic rst = 1'b0;
    always_ff @(posedge clk) rst <= 1'b1;

    membus_if #(.DATA_WIDTH(RAM_DATA_WIDTH), .ADDR_WIDTH(RAM_ADDR_WIDTH)) bus();
    assign bus.valid = offer;
    assign bus.wen = write_request;
    assign bus.addr = address;
    assign bus.wdata = write_data;
    assign bus.wmask = write_mask;
    memory #(.DATA_WIDTH(RAM_DATA_WIDTH), .ADDR_WIDTH(RAM_ADDR_WIDTH)) dut (
        .clk(clk), .rst(rst), .membus(bus), .array_data(array_data)
    );

    // Derive expected service from externally visible handshakes, not
    // the memory's state encoding. Arbitrary bus offers include overlap.
    logic write_pending, expect_response;
    UIntX expected_data;
    wire accept = bus.valid && bus.ready;
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            write_pending <= 0;
            expect_response <= 0;
            expected_data <= 0;
        end else begin
            write_pending <= accept && bus.wen;
            expect_response <= (accept && !bus.wen) || write_pending;
            if (accept) expected_data <= array_data;
        end
    end

    // The returned data is the value sampled at acceptance, even if
    // the write's response is delayed one further cycle.
    assign invariant = !rst ||
        (bus.ready == !write_pending && bus.rvalid == expect_response &&
         (!expect_response || bus.rdata == expected_data));
    logic previous_pending;
    always_ff @(posedge clk) previous_pending <= rst && write_pending;
    assign saw_read = rst && !previous_pending && expect_response && bus.rvalid && bus.ready;
    assign saw_write = rst && previous_pending && expect_response && bus.rvalid && bus.ready;
endmodule
