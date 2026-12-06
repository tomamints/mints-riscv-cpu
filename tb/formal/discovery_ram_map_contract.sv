// Static decoder contract. Translation, PMP and memory service are separate.
module discovery_ram_map_contract (
    input logic [63:0] a, b,
    input logic [63:0] aligned_mailbox,
    output logic invariant, saw_last_ram_word, saw_test_mailbox
);
    localparam logic [63:0] RAM_START = 64'h80000000, RAM_LIMIT = 64'h88000000;
    localparam logic [63:0] NORMAL_DEBUG = 64'h40000000;
    wire [63:0] dbg_addr = {aligned_mailbox[63:3], 3'b000};
    wire [23:0] index_a, index_b;
    wire routed_a, routed_b, normal_a, ram_a, exec_a, test_routed;
    discovery_ram_map first (
        .pa(a), .dbg_addr(NORMAL_DEBUG), .routed_ram(routed_a),
        .normal_data(normal_a), .ram_data(ram_a), .executable(exec_a), .word_index(index_a)
    );
    discovery_ram_map second (
        .pa(b), .dbg_addr(NORMAL_DEBUG), .routed_ram(routed_b),
        .normal_data(), .ram_data(), .executable(), .word_index(index_b)
    );
    discovery_ram_map test (
        .pa(a), .dbg_addr(dbg_addr), .routed_ram(test_routed),
        .normal_data(), .ram_data(), .executable(), .word_index()
    );
    wire in_ram = RAM_START <= a && a < RAM_LIMIT;
    wire in_rom = 64'h1000 <= a && a < 64'h1400;
    wire in_test_mailbox = a[63:3] == dbg_addr[63:3];
    assign invariant = routed_a == in_ram && ram_a == in_ram &&
                       normal_a == (in_rom || in_ram) && exec_a == (in_rom || in_ram) &&
                       test_routed == (in_ram && !in_test_mailbox) &&
                       (!(routed_a && routed_b && index_a == index_b) || (a[63:3] == b[63:3]));
    assign saw_last_ram_word = routed_a && (&index_a);
    assign saw_test_mailbox = in_ram && in_test_mailbox && !test_routed;
endmodule
